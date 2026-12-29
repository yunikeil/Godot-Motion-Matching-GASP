extends RefCounted

const Bank = preload("bank.gd")
const Controller = preload("controller.gd")
const Sample = preload("playback.gd").Sample
const Probe = preload("../ledge_probe.gd")
const CmcTrajectory = preload("cmc_trajectory.gd")
const VISUAL_BASIS := Basis(Vector3.UP, CmcTrajectory.MESH_YAW_OFFSET)
const SOURCE_TO_VISUAL := Basis(Vector3.UP, PI - CmcTrajectory.MESH_YAW_OFFSET)
var probe := Probe.new()
var bank: Bank
var active := false
var catching := false
var finished := false
var _ignored: PhysicsBody3D
var _clip: Sample
var _preview_clip: Sample
var _first: int
var _last: float
var _warps: Array[Dictionary] = []
var _root_frame: Basis
var _yaw: float
var _visual: Vector3
var _last_position: Vector3
var _prediction_dt: float
var _actor_yaw: float
var _obstructed := false
static var _reported_unavailable := false

func _init(data: Bank):
	bank = data

const Chooser = preload("traversal_cmc.json")
const HISTORY_TIME := .4
const PREVIEW_LEAD := .5
var _row: Dictionary
var _history_time := 0.
var _history_times: Array[float] = []
var _history_roots: Array[Vector3] = []
var _left := Vector3.ZERO
var _right := Vector3.ZERO
var _left_velocity := Vector3.ZERO
var _right_velocity := Vector3.ZERO

func _within(value: float, limits: Array) -> bool:
	return value >= limits[0] and value <= limits[1]

func _remember_pose(c: Controller, point: Vector3, dt: float) -> void:
	var pose := c.player.pose
	if not c.origin.is_equal_approx(point):
		_history_times.clear()
		_history_roots.clear()
	_history_time += dt
	if not _history_times.is_empty():
		_left_velocity = (pose[5]-_left)/dt
		_right_velocity = (pose[7]-_right)/dt
	else:
		_left_velocity = Vector3.ZERO
		_right_velocity = Vector3.ZERO
	_left = pose[5]
	_right = pose[7]
	_history_times.append(_history_time)
	_history_roots.append(point)
	while _history_times.size() > 2 and _history_times[1] <= _history_time-HISTORY_TIME:
		_history_times.pop_front()
		_history_roots.pop_front()

func _past_position(point: Vector3, advance: float) -> Vector3:
	if _history_times.is_empty():
		return point
	var time := _history_time + advance - HISTORY_TIME
	if time <= _history_times[0]:
		return _history_roots[0]
	for i in range(1, _history_times.size()):
		if time <= _history_times[i]:
			return _history_roots[i - 1].lerp(_history_roots[i],
				inverse_lerp(_history_times[i - 1], _history_times[i], time))
	return _history_roots.back()

func _choose(c: Controller, point: Vector3, velocity: Vector3, preview_dt: float) -> bool:
	var local := Basis(Vector3.UP,c.yaw).transposed()
	var use_history := not _history_times.is_empty() and c.origin.is_equal_approx(point)
	var past := local * (_past_position(point, preview_dt) - point) if use_history else Vector3.ZERO
	var movement := local*velocity
	var target := local*(probe.edge-point)
	var heading := local*(-probe.forward).cross(Vector3.UP)
	var feet := _left-_right
	var left_velocity := _left_velocity
	var right_velocity := _right_velocity
	if preview_dt > 0.:
		# Use the pose that the next movement tick will record if Space is pressed.
		var pose := c.player.pose
		feet = pose[5] - pose[7]
		left_velocity = (pose[5] - _left) / preview_dt if use_history else Vector3.ZERO
		right_velocity = (pose[7] - _right) / preview_dt if use_history else Vector3.ZERO
	var feet_velocity := left_velocity - right_velocity
	var query := PackedFloat32Array([
		past.x,past.z,movement.x,movement.z,target.x,target.y,target.z,
		heading.x,heading.y,heading.z,feet.x,feet.y,feet.z,
		feet_velocity.x,feet_velocity.y,feet_velocity.z,left_velocity.y,right_velocity.y,
	])
	var database: Dictionary = Chooser.data[probe.kind]
	var weights: Array = database.weights
	var speed := velocity.length()
	var best := INF
	_row = {}
	for row in database.rows:
		if row.air != catching or not _within(probe.height,row.ObstacleHeight): continue
		if not _within(speed,row.Speed): continue
		if row.has("ObstacleDepth") and not _within(probe.depth,row.ObstacleDepth): continue
		if not bank.features.has(row.key): continue
		for i in row.poses.size():
			var features: Array = row.poses[i]
			var cost := 0.
			for j in query.size():
				var delta: float = query[j]-features[j]
				cost += weights[j]*delta*delta
			if cost < best:
				best = cost
				_row = row
				_first = int(row.first_pose)+i
	if _row.is_empty():
		return false
	# Retain the existing handoff across a stationary approach. The target
	# features share the same attach transform until root travel begins.
	var poses: Array = _row.poses
	var index := _first-int(_row.first_pose)
	var attach: Array = poses[index].slice(4,10)
	while index+1<poses.size() and poses[index+1].slice(4,10)==attach:
		index += 1
	_first = int(_row.first_pose)+index
	return true

func _root(i: int) -> Vector3:
	return _clip.point(i*_clip.stride)

func _root_at(frame: float) -> Vector3:
	return _root(floori(frame)).lerp(_root(ceili(frame)),fmod(frame,1.))

func _begin(w: CharacterBody3D, c: Controller) -> void:
	var key: String = _row.key
	c.player.play(key,_first,.115,false,false,bank)
	_clip = c.player.current
	_prepare_warps()
	_last_position = w.global_position
	_last = minf(_row.exit,_clip.end)
	# CMC PerformTraversalAction uses Flying and IgnoreComponentWhenMoving.
	# Each course block owns a separate body. Keep all other contacts active.
	if not w.get_collision_exceptions().has(probe.obstacle):
		_ignored = probe.obstacle
		w.add_collision_exception_with(_ignored)
	_obstructed = false
	c.state = "Catch" if catching else ("Climb" if key.begins_with("Climb") else probe.kind)
	c.group = "Traversal"
	active = true
	finished = false

func _prepare_warps() -> void:
	_yaw = atan2(-probe.forward.x,-probe.forward.z)
	_root_frame = Basis(Vector3.UP, PI + _yaw)
	_warps.clear()
	var attach := bank.bones.find("attach") * Bank.CHANNELS
	var back := probe.edge + probe.forward * probe.depth
	for window in _row.warp_windows:
		var end := minf(window[1], _clip.end)
		var target := back
		match window[2]:
			"FrontLedge":
				# SetWarpTargets adds half a centimetre to the front ledge.
				var bone := _clip.point(floori(end) * _clip.stride + attach)
				bone = bone.lerp(_clip.point(ceili(end) * _clip.stride + attach), fmod(end, 1.))
				var animated_offset := _root_rotation_at(end) * bone
				target = probe.edge + Vector3.UP * .005 - _root_frame * animated_offset
			"BackFloor":
				if not is_finite(probe.landing):
					continue
				target = back + probe.forward * float(_row.step) + Vector3.UP * probe.landing
		var start := minf(window[0], end)
		_warps.append({"start": start, "end": end, "target": target,
			"rotate": window[4], "rotation_time": window[3],
			"animated": _root_at(start).distance_squared_to(_root_at(end)) > .000000000004})

func _find_action(w, c: Controller, preview_dt := 0.) -> bool:
	catching = not w.is_on_floor()
	var forward: Vector3 = -w.global_basis.z
	var flat: Vector3 = w.get_real_velocity().slide(Vector3.UP) if w.is_on_wall() else w.velocity.slide(Vector3.UP)
	return _find_action_at(w, c, w.global_position, forward, flat, preview_dt)

func _find_action_at(w, c: Controller, point: Vector3, forward: Vector3,
		velocity: Vector3, preview_dt: float) -> bool:
	var reach := .75 if catching else lerpf(.75, 3.50, clampf(velocity.dot(forward) / 5., 0., 1.))
	return probe.find(w, w.capsule, forward, reach, catching, point) \
		and _choose(c, point, velocity, preview_dt)

func _has_warp_data() -> bool:
	return _row.has("warp_windows") and ClassDB.class_exists(CmcTrajectory.KERNEL) \
		and ClassDB.class_has_method(CmcTrajectory.KERNEL, &"skew_warp_translation") \
		and ClassDB.class_has_method(CmcTrajectory.KERNEL, &"skew_warp_rotation")

func _restore_contact(w: CharacterBody3D) -> void:
	if is_instance_valid(_ignored):
		w.remove_collision_exception_with(_ignored)
	_ignored = null

func move(dt: float, w, c: Controller, direction: Vector3, jump: bool, low: bool) -> bool:
	_remember_pose(c,w.global_position,dt)
	if active and w.global_position.distance_to(_last_position)>.6:
		active = false
		_restore_contact(w)
		finished = false
		c.state = ""
	if active and finished:
		active = false
		finished = false
		c.resume_motion(w.global_position,w.velocity.slide(Vector3.UP),true)
	if not active:
		if low or w.crouch_slide.active or not jump: return false
		if not _find_action(w,c): return false
		if not _has_warp_data():
			if not _reported_unavailable:
				push_warning("Traversal needs the UE 5.9 montage data and extension. Close Godot, run Install.cmd, and reopen the project.")
				_reported_unavailable = true
			return false
		_begin(w,c)
	# The montage notify can release as soon as movement input arrives.
	if not _row.needs_input or not direction.is_zero_approx():
		_last = maxf(_clip.frame,minf(_last,_row.release))
	else:
		_last = minf(_row.exit,_clip.end)
	var before := _clip.frame
	var phase := minf(_last,before+dt*Bank.FPS)
	c.player.evaluate(dt,phase)
	var world_visual := Transform3D(Basis(Vector3.UP, w.global_rotation.y) * VISUAL_BASIS,
		w.global_position)
	var next := world_visual * _warped_motion(before, phase, world_visual)
	_actor_yaw = (next.basis * VISUAL_BASIS.transposed()).get_euler().y
	w.global_rotation.y = _actor_yaw
	c.yaw = _actor_yaw
	_visual = next.origin
	_prediction_dt = dt
	w.velocity = (_visual-w.global_position)/dt
	w.move_and_slide()
	_last_position = w.global_position
	c.origin = _last_position
	_obstructed = _last_position.distance_to(_visual) > .22
	finished = phase >= _last or _obstructed
	if finished:
		_restore_contact(w)
		w.velocity = _release_velocity() if not _obstructed else Vector3.ZERO
		if probe.kind != "Vault":
			w.velocity.y = 0.
			w.apply_floor_snap()
		_last_position = w.global_position
		c.origin = _last_position
	return true


func _release_velocity() -> Vector3:
	var end := maxi(1, mini(_clip.end, ceili(_last)))
	return Basis(Vector3.UP, _actor_yaw + PI) * (_root(end) - _root(end - 1)) * Bank.FPS

# Split at authored boundaries so a sample spanning a notify can include
# every modifier and the unwarped root motion on either side.
func _warped_motion(from: float, to: float, visual: Transform3D) -> Transform3D:
	var current := visual
	var phase := from
	var target_rotation := Quaternion(Vector3.UP, _yaw + CmcTrajectory.MESH_YAW_OFFSET)
	for warp in _warps:
		var end: float = warp.end
		if end <= phase or warp.start >= to:
			continue
		var start := maxf(phase, warp.start)
		var stop := minf(to, end)
		current *= _source_motion(phase, start)
		var delta := _source_motion(start, stop)
		var total := _source_motion(start, end)
		var remaining: Vector3 = current.basis.transposed() * (warp.target - current.origin)
		if warp.animated:
			if delta.origin.length_squared() > .000000000004:
				delta.origin = ClassDB.class_call_static(CmcTrajectory.KERNEL,
					&"skew_warp_translation", delta.origin, total.origin, remaining)
		else:
			# UE uses linear easing for these notifies when their source
			# animation contains no root translation.
			delta.origin = remaining * ((stop - start) / (end - start))
		if warp.rotate:
			var target_local := current.basis.get_rotation_quaternion().inverse() * target_rotation
			var timing := Vector4((stop - start) / Bank.FPS, start / Bank.FPS, end / Bank.FPS, 1.)
			var rotate: Quaternion = ClassDB.class_call_static(CmcTrajectory.KERNEL, &"skew_warp_rotation",
				delta.basis.get_rotation_quaternion(), total.basis.get_rotation_quaternion(), target_local, timing, float(warp.rotation_time))
			delta.basis = Basis(rotate.normalized())
		current *= delta
		phase = stop
	return visual.inverse() * current * _source_motion(phase, to)

func prediction(history: Dictionary, history_count: int, simulate_cmc: bool) -> Dictionary:
	if not active or _obstructed or _clip == null:
		return {}
	return _sample_prediction(history, history_count, simulate_cmc, _last_position,
		_actor_yaw, _clip.frame / Bank.FPS, _prediction_dt)

func preview(dt: float, w, c: Controller, history: Dictionary,
		history_count: int, simulate_cmc: bool) -> Dictionary:
	if active or w.crouch_slide.active:
		return {}
	var origin: Vector3 = w.global_position
	var yaw: float = w.global_rotation.y
	var launch := history_count
	var lead := 0.
	if not _find_action(w,c,dt):
		if catching:
			return {}
		launch = _projected_launch(w, c, history, history_count, dt)
		if launch < 0:
			return {}
		origin = history.points[launch]
		yaw = _trajectory_yaw(history.facings[launch])
		lead = history.times[launch] - history.times[history_count]
	if not _has_warp_data():
		return {}
	if _preview_clip == null or _preview_clip.key != _row.key:
		_preview_clip = Sample.new(bank, _row.key, _first, 0., false)
	_preview_clip.frame = _first
	_clip = _preview_clip
	_prepare_warps()
	# The native sampler starts its first extraction at montage time + dt.
	# Here that range must start at the entry frame since playback has not started.
	var samples := _sample_prediction(history, launch, simulate_cmc, origin,
		yaw, _first / Bank.FPS - dt, dt, lead)
	if not samples.is_empty():
		samples["traversal_preview"] = _row.key
		samples["traversal_start_time"] = samples.times[launch]
	return samples

func _projected_launch(w, c: Controller, history: Dictionary, current: int, dt: float) -> int:
	var times: PackedFloat32Array = history.times
	var points: PackedVector3Array = history.points
	for i in range(current + 1, times.size()):
		if times[i] - times[current] > PREVIEW_LEAD + .00001:
			break
		var point := points[i]
		var offset: Vector3 = point - w.global_position
		if absf(offset.y) > .10 or offset.slide(Vector3.UP).length_squared() < .01:
			continue
		var velocity := (point - points[i - 1]).slide(Vector3.UP) / (times[i] - times[i - 1])
		var forward: Vector3 = history.facings[i]
		forward = forward.rotated(Vector3.UP, -CmcTrajectory.MESH_YAW_OFFSET)
		if velocity.dot(forward) <= .1:
			continue
		# Mover's samples can run through world geometry. Validate the approach
		# with the player's capsule before probing a ledge from a future point.
		var start: Transform3D = w.global_transform.translated(Vector3.UP * .04)
		if w.test_move(start, offset.slide(Vector3.UP)):
			continue
		if _find_action_at(w, c, point, forward, velocity, dt):
			return i
	return -1

func _trajectory_yaw(mesh_forward: Vector3) -> float:
	var forward := mesh_forward.rotated(Vector3.UP, -CmcTrajectory.MESH_YAW_OFFSET)
	return atan2(-forward.x, -forward.z)

func _sample_prediction(history: Dictionary, prefix_count: int, simulate_cmc: bool,
		p: Vector3, yaw: float, seconds: float, dt: float, lead := 0.) -> Dictionary:
	if not ClassDB.class_exists(CmcTrajectory.KERNEL) \
			or not ClassDB.class_has_method(CmcTrajectory.KERNEL, &"montage_prediction"):
		return {}
	var rotation := Quaternion(Vector3.UP, CmcTrajectory.MESH_YAW_OFFSET)
	var state := PackedFloat64Array([dt, p.x, p.y, p.z,
		0., 0., 0., 0., 0., 0., yaw, 0., 0., 0., 1. / 33., 0.,
		1., 0., 0., p.x, p.y, p.z, 0., seconds, float(simulate_cmc)])
	# Traversal drives the actor with montage displacement. CMC acceleration
	# and input-based Mover moves resume on release.
	var adapter := PackedFloat64Array([p.x, p.y, p.z, 0., 0., 0.,
		rotation.x, rotation.y, rotation.z, rotation.w])
	var samples: PackedFloat64Array = ClassDB.class_call_static(CmcTrajectory.KERNEL,
		&"montage_prediction", state, _extract_root_motion, _warp_root_motion, adapter)
	if samples.size() != 2 + (CmcTrajectory.COUNT + 1) * 5:
		return {}
	var points: PackedVector3Array = history.points.slice(0, prefix_count)
	var facings: PackedVector3Array = history.facings.slice(0, prefix_count)
	var times: PackedFloat32Array = history.times.slice(0, prefix_count)
	for i in CmcTrajectory.COUNT + 1:
		var k := 2 + i * 5
		times.append(samples[k] + lead)
		points.append(Vector3(samples[k + 1], samples[k + 2], samples[k + 3]))
		facings.append(Vector3.FORWARD.rotated(Vector3.UP,
			samples[k + 4] + CmcTrajectory.MESH_YAW_OFFSET))
	return {"points": points, "facings": facings, "times": times}

func _extract_root_motion(from: float, to: float) -> Transform3D:
	var first_frame := clampf(from * Bank.FPS, _clip.frame, _clip.end)
	var last_frame := clampf(to * Bank.FPS, _clip.frame, _clip.end)
	return _source_motion(first_frame, last_frame)

func _source_motion(first: float, last: float) -> Transform3D:
	var delta := SOURCE_TO_VISUAL * (_root_at(last) - _root_at(first))
	var before := _root_rotation_at(first)
	var after := _root_rotation_at(last)
	var rotation := SOURCE_TO_VISUAL * Basis(after * before.inverse()) * SOURCE_TO_VISUAL.transposed()
	return Transform3D(rotation, delta)

func _root_rotation_at(phase: float) -> Quaternion:
	var first := _clip.rotation(floori(phase) * _clip.stride)
	var last := _clip.rotation(ceili(phase) * _clip.stride)
	return first.slerp(last, fmod(phase, 1.))

func _warp_root_motion(_raw: Transform3D, _step: float, from: float, to: float,
		actor: Transform3D, _visual_root: Vector3) -> Transform3D:
	var first_frame := clampf(from * Bank.FPS, _clip.frame, _clip.end)
	var last_frame := clampf(to * Bank.FPS, _clip.frame, _clip.end)
	var visual := actor * Transform3D(VISUAL_BASIS, Vector3.ZERO)
	return _warped_motion(first_frame, last_frame, visual)
