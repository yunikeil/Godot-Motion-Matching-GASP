extends RefCounted

## Horizontal specialization of UE 5.9 FAnimNode_Steering. Each live blend
## sample owns two serial controls (travel followed by turn-in-place).
const Bank = preload("bank.gd")
const Graph = preload("anim_graph.gd")

class Channel:
	var velocity := 0.
	var alpha := -1.
	var last := false
	var start := 0.
	var elapsed := 0.

	func blend(enabled: bool, enter: float, exit: float, dt: float) -> void:
		if alpha < 0.:
			alpha = float(enabled)
			last = enabled
			return
		var target := float(enabled)
		if enabled != last:
			last = enabled
			start = alpha
			elapsed = 0.
		if alpha == target: return
		var duration := enter if enabled else exit
		elapsed += dt
		alpha = lerpf(start,target,clampf(elapsed/duration,0.,1.)) if duration>0. else target

	func correct(delta: float, predicted: float, error: float, dt: float, half_time: float,
			threshold: float, low: float, high: float, additive: bool) -> float:
		if alpha<=0. or dt<=0.: return delta
		if absf(predicted)>threshold and predicted!=0.:
			# Unwrap toward the predicted endpoint, preserving the turn side
			# when the target and the authored endpoint straddle +/- pi.
			var ratio := (predicted + angle_difference(predicted,error))/predicted
			var scale := lerpf(1., clampf(ratio,low,high), alpha)
			delta *= scale
			error = angle_difference(predicted*scale,error)
		if not additive: return delta
		if half_time<=0.:
			velocity = 0.
			return delta + error*alpha
		# CriticalSpringDamperQuat starts at identity on every evaluation.
		# Retain angular velocity, never a previously added orientation.
		var frequency := 2.*log(2.)/half_time
		var decay := Graph.Root.inv_exp(frequency*dt)
		var slope := velocity - frequency*error
		velocity = (velocity-frequency*slope*dt)*decay
		var correction := error+decay*(dt*slope-error)
		return delta+angle_difference(0.,correction)*alpha

var _channels := {}
var _active := 0
var _moving := false
var _air := false
var _slide := false
var _mover := false
var _loop := false
var _profile := {}
var _trajectory: PackedVector3Array

func reset():
	_channels.clear()

func begin(player, trajectory: PackedVector3Array, mover: bool, moving: bool, airborne: bool, slide: bool):
	_profile = player.graph
	_mover = mover
	_moving = moving
	_air = airborne
	_slide = slide
	_loop = player.current.cyclic
	_trajectory = trajectory
	_active = player.current.get_instance_id()
	var live := {}
	for sample in player.layers:
		if sample.frozen: continue
		var id: int = sample.get_instance_id()
		live[id] = _channels[id] if _channels.has(id) else [Channel.new(),Channel.new()]
	_channels = live

static func curve(keys: Array, t: float) -> float:
	if keys.is_empty() or keys[0].is_empty(): return 0.
	var times: Array = keys[0]
	var values: Array = keys[1]
	var i := times.bsearch(t)
	if i == 0: return values[0]
	if i == times.size(): return values.back()
	return lerpf(values[i-1],values[i],inverse_lerp(times[i-1],times[i],t))

static func _root_yaw(sample, cursor: float) -> float:
	var cycles := floori(cursor/sample.end) if sample.cyclic else 0
	cursor = clampf(cursor-cycles*sample.end,0.,sample.end)
	var first := floori(cursor)*Bank.WIDTH
	var last := mini(first+Bank.WIDTH,sample.end*Bank.WIDTH)
	var angle := lerpf(sample.rows[first].x,sample.rows[last].x,fposmod(cursor,1.))
	return angle + cycles*(sample.rows[sample.end*Bank.WIDTH].x-sample.rows[0].x)

static func remaining_yaw(sample, seconds: float) -> float:
	if seconds<=0. or sample.end<=0: return 0.
	# The blend stack exposes the sequence time during Update, before the
	# asset player advances for this evaluation.
	var start: float = sample.before
	return angle_difference(_root_yaw(sample,start),_root_yaw(sample,start+seconds*Bank.FPS))

func _facing(seconds: float) -> float:
	# Facing is stored relative to the simulated root. The query contains
	# future trajectory samples at 0.35, 0.70 and 1.00 seconds.
	if seconds<=.35: return _trajectory[2].y
	if seconds<.70: return lerp_angle(_trajectory[2].y,_trajectory[3].y,inverse_lerp(.35,.70,seconds))
	return lerp_angle(_trajectory[3].y,_trajectory[4].y,clampf(inverse_lerp(.70,1.,seconds),0.,1.))

func adjust(sample, dt: float) -> float:
	if dt<=0. or _profile.is_empty(): return sample.turn
	var active: bool = _active==sample.get_instance_id()
	var channels: Array = _channels[sample.get_instance_id()]
	var motion: Channel = channels[0]
	var turn: Channel = channels[1]
	var enabled := active and (_moving or _air)
	if _mover: enabled = ((active or _loop) and _moving) or _air or _slide
	var t: float = sample.before/Bank.FPS
	var seconds := .5
	var turn_weight := 0.
	if _mover:
		var curves: Dictionary = _profile.get("steering_curves",{}).get(sample.source_key,{})
		turn_weight = curve(curves.get("enable_turninplacesteering",[]),t)
		seconds = lerpf(.10,1.50,clampf(curve(curves.get("steeringtargettime",[]),t),0.,1.))
	var turning: bool = sample.key.begins_with("Stand_Turn_") or sample.key.begins_with("Crouch_Idle_Turn_")
	motion.blend(enabled,_profile.steering_blend,_profile.steering_release,dt)
	if _profile.turn_curve:
		turn.alpha = clampf(turn_weight,0.,1.)
	else:
		turn.blend(turning,_profile.turn_blend,_profile.turn_release,dt)
	var yaw_delta: float = sample.turn
	var speed: float = sample.delta.length()/dt
	var error := _facing(seconds)
	if motion.alpha>0. and speed>_profile.speed_threshold:
		yaw_delta = motion.correct(yaw_delta,remaining_yaw(sample,_profile.steering_time),error,dt,
			_profile.steering_half,deg_to_rad(_profile.angle_threshold),_profile.min_scale,_profile.max_scale,
			speed>_profile.additive_speed)
	if turn.alpha>0. and speed>_profile.turn_speed_threshold:
		yaw_delta = turn.correct(yaw_delta,remaining_yaw(sample,_profile.turn_time),error,dt,
			_profile.turn_half,deg_to_rad(_profile.turn_angle_threshold),_profile.turn_min_scale,_profile.turn_max_scale,
			speed>_profile.turn_additive_speed)
	return yaw_delta
