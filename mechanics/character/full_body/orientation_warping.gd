extends RefCounted

## One instance per live animation sample. The 5.9 GASP blend graphs use
## graph mode, Z-up (Godot Y-up), Enable_Warping, LastNonZeroVelocity and
## TargetTime = 0. Translation is in metres in the previous root's frame.
const RELEVANCE := .00001
const SMALL_NUMBER := 1.e-8
var angle := 0.
var target := 0.
var _previous_direction := Vector3.ZERO
var _previous_rotation := 0.
var _pending := 0.
var _first := true

func reset() -> void:
	_first = true
	angle = 0.
	target = 0.
	_previous_direction = Vector3.ZERO

static func _signed(a: Vector3, b: Vector3) -> float:
	var arc := acos(clampf(a.dot(b),-1.,1.))
	return -arc if a.cross(b).y < 0. else arc

static func _interp(value: float, desired: float, dt: float, speed: float) -> float:
	var distance := desired-value
	if speed <= 0. or distance*distance < SMALL_NUMBER:
		return desired
	return value + distance*clampf(dt*speed,0.,1.)

func evaluate(delta: Vector3, rotation: float, direction: Vector3, alpha: float,
		dt: float, profile: Dictionary, response: float) -> Vector3:
	alpha = clampf(alpha,0.,1.)
	if alpha <= RELEVANCE:
		# SkeletalControlBase skips the node until it regains relevance.
		reset()
		return delta
	if dt <= 0.:
		return delta

	target = 0.
	var planar := delta.slide(Vector3.UP)
	var min_distance: float = profile.get("min_speed",.10)*dt
	if planar.length_squared() >= min_distance*min_distance:
		var locomotion := direction.slide(Vector3.UP).normalized()
		if direction.length_squared() <= SMALL_NUMBER*.0001:
			# Unconnected LocomotionAngle defaults to zero in both graphs.
			locomotion = Vector3.FORWARD
		var incoming := planar.normalized() if not planar.is_zero_approx() else _previous_direction
		target = _signed(incoming,locomotion)
		var reverse := deg_to_rad(profile.get("reverse",135.))
		if reverse > 0. and absf(target)>reverse:
			target += -PI if target>0. else PI
			incoming = -incoming

		if not _previous_direction.is_zero_approx():
			# Undo the previous tick's root rotation before comparing motion
			# vectors. Large pivot discontinuities pause even outstanding debt.
			var prior := _previous_direction.rotated(Vector3.UP,-_previous_rotation)
			var change := _signed(incoming,prior)
			if absf(change) < deg_to_rad(profile.get("compensation_max",45.)):
				_pending += change
				var applied := _interp(0.,_pending,dt,profile.get("compensation",45.))
				angle = wrapf(angle+applied,-PI,PI)
				_pending -= applied
		_previous_direction = incoming
		# The root motion attribute uses the entire target. Only the skeletal
		# rotation below is affected by interpolation and the clip's curve.
		delta = planar.rotated(Vector3.UP,target)
	_previous_rotation = rotation

	var limit := deg_to_rad(profile.get("max_warp",180.))
	if _first or response <= 0.:
		angle = target
	else:
		angle = clampf(_interp(angle,target,dt,response),angle-limit,angle+limit)
	angle = clampf(angle,-limit,limit)*alpha
	_first = false
	return delta
