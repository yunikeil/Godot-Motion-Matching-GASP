extends "res://mechanics/character/full_body/motor.gd"
## The sample's SmoothWalking, Sliding and Falling modes, in Godot units.
## Instantiate a separate resource for each character because walking has state.

const Trajectory = preload("mover_trajectory.gd")

const SMOOTHING_TIME := .10
const COLLISION_RESPONSE_TIME := .05
# The running GASP pawn overrides the base Falling mode and shared settings.
const INPUT_AIR_SPEED := 3.
const AIR_ACCELERATION := 5.
const AIR_TERMINAL_HORIZONTAL := 15.
const AIR_OVER_TERMINAL_DECELERATION := 8.
const AIR_TERMINAL_VERTICAL := 20.
const LANDING_BRAKE := 200.
const LANDING_BRAKE_DURATION := .20
const SLIDE_BOOST_DURATION := .20
# Swept movement in UE ignores displacements of 0.0004 cm or less.
const MIN_SWEEP_DISTANCE := .000004

## The sample's first StrafeStyle uses .5. Its other styles use -.1.
@export_range(-1., 1.) var strafe_sprint_alignment := .5

class WalkState extends RefCounted:
	var planned := Vector3.ZERO
	var output := Vector3.ZERO
	var acceleration := Vector3.ZERO
	var initialized := false
	var landing_time_left := 0.

var _walking := WalkState.new()
var _yaw_rate := 0.
var _command_yaw := 0.
var _control_yaw_rate := 0.
var trajectory := Trajectory.new()

func _init() -> void:
	walk = 1.65
	run = 3.75
	sprint = 5.85
	crouch = 1.65
	air_control = .50
	braking = 10.
	downshift = 3.

func reset_motion(velocity: Vector3 = Vector3.ZERO, keep_history := false) -> void:
	if not keep_history:
		trajectory = Trajectory.new()
	_walking.planned = velocity
	_walking.output = velocity
	_walking.acceleration = Vector3.ZERO
	_walking.initialized = true
	_yaw_rate = 0.
	_walking.landing_time_left = 0.

func can_sprint(input: Vector3, facing: Vector3, strafing: bool = false) -> bool:
	return not strafing or input.limit_length().dot(facing.normalized()) > strafe_sprint_alignment

func speed_limit(forward_limit: float, _velocity: Vector3, _facing: Vector3, _strafing: bool = false) -> float:
	# The walking blueprint selects a scalar by gait or crouch stance.
	return forward_limit

func acceleration_limit(speed: float, forward_limit: float) -> float:
	if is_equal_approx(forward_limit, sprint) and speed > run:
		return 3.
	return 8. if forward_limit >= run else 5.

func ground_friction(speed: float, _forward_limit: float) -> float:
	# The Mover turn strength transitions from 8 to 4 as speed rises.
	return lerpf(8., 4., clampf(inverse_lerp(run, sprint, speed), 0., 1.))

func advance(velocity: Vector3, input: Vector3, forward_limit: float, dt: float, airborne: bool = false, directional_limit: float = -1.) -> Vector3:
	if dt <= 0.:
		return velocity
	if airborne:
		_walking.landing_time_left = LANDING_BRAKE_DURATION
		_walking.initialized = false
		return _falling_velocity(velocity, input, dt)
	var target_speed := forward_limit if directional_limit < 0. else directional_limit
	return _walk_step(_walking, velocity, input.limit_length() * target_speed, forward_limit, dt)

# UE 5.9 uses the same inverse exponential approximation for the spring,
# turn response and recovery after an external velocity change.
static func _decay(x: float) -> float:
	return 1. / (1. + x * (1.00746054 + x * (.45053901 + x * .25724632)))

func _walk_step(state: WalkState, velocity: Vector3, target: Vector3, gait: float, dt: float) -> Vector3:
	# The sample's JustLanded delay keeps the stronger brake available even
	# when input is released a few ticks after touching the ground.
	var landing := state.landing_time_left > .000001
	state.landing_time_left = maxf(0., state.landing_time_left - dt)
	if not state.initialized:
		state.planned = velocity
		state.output = velocity
		state.acceleration = Vector3.ZERO
		state.initialized = true
	var match_strength := clampf(state.output.normalized().dot(velocity.normalized()), 0., 1.)
	var reconcile := 1. - _decay((1. - match_strength) * dt / (COLLISION_RESPONSE_TIME + .0001))
	var planned := state.planned.lerp(velocity, reconcile)
	var direction := target.normalized()
	var speed := velocity.length()
	if not target.is_zero_approx():
		var turn := ground_friction(speed, gait)
		planned = planned.lerp(direction * planned.length(), 1. - _decay(turn * dt * .5))
	var cap := maxf(planned.length(), target.length())
	if target.length_squared() * SPEED_SQUARED_TOLERANCE > velocity.length_squared():
		var change := direction * acceleration_limit(speed, gait) * dt
		if (target - planned).dot(change) >= planned.distance_squared_to(target):
			state.planned = target
		else:
			state.planned = (planned + change).limit_length(cap)
	else:
		var deceleration := downshift
		if target.is_zero_approx():
			deceleration = LANDING_BRAKE if landing else braking
		state.planned = planned.move_toward(target, deceleration * dt).limit_length(cap)
	# The sample's lead compensation is zero, so the spring tracks this tick's
	# planned velocity. Predictive queries run the same step on their own state.
	var rate := 2. / SMOOTHING_TIME
	var decay := _decay(rate * dt)
	var distance := velocity - state.planned
	var tangent := state.acceleration + rate * distance
	state.output = state.planned + (distance + tangent * dt) * decay
	state.acceleration = (state.acceleration - rate * tangent * dt) * decay
	if state.output.distance_squared_to(target) < .00000001:
		state.output = target
		if state.acceleration.length_squared() < .0000000001:
			state.acceleration = Vector3.ZERO
	if target.is_zero_approx() and state.output.length_squared() * dt * dt <= MIN_SWEEP_DISTANCE * MIN_SWEEP_DISTANCE:
		return Vector3.ZERO
	return state.output

func _falling_velocity(velocity: Vector3, input: Vector3, dt: float) -> Vector3:
	# UFallingMode supplies projected DirectionalIntent to ComputeVelocity.
	# The sample has zero ordinary falling deceleration and lateral friction.
	var air_input := (input.slide(Vector3.UP).limit_length() * air_control).limit_length()
	var wanted := INPUT_AIR_SPEED * air_input.length()
	var wanted_squared := SPEED_SQUARED_TOLERANCE * wanted * wanted
	var speed := velocity.length()
	if speed >= AIR_TERMINAL_HORIZONTAL and air_input.dot(velocity) > 0. \
			and velocity.length_squared() > wanted_squared:
		velocity *= maxf(wanted, speed - AIR_OVER_TERMINAL_DECELERATION * dt) / speed
	var cap := velocity.length() if velocity.length_squared() > wanted_squared else wanted
	return (velocity + air_input * AIR_ACCELERATION * dt).limit_length(cap)

func advance_vertical(vertical_speed: float, dt: float, ignore_gravity := false) -> float:
	var acceleration := 0. if ignore_gravity else gravity
	return clampf(vertical_speed - acceleration * dt, -AIR_TERMINAL_VERTICAL, AIR_TERMINAL_VERTICAL)

func slide_may_start(speed: float) -> bool:
	return speed > 3.8

func slide_should_end(speed: float) -> bool:
	return speed <= 2.

func move_slide(velocity: Vector3, input: Vector3, dt: float, age: float, floor_normal: Vector3) -> Vector3:
	_walking.initialized = false
	_walking.landing_time_left = 0.
	return _slide_step(velocity, input, dt, age, floor_normal)

func _slide_step(velocity: Vector3, input: Vector3, dt: float, age: float, floor_normal: Vector3) -> Vector3:
	var direction := input.normalized()
	var normal := floor_normal.normalized()
	var slope := -rad_to_deg(asin(clampf(normal.dot(direction), -1., 1.)))
	var limit := 1.
	if slope <= -10.:
		limit = lerpf(5., 8., clampf(inverse_lerp(-10., -40., slope), 0., 1.))
	# The first slide move is generated before its activation enables the boost.
	# GenerateMove then reads the cap from the previous call to GenerateWalkMove,
	# so its last boosted target lasts through the tick when the timer expires.
	var boost := age > dt + .000001 and age <= SLIDE_BOOST_DURATION + dt + .000001
	var boost_cap := age > dt + .000001 and age <= SLIDE_BOOST_DURATION + 2. * dt + .000001
	if boost_cap:
		limit = 8.
	var desired := direction * limit * minf(input.length(), 1.)
	# SmoothWalking classifies the step using incoming speed. Turning can reduce
	# the intermediate velocity without switching the step to acceleration.
	var accelerating := desired.length_squared() * SPEED_SQUARED_TOLERANCE > velocity.length_squared()
	if not direction.is_zero_approx():
		velocity = velocity.lerp(direction * velocity.length(), 1. - _decay(.5 * dt))
	if accelerating:
		var change := direction * (20. if boost else 3.) * dt
		var difference := desired - velocity
		if difference.dot(change) >= difference.length_squared():
			return desired
		return (velocity + change).limit_length(maxf(velocity.length(), desired.length()))
	var deceleration := lerpf(5., 20., clampf(inverse_lerp(10., 40., slope), 0., 1.))
	return velocity.move_toward(desired, deceleration * dt)

func advance_facing(current_yaw: float, target_yaw: float, speed: float, dt: float,
		has_input: bool = true, airborne: bool = false, sliding: bool = false, control_yaw_rate: float = 0.) -> float:
	if dt <= 0.:
		return current_yaw
	_command_yaw = target_yaw
	_control_yaw_rate = control_yaw_rate
	if airborne:
		var yaw := rotate_toward(current_yaw, target_yaw, deg_to_rad(300.) * dt)
		_yaw_rate = angle_difference(current_yaw, yaw) / dt
		return yaw
	var offset := angle_difference(target_yaw, current_yaw)
	# BP_MovementMode_Walking limits incoming angular momentum on hard turns.
	# Near a reversal the character must be able to catch a rotating camera.
	if not sliding and absf(offset) >= deg_to_rad(135.):
		var limit := deg_to_rad(1000.)
		var camera_rate := clampf(control_yaw_rate, -limit, limit)
		_yaw_rate = clampf(_yaw_rate, -limit, camera_rate) if offset > 0. else clampf(_yaw_rate, camera_rate, limit)
	var time := lerpf(.4, .8, clampf(inverse_lerp(run, sprint, speed), 0., 1.))
	time = lerpf(time, .20, clampf(inverse_lerp(deg_to_rad(90.), deg_to_rad(135.), absf(offset)), 0., 1.))
	if not has_input:
		time = .20
	if sliding:
		# BP_MovementMode_Slide keeps the facing goal inside the shortest arc.
		var limit := deg_to_rad(179.)
		offset = clampf(offset, -limit, limit)
		time = .15
	var rate := 2. / time
	var tangent := _yaw_rate + rate * offset
	var decay := _decay(rate * dt)
	_yaw_rate = (_yaw_rate - rate * tangent * dt) * decay
	var next_offset := (offset + tangent * dt) * decay
	if absf(next_offset) < deg_to_rad(.1):
		_yaw_rate = (next_offset - offset) / dt
	return current_yaw + _yaw_rate * dt

func _copy_walk_state() -> WalkState:
	var state := WalkState.new()
	state.landing_time_left = _walking.landing_time_left
	state.initialized = _walking.initialized
	state.planned = _walking.planned
	state.output = _walking.output
	state.acceleration = _walking.acceleration
	return state

func update_trajectory(dt: float, point: Vector3, yaw: float, velocity: Vector3,
		input: Vector3, gait: float, airborne: bool, slide_age: float, floor_normal: Vector3,
		ignore_gravity := false) -> void:
	trajectory.update(dt, point, yaw, velocity, _yaw_rate, _predict_trajectory.bind(
			point, yaw, velocity, input, gait, airborne, slide_age, floor_normal, ignore_gravity,
			_copy_walk_state(), _yaw_rate, _command_yaw, _control_yaw_rate))

func _predict_trajectory(point: Vector3, yaw: float, velocity: Vector3, input: Vector3,
		gait: float, airborne: bool, slide_age: float, floor_normal: Vector3, ignore_gravity: bool,
		state: WalkState, yaw_rate: float, command_yaw: float, control_yaw_rate: float) -> PackedFloat64Array:
	var simulated := get_script().new() as Resource
	simulated.run = run
	simulated.sprint = sprint
	simulated._yaw_rate = yaw_rate
	var dt := PackedFloat32Array([Trajectory.SIMULATION_STEP])[0]
	var step_ms := PackedFloat32Array([dt * 1000.])[0]
	var samples := PackedFloat64Array()
	var sliding := slide_age >= 0.
	var vertical := velocity.y
	velocity = velocity.slide(Vector3.UP)
	var target := input.limit_length() * gait
	var count := floori(Trajectory.PREDICTION_COUNT * Trajectory.PREDICTION_STEP / dt) + 2
	for index in count:
		var facing := Quaternion(Vector3.UP, yaw + Trajectory.VISUAL_YAW)
		samples.append_array(PackedFloat64Array([index * step_ms, point.x, point.y, point.z,
				facing.x, facing.y, facing.z, facing.w]))
		# GetPredictedTrajectory calls GenerateMove on the current mode.
		# Collision sweeps and movement mode transitions belong to live simulation.
		var incoming_speed := velocity.length()
		if airborne:
			velocity = _falling_velocity(velocity, input, dt)
			vertical = advance_vertical(vertical, dt, ignore_gravity)
		elif sliding:
			velocity = _slide_step(velocity, input, dt, slide_age + (index + 1) * dt, floor_normal)
		else:
			velocity = _walk_step(state, velocity, target, gait, dt)
		point += (velocity + Vector3.UP * vertical) * dt
		yaw = simulated.advance_facing(yaw, command_yaw, incoming_speed, dt,
				not input.is_zero_approx(), airborne, sliding, control_yaw_rate)
	return samples

func forecast(velocity: Vector3, goal: Vector3, horizons: Array, forward_limit: float = -1., _facing: Vector3 = Vector3.ZERO) -> PackedVector3Array:
	var state := _copy_walk_state()
	var gait := forward_limit if forward_limit >= 0. else goal.length()
	var path := PackedVector3Array()
	var step := Trajectory.SIMULATION_STEP
	var index := 0
	var previous := Vector3.ZERO
	var point := Vector3.ZERO
	for horizon in horizons:
		while index * step < horizon - .000001:
			previous = point
			velocity = _walk_step(state, velocity, goal, gait, step)
			point += velocity * step
			index += 1
		path.append(previous.lerp(point, clampf(horizon / step - index + 1., 0., 1.)))
	return path

func trajectory_snapshot() -> Dictionary:
	return trajectory.snapshot()
