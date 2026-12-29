extends RefCounted

const Bank = preload("bank.gd")
const FootPlacement = preload("foot_rig.gd")
const Playback = preload("playback.gd")
const HISTORY_TIME := .05
# UE PoseSearchDefines.h: FiniteDelta for trajectory-channel velocity sampling.
const POSE_FINITE_DELTA := 1. / 60.
const HORIZONS := [.35, .70, 1.]
const FORECAST_TIMES := [.35, .40, .50, .70 - 1. / 60., .70, 1. - 1. / 60., 1.]
const TRAJECTORY_SAMPLES := [0, 4, 6]
const GROUND_BLEND := .50
const SLIDE_MAX_BLEND := .15
const SLIDE_CHAIN := [&"pelvis", &"thigh_l", &"calf_l", &"foot_l", &"ball_l",
		&"thigh_r", &"calf_r", &"foot_r", &"ball_r"]
const SLIDE_SOLES := [4, 8]
const Settings = preload("motion_settings.gd")
const Mover = preload("mover.gd")
var settings: Settings
var sparse := false
var pruned := 0
var evaluated := 0
var _recent: Dictionary[String,Dictionary] = {}
var bank: Bank
var motor: Resource
var foot_velocity := PackedVector3Array([Vector3.ZERO,Vector3.ZERO])
var _last_feet := PackedVector3Array()
var near_velocity := Vector3.ZERO
var speeds := PackedVector3Array()
var rate_speed_sum := 0.
var pose := PackedVector3Array()
var query := PackedVector3Array()
var reference := Transform3D.IDENTITY
var trajectory_turn := 0.
var candidates := 0
var result := ""
var frame := 0
var count := 0
var search_serial := 0
var search_database := ""
var _playing_database := ""
var _playing := ""
var _playing_frame := -1
var best_cost := INF
var _history: Array[Vector3] = []
var _angles: Array[float] = []
var _times: Array[float] = []
var _clock := 0.
var _delta := 0.
var _goal := Vector3.ZERO
var _slide_bones := PackedInt32Array()
var _slide_parents := PackedInt32Array()

const Schema = preload("pose_schema.gd")
const NATIVE := &"GaspPoseIndex"
var native_available := ClassDB.class_exists(NATIVE)
var native_calls := 0
var native_rejections := 0
var active_database := ""
var pelvis_axis := Vector3.ZERO
var pelvis_across := Vector3.ZERO
var vertical_velocity := 0.
var trajectory_floor: Callable
var starting := false
var _cmc := preload("cmc_trajectory.gd").new()

func trajectory_snapshot() -> Dictionary:
	return _cmc.snapshot()

func predicted_time_to_land() -> float:
	return _cmc.time_to_land
var _previous_velocity := Vector3.ZERO
var _db := {}
var _schema: Schema
var _history_limit := .30

func _init(data: Bank, dynamics: Resource, options: Settings = null):
	settings = options if options else Settings.new()
	motor = dynamics
	speeds.resize(3)
	bank = data
	query.resize(5)
	if settings.use_ue_schema and ResourceLoader.exists(Schema.PATH):
		_schema = load(Schema.PATH)
	_history_limit = _schema.history if _schema and settings.import_history else settings.history_seconds

# The controller supplies the actual CMC state. A chooser can admit multiple
# rows (e.g. loops AND starts). Prefer the branch that requested the search.
func database(label: String, speed := -1., time_to_land := 0., overrides := {}) -> PackedStringArray:
	_db = {}
	active_database = ""
	if not _schema: return bank.groups[label]
	var landing := "_Lands_" in label
	var moving := label.ends_with("_Starts") or label.ends_with("_Loops") or label.ends_with("_Pivots")
	var spin := label.ends_with("_SpinTransition")
	var traversal := label.ends_with("_FromTraversal")
	var context := {
		"ShouldSpinTransition":spin, "JustTraversed":traversal,
		"MovementMode":int(label.begins_with("Jumps")), "TimeToLand":time_to_land,
		"MovementState":int(moving or spin or traversal or (landing and "_Idle_" not in label)),
		"JustLanded_Heavy":landing and label.ends_with("_Heavy"),
		"JustLanded_Light":landing and label.ends_with("_Light"),
		"Stance":int(label.begins_with("Crouch")), "Speed2D":100.*(speeds[0].length() if speed<0. else speed),
		"Gait":2 if "_Sprint_" in label else (1 if "_Run_" in label else 0),
		"IsStarting":label.ends_with("_Starts"), "IsPivoting":label.ends_with("_Pivots"),
		"ShouldTurnInPlace":label.ends_with("_TurnInPlace")
	}
	context.merge(overrides,true)
	var choices := _schema.eligible(context,sparse)
	# The 5.9 sparse crouch table explicitly excludes its pivot row when
	# IsPivoting is true. Keep a required transfer on a valid dense row.
	if sparse and ("PSD_Sparse_"+label) not in choices and ("PSD_Dense_"+label) not in choices:
		choices = _schema.eligible(context,false)
	for name in choices:
		if name.ends_with("_"+label):
			active_database = name
			_db = _schema.databases[name]
			return _db.clips
	# Mandatory transfers can still require the previous gait after the
	# capsule has already slowed below the chooser's minimum speed.
	return bank.groups[label]

func choose_cmc_jump(speed: float) -> String:
	var time := predicted_time_to_land()
	choose(database("Jumps",speed,time))
	if not _schema: return "Jumps"
	var normal := {
		"key":result, "frame":frame, "cost":best_cost,
		"database":active_database, "settings":_db,
		"candidates":candidates, "pruned":pruned, "evaluated":evaluated,
	}
	var far := database("Jumps_Far",speed,time)
	if not _db.is_empty():
		choose(far)
		# Both databases are admitted for long flights. Compare costs
		# after each database bias, including the Far asset bias.
		if not result.is_empty() and best_cost < normal.cost:
			candidates += normal.candidates
			pruned += normal.pruned
			evaluated += normal.evaluated
			return "Jumps_Far"
		normal.candidates += candidates
		normal.pruned += pruned
		normal.evaluated += evaluated
	result = normal.key
	frame = normal.frame
	best_cost = normal.cost
	active_database = normal.database
	search_database = normal.database
	_db = normal.settings
	candidates = normal.candidates
	pruned = normal.pruned
	evaluated = normal.evaluated
	return "Jumps"

func cmc_jump_rate(key: String, cursor: float) -> float:
	if not _schema or not _schema.jump_rows.has(key) or _cmc.times.is_empty():
		return 1.
	var rows: PackedVector3Array = _schema.jump_rows[key]
	var index := frame if result == key else roundi(cursor)
	var k := clampi(index,0,bank.count(key)-1)*Schema.WIDTH
	var recorded := rows[k+5].length()+rows[k+6].length()
	if recorded <= .0001: return 1.
	var speed := _cmc.point_at(.20).distance_to(_cmc.point_at(.20-1./60.))
	speed += _cmc.point_at(.50).distance_to(_cmc.point_at(.50-1./60.))
	return clampf(60.*speed/recorded,.85,1.15)

func _vectors() -> PackedVector3Array:
	var values := PackedVector3Array()
	values.resize(Schema.WIDTH)
	Schema.encode(values,0,query,0,speeds,0,pose,0,pelvis_axis)
	if not _last_feet.is_empty():
		values[10] = foot_velocity[0]
		values[11] = foot_velocity[1]
	if not motor is Mover and not _cmc.times.is_empty():
		var world_to_pose := reference.basis.transposed()
		values[5] = world_to_pose * _cmc.velocity_at(-POSE_FINITE_DELTA, 0.).slide(Vector3.UP)
		values[6] = world_to_pose * _cmc.velocity_at(.70 - POSE_FINITE_DELTA, .70).slide(Vector3.UP)
		values[7] = (world_to_pose * _cmc.velocity_at(1. - POSE_FINITE_DELTA, 1.).slide(Vector3.UP) * 100.).limit_length(1.)
		values[8] = (values[5] * 100.).limit_length(1.)
	if _db.get("schema")=="PSS_Idle":
		values[12] = pelvis_axis
		values[17] = pelvis_across
	elif _db.get("schema")=="PSS_Jump" and _trajectory_available():
		var inverse := reference.basis.transposed()
		var origin := _trajectory_position(0.)
		var interval := POSE_FINITE_DELTA
		values[2] = inverse * (_trajectory_position(-.20) - origin)
		values[8] = (inverse * (origin - _trajectory_position(-interval)) / interval * 100.).limit_length(1.)
		var horizons := [.20, .50]
		for j in horizons.size():
			var time: float = horizons[j]
			var next := _trajectory_position(time)
			values[j] = inverse * (next - origin)
			values[5 + j] = inverse * (next - _trajectory_position(time - interval)) / interval
			values[3 + j] = (values[5 + j] * 100.).limit_length(1.)
		values[14] = values[10] - values[11]
		values[11] = Vector3.UP * values[11].y
	# UE FSearchContext::CanUseContinuingPoseValues requires the same
	# schema. Body channels default to UseContinuingPose, whereas the
	# trajectory always reads the character's evolving world-space path.
	if _can_continue():
		var offset := _playing_frame*Schema.WIDTH
		var previous := _rows(_playing)
		for slot in _db.get("continuing_slots",[]):
			values[slot] = previous[offset+slot]
	return values

func _trajectory_available() -> bool:
	return motor.trajectory.available() if motor is Mover else not _cmc.times.is_empty()

func _trajectory_position(time: float) -> Vector3:
	return motor.trajectory.sample(time).origin if motor is Mover else _cmc.point_at(time)

func _can_continue() -> bool:
	return _playing_frame>=0 and not _db.is_empty() and _schema.databases[_playing_database].schema==_db.schema

func _weights(recovery := false) -> PackedFloat64Array:
	var t := maxf(0.,settings.trajectory_weight)
	var v := maxf(0.,settings.velocity_weight)
	var b := 0. if pose.is_empty() and not _can_continue() else maxf(0.,settings.body_weight)
	var c := 0. if pose.is_empty() else maxf(0.,settings.contact_weight)
	var weights := PackedFloat64Array([.68*t,.68*t,.3*t,.375*t,.375*t,.1*v,.037*v,
			.056*v*maxf(_goal.length_squared(),speeds[0].length_squared()),0.,1.5*b,0.,0.,0.,.24*c,
			3.*b,3.*b,3.*b,.014*b,.014*b,.014*b])
	# Slide recovery is a montage transfer. Match absolute foot and pelvis
	# positions to avoid crossing the unloaded foot over the planted sole.
	if not recovery and not _db.is_empty():
		var code: String = _db.get("profile",_db.normalization+_db.schema)
		if _schema.coefficients.has(code):
			weights = _schema.coefficients[code].duplicate()
			for i in Schema.WIDTH:
				weights[i] *= t if i<5 else (v if i<9 else b)
			if not _can_continue() and pelvis_axis.is_zero_approx(): weights[12] = 0.
			# Contact flags are not cost channels in the UE schemas.
			weights[13] = 0.
	return weights

# Match a measured past segment and three future samples, all relative to
# the presented root. Releasing input predicts finite braking distance.
func predict(dt: float, point: Vector3, yaw: float, velocity: Vector3, goal: Vector3,
		goal_angle: float, strafe_limit := 0., falling := false, yaw_rate := 0., actor_yaw := NAN) -> void:
	_db = {}
	active_database = ""
	# Velocity of the evaluated feet in character space across successive
	# animation updates, including the actual blend and orientation warps.
	if pose.size()>7 and dt>0.:
		var feet := PackedVector3Array([pose[5],pose[7]])
		if not _last_feet.is_empty():
			for i in 2: foot_velocity[i] = (feet[i]-_last_feet[i])/dt
		_last_feet = feet
	_delta = dt
	_clock += dt
	_times.append(_clock)
	_history.append(point)
	_angles.append(yaw)
	while _times.size() > 2 and _times[1] <= _clock - .30:
		_times.pop_front()
		_history.pop_front()
		_angles.pop_front()
	_previous_velocity = Basis(Vector3.UP,-yaw)*reference.basis*speeds[0]
	reference = Transform3D(Basis(Vector3.UP,yaw),point)
	_goal = goal
	var inv := reference.basis.transposed()
	query[0] = Vector3(0., velocity.length(), 0.)
	var past_time := _clock - HISTORY_TIME - (0. if motor is Mover else dt)
	var past := inv * (_position_at(past_time)-_position_at(past_time+HISTORY_TIME))
	var recent := clampi(_times.bsearch(past_time),0,_angles.size()-1)
	past.y = angle_difference(yaw,_angles[recent])
	query[1] = past
	var path: PackedVector3Array
	if motor is Mover:
		var trajectory = motor.trajectory
		if trajectory.available():
			path = PackedVector3Array()
			var anchor: Vector3 = trajectory.sample(0.).origin
			for t in FORECAST_TIMES:
				path.append((trajectory.sample(t).origin-anchor).slide(Vector3.UP))
			near_velocity = (trajectory.sample(.2).origin-trajectory.sample(.1).origin).slide(Vector3.UP)*10.
		else:
			path = PackedVector3Array()
			path.resize(FORECAST_TIMES.size())
			near_velocity = Vector3.ZERO
	elif _cmc.available():
		var capsule_yaw := goal_angle if is_nan(actor_yaw) else actor_yaw
		var world_velocity := Vector3(velocity.x, vertical_velocity, velocity.z)
		var incoming_speed := _previous_velocity.length()
		var gait := strafe_limit if strafe_limit > 0. else goal.length()
		var acceleration := goal.normalized() * float(motor.acceleration_limit(incoming_speed, gait))
		# CMC has zero BrakingFrictionFactor. Ground friction acts on acceleration.
		var friction := float(motor.ground_friction(incoming_speed, gait)) if acceleration != Vector3.ZERO else 0.
		_cmc.advance_history(dt, point, world_velocity, capsule_yaw)
		_cmc.predict(dt, point, world_velocity, acceleration, motor.gravity, falling, trajectory_floor,
			capsule_yaw, yaw_rate, strafe_limit <= 0., friction, motor.braking, maxf(1.5, goal.length()))
		path = PackedVector3Array()
		var anchor := _cmc.point_at(0.)
		for t in FORECAST_TIMES:
			path.append((_cmc.point_at(t) - anchor).slide(Vector3.UP))
		var past_facing := _cmc.facing_at(-HISTORY_TIME)
		var past_position := inv * (_cmc.point_at(-HISTORY_TIME) - anchor)
		past_position.y = angle_difference(yaw, atan2(-past_facing.x, -past_facing.z))
		query[1] = past_position
		near_velocity = _cmc.velocity_at(.10, .20).slide(Vector3.UP)
	else:
		var facing := Vector3.ZERO
		if strafe_limit > 0.:
			facing = Vector3.FORWARD.rotated(Vector3.UP, yaw if is_nan(actor_yaw) else actor_yaw)
		if falling:
			path = PackedVector3Array()
			for time in FORECAST_TIMES:
				path.append(velocity * time)
			near_velocity = velocity
		else:
			var gait := strafe_limit if strafe_limit > 0. else goal.length()
			path = motor.forecast(velocity, goal, FORECAST_TIMES, gait, facing)
			var near: PackedVector3Array = motor.forecast(velocity, goal, [.10,.20], gait, facing)
			near_velocity = (near[1] - near[0]) * 10.
	# CMC_ABP.Update_Trajectory measures past and future travel over
	# [-.30, -.20] and [.40, .50] seconds, independent of mesh yaw.
	var before := _position_at(_clock - .20) - _position_at(_clock - .30)
	var after := path[2] - path[1]
	if not motor is Mover and not _cmc.times.is_empty():
		before = _cmc.velocity_at(-.30, -.20)
		after = _cmc.velocity_at(.40, .50) * .10
	starting = not velocity.is_zero_approx() and not goal.is_zero_approx() and after.length()*10. >= velocity.length()+1. and not _playing_database.ends_with("_Pivots")
	trajectory_turn = before.slide(Vector3.UP).signed_angle_to(after,Vector3.UP)
	# Pose Search uses the current and .70 s absolute velocity channels for
	# play rate. The normalized +1 s direction channel cannot supply speed.
	rate_speed_sum = velocity.length() + 60. * (path[4] - path[3]).length()
	speeds[0] = inv*velocity
	speeds[1] = inv * ((path[4] - path[3]) * 60.)
	speeds[2] = inv * ((path[6] - path[5]) * 60.)
	for i in HORIZONS.size():
		var future_point := path[TRAJECTORY_SAMPLES[i]]
		var travel := inv * future_point
		var heading := goal_angle
		if not motor is Mover and not _cmc.times.is_empty():
			var direction: Vector3 = _cmc.facing_at(HORIZONS[i])
			heading = atan2(-direction.x,-direction.z)
		travel.y = angle_difference(yaw,heading)
		query[i+2] = travel

func _position_at(time: float) -> Vector3:
	if time <= _times[0]: return _history[0]
	var i := _times.bsearch(time)
	if i >= _times.size(): return _history[-1]
	return _history[i-1].lerp(_history[i],inverse_lerp(_times[i-1],_times[i],time))

# Query 1 goes from the current root to the past. Require the previous
# segment and the instantaneous velocity to agree before using a tiny
# side component to choose between two otherwise valid turns.
func has_lateral_travel(course: Vector3) -> bool:
	const MIN_LATERAL_SPEED := .001
	var lateral := speeds[0].cross(course).y
	var prior := -query[1].cross(course).y
	return absf(lateral) > MIN_LATERAL_SPEED and absf(prior) > MIN_LATERAL_SPEED * HISTORY_TIME \
			and lateral * prior > 0.

func _cost(rows: PackedVector3Array, k: int, limit: float) -> float:
	# The past trajectory input is a position channel; its stored heading
	# component is not a feature of this schema.
	var cost := .3 * (rows[k + 1] - query[1]).slide(Vector3.UP).length_squared()
	for i in [2,3]:
		var diff := rows[k+i]-query[i]
		cost += .68*(diff.x*diff.x+diff.z*diff.z)+.75*(1.-cos(diff.y))
	cost *= maxf(0., settings.trajectory_weight)
	if cost >= limit: return cost
	var velocity_cost := .10*rows[k+15].distance_squared_to(speeds[0])
	velocity_cost += .037*rows[k+16].distance_squared_to(speeds[1])
	# Keep direction distinct from a speed error at the longest horizon.
	var direction_weight := .056 * maxf(_goal.length_squared(), speeds[0].length_squared())
	velocity_cost += direction_weight * rows[k + 17].normalized().distance_squared_to(speeds[2].normalized())
	cost += velocity_cost * maxf(0., settings.velocity_weight)
	if cost >= limit or pose.is_empty():
		return cost
	var pose_cost := 1.5*(pose[5]-pose[7]).distance_squared_to(rows[k+5]-rows[k+7])
	for j in [5,7,9]:
		pose_cost += 3.*pose[j].distance_squared_to(rows[k+j])
		pose_cost += .014*pose[j+1].distance_squared_to(rows[k+j+1])
	var contact := pose[11]-rows[k+11]
	return cost + pose_cost * maxf(0., settings.body_weight) + maxf(0., settings.contact_weight)*.24*(contact.x*contact.x+contact.y*contact.y)

static func _sample(rows: PackedVector3Array, frame: float, channel: int) -> Vector3:
	var cursor := maxf(frame, 0.)
	var row := mini(int(cursor) * Bank.WIDTH, rows.size() - Bank.WIDTH)
	var next := mini(row + Bank.WIDTH, rows.size() - Bank.WIDTH)
	return rows[row + channel].lerp(rows[next + channel], cursor - int(cursor))

static func trajectory_play_rate(rows: PackedVector3Array, cursor: float, query_speed: float) -> float:
	var current := _sample(rows, cursor, 15).slide(Vector3.UP).length()
	var predicted := _sample(rows, cursor, 16).slide(Vector3.UP).length()
	var recorded := current + predicted
	return clampf(query_speed / recorded, .85, 1.15) if recorded > .0001 else 1.

func _relative_foot_speed(rows: PackedVector3Array, frame: float, channel: int) -> Vector3:
	# PSS_Default differentiates positions in their own character spaces.
	# The stored absolute foot velocity still serves the planted slip cost.
	var before := maxf(0., frame - Bank.FPS / 60.)
	var after := maxf(frame, Bank.FPS / 60.)
	return (_sample(rows, after, channel) - _sample(rows, before, channel)) * 60.

# Compare the same two feet as the UE pose schema. Per-foot contact and
# ankle position also distinguish poses with the same foot-to-foot vector.
func _foot_pose_cost(rows: PackedVector3Array, cursor: float, from: PackedVector3Array, warp: float) -> float:
	var left := _sample(rows, cursor, 5).rotated(Vector3.UP, warp)
	var right := _sample(rows, cursor, 7).rotated(Vector3.UP, warp)
	var cost := 2. * (from[5] - from[7]).distance_squared_to(left - right)
	cost += 2. * (from[5].distance_squared_to(left) + from[7].distance_squared_to(right))
	for index in [6, 8]:
		var velocity := _relative_foot_speed(rows, cursor, index - 1).rotated(Vector3.UP, warp)
		cost += .02 * from[index].distance_squared_to(velocity)
	var contact := from[11] - _sample(rows, cursor, 11)
	return cost + .35 * (contact.x * contact.x + contact.y * contact.y)

# Advance each active blend layer without mutating its cursor. This includes
# the last pivot when a player changes their mind before the fade completes.
func _continuation(layers: Array, t: float) -> PackedVector3Array:
	var sample_pose := PackedVector3Array()
	sample_pose.resize(Bank.WIDTH)
	for i in layers.size():
		var layer = layers[i]
		var cursor: float = layer.frame + t * layer.rate * Bank.FPS
		cursor = fposmod(cursor, layer.end) if layer.cyclic else minf(cursor, layer.end)
		for index in range(5, 12):
			var value := _sample(layer.rows, cursor, index)
			if index == 6 or index == 8:
				value = _relative_foot_speed(layer.rows, cursor, index - 1).rotated(Vector3.UP, layer.warp)
			elif index < 9:
				value = value.rotated(Vector3.UP, layer.warp)
			elif index < 11:
				value = value.rotated(Vector3.UP, layer.warp * settings.spine_share)
			var bone := &"pelvis" if index == 9 or index == 10 else (&"foot_r" if index == 7 or index == 8 else &"foot_l")
			var weight: float = 1. if i == 0 else layer.weight_at(layer.age + t, bone)
			var mixed := sample_pose[index].lerp(value,weight)
			if index == 11 and i > 0:
				mixed.y = lerpf(sample_pose[index].y,value.y,layer.weight_at(layer.age+t,&"foot_r"))
			sample_pose[index] = mixed
	return sample_pose

func choose_stop(keys: PackedStringArray, prefix: String) -> bool:
	var eligible := PackedStringArray()
	for key in keys:
		if key.begins_with(prefix):
			eligible.append(key)
	choose(eligible)
	return not result.is_empty()

func choose_slide(keys: PackedStringArray, layers: Array, fade: float, first: int) -> void:
	_db = {}
	candidates = 0
	pruned = 0
	evaluated = 0
	count += 1
	search_serial += 1
	search_database = active_database if not _db.is_empty() else ""
	best_cost = INF
	result = ""
	var lead := _continuation(layers, 0.)
	var half := _continuation(layers, fade * .5)
	var half_step := fade * .5 * Bank.FPS
	for key in keys:
		var rows: PackedVector3Array = bank.features[key]
		# The final running step before the player settles into the slide.
		var begin := maxi(first,14) if first<20 else 14
		for i in range(begin,20):
			candidates += 1
			var cost := _cost(rows, i * Bank.WIDTH, INF)
			if not layers.is_empty():
				cost += _foot_pose_cost(rows, i, lead, 0.)
				cost += _foot_pose_cost(rows, i + half_step, half, 0.)
			if cost < best_cost:
				best_cost = cost
				result = key
				frame = i

func recovery_transfer_side(sample: Playback.Sample) -> int:
	if not sample.key.begins_with("Slide_FootOut_Out_Moving_"):
		return -1
	var contacts := sample.feature(11)
	var secondary := minf(contacts.x,contacts.y)
	var next := _sample(sample.rows,sample.frame+1.,11)
	# Blend as the second foot accepts weight if the capsule is already
	# outpacing this source. Continuing to the nominal end would drag
	# the planted leg behind the source pose during the opposite swing.
	if (maxf(contacts.x,contacts.y) > FootPlacement.PLANT_CONTACT
			and secondary > .5 and secondary >= minf(next.x,next.y)
			and speeds[0].length() > sample.feature(15).slide(Vector3.UP).length()):
		return 0 if contacts.x < contacts.y else 1
	return -1

# Evaluate just the FK chains that reach the soles. Blending local rotations
# preserves the arc of the ball during toe-off as the outgoing stride fades.
func _slide_leg_pose(sample: Playback.Sample, cursor: float, age: float,
		locals: Array[Transform3D], blending: bool) -> void:
	cursor = fposmod(cursor, sample.end) if sample.cyclic else minf(cursor, sample.end)
	var a := int(cursor)*sample.stride
	var b := mini(int(cursor)+1,sample.end)*sample.stride
	var t := cursor-int(cursor)
	var yaw := _sample(sample.rows,cursor,0).x
	var root := Quaternion(Vector3.UP,sample.warp*settings.spine_share-yaw)*sample.rotation(a).slerp(sample.rotation(b),t)
	for slot in _slide_bones.size():
		var offset := _slide_bones[slot]*Bank.CHANNELS
		var point := sample.point(a+offset).lerp(sample.point(b+offset),t)
		var rotation := sample.rotation(a+offset).slerp(sample.rotation(b+offset),t)
		if _slide_parents[slot] < 0:
			point = root*point
			rotation = root*rotation
		if blending:
			var weight := sample.weight_at(age,SLIDE_CHAIN[slot])
			var previous := locals[slot].basis.get_rotation_quaternion()
			point = locals[slot].origin.lerp(point,weight)
			if sample.profiled:
				if previous.dot(rotation) < 0.:
					rotation = -rotation
				rotation = (previous*(1.-weight)+rotation*weight).normalized()
			else:
				rotation = previous.slerp(rotation,weight)
		locals[slot] = Transform3D(Basis(rotation),point)

func _slide_risk(sample: Playback.Sample, path: PackedVector3Array, outgoing: Array,
		previous: PackedVector3Array, hip: float, dt: float) -> Vector2:
	var risk := Vector2.ZERO
	for tick in path.size():
		var locals: Array[Transform3D] = outgoing[tick].duplicate()
		_slide_leg_pose(sample,sample.frame+tick*dt*Bank.FPS,(tick+1)*dt,locals,true)
		risk.y = maxf(risk.y,absf(locals[0].origin.y-hip))
		hip = locals[0].origin.y
		for side in 2:
			var index: int = SLIDE_SOLES[side]
			var sole := locals[index]
			var parent := _slide_parents[index]
			while parent >= 0:
				sole = locals[parent]*sole
				parent = _slide_parents[parent]
			var point := sole.origin.rotated(Vector3.UP,PI)+path[tick]
			var height := maxf(point.y,previous[side].y)
			var support := 1.-smoothstep(.5*FootPlacement.PLANT_HEIGHT,FootPlacement.PLANT_HEIGHT,height)
			risk.x = maxf(risk.x,support*(point-previous[side]).slide(Vector3.UP).length())
			previous[side] = point
	return risk

func adjust_slide_entry_fade(player: Playback, remaining: float, dt: float) -> void:
	var entry := player.current
	var base_fade := entry.fade
	if player.layers.size() < 2 or _history.size() < 2 or dt <= 0.:
		return
	if _slide_bones.is_empty():
		var bones := PackedInt32Array()
		var parents := PackedInt32Array()
		for name in SLIDE_CHAIN:
			var bone := bank.bones.find(String(name))
			if bone < 0:
				return
			var parent := player.rig.get_bone_parent(player.slots[bone])
			parents.append(bones.find(player.slots.find(parent)))
			bones.append(bone)
		_slide_bones = bones
		_slide_parents = parents
	var speed := speeds[0].length()
	var course := speeds[0].normalized()
	var drag := maxf(0.,speed-motor.crouch)/remaining
	var path := PackedVector3Array([Vector3.ZERO])
	# Include the first steps past the end of the fade so the correction
	# cannot just postpone the low-foot sweep.
	var ticks := ceili(SLIDE_MAX_BLEND/dt)+2
	var outgoing := []
	for tick in range(ticks+1):
		if tick > 0:
			path.append(path[-1]+course*maxf(0.,speed-drag*dt*tick)*dt)
		var locals: Array[Transform3D] = []
		locals.resize(_slide_bones.size())
		var elapsed := (tick+1)*dt
		for i in range(player.layers.size()-1):
			var layer := player.layers[i]
			_slide_leg_pose(layer,layer.frame+elapsed*layer.rate*Bank.FPS,layer.age+elapsed,locals,i>0)
		outgoing.append(locals)
	var last_capsule := reference.basis.transposed()*(_history[-2]-reference.origin)
	var soles := PackedVector3Array()
	for index in SLIDE_SOLES:
		var point := player.rig.get_bone_global_pose(player.slots[_slide_bones[index]]).origin
		soles.append(last_capsule+point.rotated(Vector3.UP,PI))
	# Preserve the recorded descent velocity when a longer fade holds the
	# outgoing torso higher at the beginning of the slide.
	var hip_limit := 0.
	var last_frame := mini(entry.end,ceili(entry.frame+ticks*Bank.FPS*dt))
	for i in range(int(entry.frame),last_frame):
		var change := entry.rows[(i+1)*Bank.WIDTH+9].y-entry.rows[i*Bank.WIDTH+9].y
		hip_limit = maxf(hip_limit,absf(change)*Bank.FPS*dt*1.15)
	var travel_per_tick := speed*dt
	var best := INF
	var best_fade := base_fade
	for extra in range(ceili((SLIDE_MAX_BLEND-base_fade)/dt)+1):
		entry.fade = minf(base_fade+extra*dt,SLIDE_MAX_BLEND)
		var risk := _slide_risk(entry,path,outgoing,soles.duplicate(),player.pose[9].y,dt)
		if extra == 0 or (risk.x < best and risk.y <= hip_limit):
			best = risk.x
			best_fade = entry.fade
		if best <= travel_per_tick:
			break
	entry.fade = best_fade

# One actor owns one history. The same source sequence in two databases
# has different pose indices. PoseJumpThresholdTime=(0,0) on both 5.9
# anim nodes, so only visited poses are excluded, never adjacent frames.
func track(key: String, cursor: float, group: String) -> void:
	_playing_frame = -1
	if not _schema or group.is_empty(): return
	var name := active_database
	if name.is_empty() or not name.ends_with("_"+group):
		name = _playing_database
	if name.is_empty() or not name.ends_with("_"+group): return
	var db: Dictionary = _schema.databases[name]
	if key not in db.clips: return
	var index := roundi(cursor)
	if index<0 or index>=bank.count(key): return
	var metadata: Dictionary = _schema.metadata.get(key,{})
	if not metadata.is_empty() and metadata.excluded[index]: return
	_playing = key
	_playing_frame = index
	_playing_database = name
	_record(name,key,index)

func _record(database_name: String, key: String, index: int) -> void:
	if _history_limit<=0. or (database_name.is_empty() and settings.repeat_penalty<=0.): return
	var times: Dictionary = _recent.get_or_add(database_name+"/"+key,{})
	times[index] = _clock

func remember(key: String, cursor: float) -> void:
	_record(active_database,key,roundi(cursor))

func _penalty(times: Dictionary, index: int) -> float:
	var age: float = _clock - times.get(index,-INF)
	if age > _history_limit: return 0.
	if not _db.is_empty(): return INF
	return maxf(0.,settings.repeat_penalty) * (1.-smoothstep(0.,_history_limit,age))

static func _distance_squared(box: Vector4, point: Vector3) -> float:
	var x := point.x - clampf(point.x,box.x,box.z)
	var z := point.z - clampf(point.z,box.y,box.w)
	return x*x+z*z

static func _score(rows: PackedVector3Array, frame_index: int, target: PackedVector3Array,
		weights: PackedFloat64Array, cost: float, limit: float) -> float:
	var offset := frame_index*Schema.WIDTH
	for j in Schema.WIDTH:
		if cost >= limit: break
		cost += weights[j]*rows[offset+j].distance_squared_to(target[j])
	return cost

# Same contract as GaspPoseIndex.nearest: winner, tested, skipped, has support.
static func _scan(rows: PackedVector3Array, target: PackedVector3Array, params: PackedFloat64Array,
		boxes: PackedVector4Array) -> Vector4i:
	const P := Schema.WIDTH
	var cursor := int(params[P])
	var end := int(params[P+1])
	var stride := int(params[P+2])
	var support := int(params[P+3])
	var best := params[P+5]
	var hit := Vector4i(-1,0,0,int(params[P+6]))
	while cursor <= end:
		var block := cursor / Bank.BLOCK
		var stop := end+1
		if not boxes.is_empty():
			stop = mini(stop,(block+1)*Bank.BLOCK)
			if is_finite(best) and (support < 0 or hit.w):
				var bound := params[0]*_distance_squared(boxes[block*2],target[0])
				bound += params[1]*_distance_squared(boxes[block*2+1],target[1])
				if bound > best + .00001*(1.+absf(best)):
					hit.z += stop-cursor
					cursor = stop
					continue
		for index in range(cursor,stop,stride):
			var cost := params[P+7+index] if params.size()>P+7 else 0.
			if is_inf(cost): continue
			var match_leg := support >= 0 and rows[index*P+13][support] > params[P+4]
			if match_leg and not hit.w:
				best = INF
				hit.w = 1
			elif hit.w and not match_leg:
				continue
			hit.y += 1
			cost = _score(rows,index,target,params,cost,best)
			if cost < best:
				best = cost
				hit.x = index
		cursor = stop
	return hit

func _rows(key: String) -> PackedVector3Array:
	if _db.get("schema")=="PSS_Jump" and _schema.jump_rows.has(key): return _schema.jump_rows[key]
	if _db.get("schema")=="PSS_Idle" and _schema.idle_rows.has(key): return _schema.idle_rows[key]
	if _schema and _schema.ground_rows.has(key): return _schema.ground_rows[key]
	var axes: PackedVector3Array
	if _schema: axes = _schema.pelvis_axes.get(key,PackedVector3Array())
	return bank.indexed_rows(key,axes)

func _metadata(key: String) -> Dictionary:
	if _db.is_empty() or key not in _db.clips: return {}
	return _schema.metadata.get(key,{})

func _asset_bias(key: String) -> float:
	if _db.is_empty(): return 0.
	return _db.bias + (_db.loop if _metadata(key).get("loop",false) else 0.)

func choose(keys: PackedStringArray, first := 0, last := 2147483647, tail := 17, support := -1, reselect := false, recovery := false) -> void:
	pruned = 0
	evaluated = 0
	count += 1
	search_serial += 1
	search_database = active_database if not _db.is_empty() else ""
	best_cost = INF
	result = ""
	var has_support := 0
	# UE Sparse is its own database. Downsampling it a second time would
	# change the selected frame and skip short admissible windows.
	var stride := maxi(1,settings.sparse_stride) if _db.is_empty() and sparse and reselect and support < 0 else 1
	var target := _vectors()
	var weights := _weights(recovery)
	for key in keys:
		var meta := {} if recovery else _metadata(key)
		var end := mini(bank.count(key)-1-(tail if meta.is_empty() else 0),last)
		if end < first: continue
		var rows := _rows(key)
		var recent: Dictionary = _recent.get(active_database+"/"+key,{}) if reselect else {}
		# A cost override can be negative, invalidating a distance-only lower bound.
		var bounded: bool = settings.use_bounds and _db.get("schema")!="PSS_Jump" and end-first >= Bank.BLOCK and stride == 1 and (meta.is_empty() or meta.modify.is_empty())
		var boxes := PackedVector4Array()
		if bounded:
			boxes = _schema.ground_bounds[key] if _schema and _schema.ground_bounds.has(key) else bank.bounds(key)
		var params := weights.duplicate()
		# Compare bounds against the remaining distance budget. A negative
		# asset bias must never cause us to prune a potentially better block.
		var bias := 0. if recovery else _asset_bias(key)
		params.append_array([first,end,stride,support,FootPlacement.PLANT_CONTACT,best_cost-bias,has_support])
		if not recent.is_empty() or not meta.is_empty():
			params.resize(Schema.WIDTH+7+bank.count(key))
			if not meta.is_empty():
				var excluded: PackedByteArray = meta.excluded
				var blocked: PackedByteArray = meta.blocked
				var modified: Dictionary = meta.modify
				for idx in range(first,end+1):
					if excluded[idx] or blocked[idx]:
						params[Schema.WIDTH+7+idx] = INF
					elif modified.has(idx):
						params[Schema.WIDTH+7+idx] = modified[idx]-_db.bias
			for idx in recent: params[Schema.WIDTH+7+idx] += _penalty(recent,idx)
		var hit := Vector4i(-2,0,0,0)
		if settings.use_native and native_available:
			hit = ClassDB.class_call_static(NATIVE,&"nearest",rows,target,params,boxes)
			if hit.x == -2:
				native_rejections += 1
			else:
				native_calls += 1
		if hit.x == -2:
			hit = _scan(rows,target,params,boxes)
		has_support = hit.w
		evaluated += hit.y
		pruned += hit.z
		if hit.x >= 0:
			frame = hit.x
			result = key
			var penalty := params[Schema.WIDTH+7+frame] if params.size()>Schema.WIDTH+7 else 0.
			best_cost = _score(rows,frame,target,weights,penalty,INF)+bias
	candidates = evaluated + pruned
	assert(result != "" or reselect or not _db.is_empty(), "Empty pose search window")

# SearchThrottleTime is zero on both imported animation nodes. During a
# continuation the chooser has already admitted the active database. Keep
# the exact source identity even if the actor crosses an LOD boundary.
func update_match(key: String, cursor: float, group: String, group_next := "", rate := 1.) -> bool:
	if not _schema or _playing_database.is_empty() or _playing!=key or group.is_empty(): return false
	if not _playing_database.ends_with("_"+group): return false
	var db: Dictionary = _schema.databases[_playing_database]
	if key not in db.clips: return false
	var options: PackedStringArray = db.clips
	if group.ends_with("_Stops"):
		# UE re-evaluates the chooser at the live capsule speed. A stop
		# can keep its continuing pose after its database falls below the
		# chooser's speed range, but may no longer enter a new stop pose.
		database(group)
		if _db.is_empty():
			options = PackedStringArray()
	active_database = _playing_database
	_db = db
	# UE updates the sequence clock before looking up the continuing
	# asset pose. In Godot the player evaluates only after this search.
	var meta: Dictionary = _schema.metadata[key]
	var index := roundi(cursor+_delta*Bank.FPS*rate)
	if meta.loop: index = posmod(index,bank.count(key))
	index = clampi(index,0,bank.count(key)-1)
	_playing_frame = -1 if meta.excluded[index] else index
	return improve(key,index,options,group_next)

# Disabled reselection applies to the playing asset only. Its continuation
# is still eligible. Never starve a mandatory entry, jump or support transfer.
func improve(key: String, cursor: int, candidates_in: PackedStringArray, group_next := "") -> bool:
	var metadata := _metadata(key)
	var cost := _score(_rows(key),cursor,_vectors(),_weights(),0.,INF)+_asset_bias(key)
	if not metadata.is_empty() and metadata.modify.has(cursor):
		cost += metadata.modify[cursor]-_db.bias
	var source := active_database
	var options := candidates_in
	var bias := -settings.continuation_bias
	var ratio := settings.change_ratio
	if not _db.is_empty():
		bias = _db.continuing if metadata.is_empty() else metadata.continuing.get(cursor,_db.continuing)
		ratio = 1.
		# The previous pose is scored with its source profile. New poses
		# use the databases selected by the current chooser context.
		if not group_next.is_empty() and not source.ends_with("_"+group_next):
			if bank.groups.has(group_next):
				var selected := database(group_next)
				if not _db.is_empty():
					options = selected
				else:
					active_database = source
					_db = _schema.databases[source]
		if active_database == source and key in _db.locked:
			options = candidates_in.duplicate()
			if key in options: options.remove_at(options.find(key))
			if options.is_empty():
				search_serial += 1
				search_database = active_database
				best_cost = cost+bias
				result = key
				frame = cursor
				candidates = 0
				return false
	elif cost < .35:
		return false
	choose(options,0,2147483647,17,-1,true)
	if not metadata.is_empty() and metadata.excluded[cursor]: return not result.is_empty()
	if not result.is_empty() and best_cost < cost*ratio+bias:
		return result!=key or frame!=cursor
	if active_database!=source and not source.is_empty():
		active_database = source
		search_database = source
		_db = _schema.databases[source]
	result = key
	frame = cursor
	best_cost = cost+bias
	return false
