extends RefCounted
## Mover transform trajectory, in seconds and metres.
const HISTORY_STEP := .033
const HISTORY_COUNT := 15
const PREDICTION_STEP := .1
const PREDICTION_COUNT := 15
const SIMULATION_STEP := 1. / 60.
# SandboxCharacter_Mover's visual component has UE relative yaw -90°.
const VISUAL_YAW := PI / 2.
const STRIDE := 8
const KERNEL := &"GaspPoseIndex"

var _samples := PackedFloat64Array()
var _settings := PackedFloat64Array([HISTORY_COUNT, PREDICTION_COUNT, HISTORY_STEP, PREDICTION_STEP, 1.])
var _generate: Callable
var _reported_unavailable := false

func update(dt: float, point: Vector3, yaw: float, velocity: Vector3, yaw_rate: float,
		generate: Callable) -> void:
	if not ClassDB.class_exists(KERNEL) or not ClassDB.class_has_method(KERNEL, &"history_step") \
			or not ClassDB.class_has_method(KERNEL, &"mover_resample"):
		if not _reported_unavailable:
			push_warning("Mover trajectory requires the local UE 5.9 trajectory extension.")
			_reported_unavailable = true
		return
	var facing := Quaternion(Vector3.UP, yaw + VISUAL_YAW)
	var state := PackedFloat64Array([dt, point.x, point.y, point.z, facing.x, facing.y,
			facing.z, facing.w, velocity.x, velocity.y, velocity.z, 0., rad_to_deg(yaw_rate), 0.])
	_samples = ClassDB.class_call_static(KERNEL, &"history_step", _samples, state, _settings)
	_generate = generate

func _predict() -> void:
	var raw: PackedFloat64Array = _generate.call()
	_samples = ClassDB.class_call_static(KERNEL, &"mover_resample", _samples, raw, _settings)
	_generate = Callable()

func available() -> bool:
	return not _samples.is_empty()

func _position(index: int) -> Vector3:
	var at := index * STRIDE + 1
	return Vector3(_samples[at], _samples[at + 1], _samples[at + 2])

func _facing(index: int) -> Quaternion:
	var at := index * STRIDE + 4
	return Quaternion(_samples[at], _samples[at + 1], _samples[at + 2], _samples[at + 3])

func sample(time: float, extrapolate := false) -> Transform3D:
	if _samples.is_empty():
		return Transform3D.IDENTITY
	var hi := HISTORY_COUNT
	if time > _samples[HISTORY_COUNT * STRIDE]:
		if _generate.is_valid():
			_predict()
		hi = HISTORY_COUNT + PREDICTION_COUNT
	var lo := 0
	while lo < hi:
		var mid := (lo + hi) >> 1
		if _samples[mid * STRIDE] < time:
			lo = mid + 1
		else:
			hi = mid
	hi = maxi(1, hi)
	lo = hi - 1
	var span := _samples[hi * STRIDE] - _samples[lo * STRIDE]
	var alpha := 0. if absf(span) <= .00000001 else (time - _samples[lo * STRIDE]) / span
	if not extrapolate:
		alpha = clampf(alpha, 0., 1.)
	# FTransformTrajectorySample::Lerp uses shortest-path normalized FastLerp.
	var a := _facing(lo)
	var b := _facing(hi)
	if a.dot(b) < 0.:
		b = -b
	var rotation := (a * (1. - alpha) + b * alpha).normalized()
	return Transform3D(Basis(rotation), _position(lo).lerp(_position(hi), alpha))

func snapshot() -> Dictionary:
	if _generate.is_valid():
		_predict()
	var points := PackedVector3Array()
	var facings := PackedVector3Array()
	var times := PackedFloat32Array()
	for index in _samples.size() / STRIDE:
		points.append(_position(index))
		facings.append(_facing(index) * Vector3.FORWARD)
		times.append(_samples[index * STRIDE])
	return {"points": points, "facings": facings, "times": times}
