extends RefCounted

const KERNEL := &"GaspPoseIndex"
const STEP := .1
const COUNT := 15
const HISTORY_COUNT := 30
const HISTORY_SETTINGS := [HISTORY_COUNT, COUNT, -1., STEP, 0.]
const MESH_YAW_OFFSET := PI * .5

var points := PackedVector3Array()
var facings := PackedVector3Array()
var times := PackedFloat32Array()
var time_to_land := 0.
var land_speed := 0.
var _rotations := PackedVector4Array()
var _native_history := ClassDB.class_exists(KERNEL) and ClassDB.class_has_method(KERNEL, &"history_step")
var _native_prediction := ClassDB.class_exists(KERNEL) and ClassDB.class_has_method(KERNEL, &"cmc_prediction")
var _missing_reported := false

func available() -> bool:
	if not (_native_history and _native_prediction) and not _missing_reported:
		push_warning("CMC trajectory extension unavailable. Run Install.cmd to build it from Unreal Engine 5.9.")
		_missing_reported = true
	return _native_history and _native_prediction

func snapshot() -> Dictionary:
	return {"points": points, "facings": facings, "times": times}

func point_at(time: float) -> Vector3:
	var next := clampi(times.bsearch(time), 1, times.size() - 1)
	return points[next - 1].lerp(points[next], _factor(next, time))

func velocity_at(start: float, end: float) -> Vector3:
	return (point_at(end) - point_at(start)) / (end - start)

func facing_at(time: float) -> Vector3:
	var next := clampi(times.bsearch(time), 1, times.size() - 1)
	var a := _rotations[next - 1]
	var b := _rotations[next]
	var factor := _factor(next, time)
	if a.dot(b) < 0.:
		a = -a
	var q := a.lerp(b, factor).normalized()
	var rotation := Quaternion(q.x, q.y, q.z, q.w)
	return (rotation * Vector3.FORWARD).rotated(Vector3.UP, -MESH_YAW_OFFSET)

func _factor(next: int, time: float) -> float:
	var span := times[next] - times[next - 1]
	return clampf((time - times[next - 1]) / span, 0., 1.) if absf(span) > .00000001 else 0.

func _set_sample(index: int, time: float, point: Vector3, mesh_rotation: Quaternion) -> void:
	times[index] = time
	points[index] = point
	facings[index] = mesh_rotation * Vector3.FORWARD
	_rotations[index] = Vector4(mesh_rotation.x, mesh_rotation.y, mesh_rotation.z, mesh_rotation.w)

func _resize(size: int) -> void:
	times.resize(size)
	points.resize(size)
	facings.resize(size)
	_rotations.resize(size)

func advance_history(dt: float, point: Vector3, velocity: Vector3, yaw: float) -> void:
	var mesh_rotation := Quaternion(Vector3.UP, yaw + MESH_YAW_OFFSET)
	var sample_count := HISTORY_COUNT + COUNT + 1
	if _native_history:
		var records := PackedFloat64Array()
		records.resize(times.size() * 8)
		for index in times.size():
			var base := index * 8
			var p := points[index]
			var q := _rotations[index]
			records[base] = times[index]
			records[base + 1] = p.x
			records[base + 2] = p.y
			records[base + 3] = p.z
			records[base + 4] = q.x
			records[base + 5] = q.y
			records[base + 6] = q.z
			records[base + 7] = q.w
		var state := PackedFloat64Array([dt, point.x, point.y, point.z,
			mesh_rotation.x, mesh_rotation.y, mesh_rotation.z, mesh_rotation.w,
			velocity.x, velocity.y, velocity.z, 0., 0., 0.])
		var updated: PackedFloat64Array = ClassDB.class_call_static(KERNEL, &"history_step",
			records, state, PackedFloat64Array(HISTORY_SETTINGS))
		if updated.size() == sample_count * 8:
			_resize(sample_count)
			for index in HISTORY_COUNT + 1:
				var base := index * 8
				_set_sample(index, updated[base], Vector3(updated[base + 1], updated[base + 2], updated[base + 3]),
					Quaternion(updated[base + 4], updated[base + 5], updated[base + 6], updated[base + 7]))
			return

func predict(dt: float, point: Vector3, velocity: Vector3, acceleration: Vector3, gravity: float,
		falling: bool, floor_query: Callable, yaw: float, yaw_rate: float,
		orient_to_movement: bool, friction: float, braking: float, max_speed: float) -> void:
	var max_yaw_rate := deg_to_rad(100.) if velocity.x == 0. and velocity.z == 0. else 0.
	var controller_rate := clampf(yaw_rate, -max_yaw_rate, max_yaw_rate)
	var initial := points[HISTORY_COUNT - 1]
	if _native_prediction:
		var state := PackedFloat64Array([dt, point.x, point.y, point.z,
			velocity.x, velocity.y, velocity.z, acceleration.x, acceleration.y, acceleration.z,
			yaw, controller_rate, friction, braking, 1. / 33., max_speed,
			float(falling), float(orient_to_movement), gravity, initial.x, initial.y, initial.z,
			float(floor_query.is_valid())])
		var result: PackedFloat64Array = ClassDB.class_call_static(KERNEL, &"cmc_prediction", state, floor_query)
		if result.size() == 2 + (COUNT + 1) * 5:
			time_to_land = result[0]
			land_speed = result[1]
			for i in COUNT + 1:
				var k := 2 + i * 5
				_set_sample(HISTORY_COUNT + i, result[k],
					Vector3(result[k + 1], result[k + 2], result[k + 3]),
					Quaternion(Vector3.UP, result[k + 4] + MESH_YAW_OFFSET))
			return
