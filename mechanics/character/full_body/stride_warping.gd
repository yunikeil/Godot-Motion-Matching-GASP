extends RefCounted

## Mover's BlendStack input has two component-space CopyBone nodes before
## StrideWarping. All transforms belong to this clip, prior to stack blending.
const Bank = preload("bank.gd")
const BONES := ["root","pelvis","ik_foot_root","thigh_l","calf_l","foot_l","ik_foot_l",
		"thigh_r","calf_r","foot_r","ik_foot_r"]
const STEP := 1./60.
var scale := 1.
var _started := false
var _direction := Vector3.ZERO
var _alpha := 0.
var _spring := Vector3.ZERO
var _velocity := Vector3.ZERO
var _remaining := 0.
var pose: Dictionary[int,Transform3D] = {}

static func indices(bones: PackedStringArray) -> PackedInt32Array:
	var result := PackedInt32Array()
	for bone in BONES:
		var index := bones.find(bone)
		if index < 0: return PackedInt32Array()
		result.append(index)
	return result

func update(dt: float, speed: float, delta: Vector3, weight: float) -> Vector3:
	_alpha = clampf(weight,0.,1.)
	if _alpha<=.00001 or speed<0. or dt<=0.:
		_alpha = 0.
		return delta
	var root_speed := delta.length()/dt
	var target := 1. if root_speed<=.1 else clampf(speed/root_speed,0.,1.)
	if _started and absf(target-scale)>=.0001:
		scale = lerpf(scale,target,minf(dt*10.,1.))
	else:
		scale = target
	_started = true
	_direction = delta.slide(Vector3.UP).normalized()
	return delta*scale

func _pelvis_offset(hip: Vector3, feet: Array[Transform3D], goals: PackedVector3Array, dt: float) -> Vector3:
	var adjusted := hip
	for iteration in 3:
		var previous := adjusted
		adjusted = Vector3.ZERO
		for i in 2:
			var length := hip.distance_to(feet[i].origin)
			adjusted += (goals[i]+(previous-goals[i]).normalized()*length)*.5
		if previous.distance_to(adjusted)<=.0001: break
	var target := adjusted-hip
	# RK4 for the sample's critically damped unit spring. Its 2x2 system
	# matrix is -I + N with N² = 0, so the step polynomial reduces to two terms.
	_remaining = minf(_remaining+dt,.1)
	var steps := mini(4,int(_remaining/STEP))
	_remaining -= steps*STEP
	var partial := _remaining>0. and _remaining<STEP
	for i in steps+int(partial):
		var h := STEP if i<steps else _remaining
		var decay := 1.-h*(1.-h*(.5-h*(1./6.-h/24.)))
		var mix := h*(1.-h*(1.-h*(.5-h/6.)))
		var offset := _spring-target
		var shift := (offset+_velocity)*mix
		_spring = target+offset*decay+shift
		_velocity = _velocity*decay-shift
	if partial: _remaining = 0.
	var error := (_spring-target).abs()
	var velocity := _velocity.abs()
	if error[error.max_axis_index()]<=.00001 and velocity[velocity.max_axis_index()]<=.0001:
		_spring = target
		_velocity = Vector3.ZERO
		_remaining = 0.
	return (_spring*.5).limit_length(.1)

static func _local(sample, a: int, b: int, t: float, slot: int) -> Transform3D:
	var k := slot*Bank.CHANNELS
	var q: Quaternion = sample.rotation(a+k).slerp(sample.rotation(b+k),t)
	var p: Vector3 = sample.point(a+k).lerp(sample.point(b+k),t)
	return Transform3D(Basis(q),p)

func solve(sample, a: int, b: int, t: float, ids: PackedInt32Array, dt: float) -> void:
	pose.clear()
	if ids.is_empty(): return
	var root := _local(sample,a,b,t,ids[0])
	root.origin = Vector3.ZERO
	root.basis = Basis(Vector3.UP,-sample.yaw)*root.basis
	var pelvis := root*_local(sample,a,b,t,ids[1])
	var to_ik := (root*_local(sample,a,b,t,ids[2])).inverse()
	var thighs: Array[Transform3D] = []
	var feet: Array[Transform3D] = []
	var goals := PackedVector3Array()
	for i in 2:
		var base := 3+4*i
		var thigh := pelvis*_local(sample,a,b,t,ids[base])
		var calf := thigh*_local(sample,a,b,t,ids[base+1])
		var foot := calf*_local(sample,a,b,t,ids[base+2])
		pose[ids[base+3]] = to_ik*foot
		if _alpha<=0.: continue
		# Projection onto the stride axis through each thigh. Negating the
		# axis for the model's 180 degree facing offset leaves it unchanged.
		var projection := _direction.dot(foot.origin-thigh.origin)
		goals.append(foot.origin+_direction*projection*(scale-1.))
		thighs.append(thigh)
		feet.append(foot)
	if _alpha<=0.: return

	var offset := _pelvis_offset(pelvis.origin,feet,goals,dt)
	var adjusted := pelvis
	adjusted.origin += offset*_alpha
	pose[ids[1]] = root.inverse()*adjusted
	for i in 2:
		var base := 3+4*i
		var thigh := thighs[i]
		var foot := feet[i]
		var source := foot.origin-thigh.origin
		var target := goals[i]-thigh.origin-offset
		var turn := Quaternion(source.normalized(),target.normalized())
		thigh.basis = Basis(Quaternion.IDENTITY.slerp(turn,_alpha))*thigh.basis
		pose[ids[base]] = pelvis.inverse()*thigh
		var limited := thigh.origin+offset+target.limit_length(source.length())
		foot.origin = foot.origin.lerp(limited,_alpha)
		pose[ids[base+3]] = to_ik*foot
