extends RefCounted

## Trace the visible pose instead of treating the locomotion capsule as
## the silhouette. This reads the skeleton and never writes an animation.
const SEGMENTS := [
	["head","neck_02","head",.115,.115],
	["chest","spine_03","spine_05",.17,0.],
	["pelvis","pelvis","spine_02",.145,0.],
	["arm_l","upperarm_l","lowerarm_l",.073,0.],
	["arm_l","lowerarm_l","hand_l",.06,.105],
	["arm_r","upperarm_r","lowerarm_r",.073,0.],
	["arm_r","lowerarm_r","hand_r",.06,.105],
	["leg_l","thigh_l","calf_l",.093,0.],
	["leg_l","calf_l","foot_l",.068,0.],
	["leg_l","foot_l","ball_l",.055,.035],
	["leg_r","thigh_r","calf_r",.093,0.],
	["leg_r","calf_r","foot_r",.068,0.],
	["leg_r","foot_r","ball_r",.055,.035]
]

var _rig: Skeleton3D
var _bones := PackedInt32Array()
var _points := PackedVector3Array()
var _sample := -1

func _init(rig: Skeleton3D):
	_rig = rig
	for row in SEGMENTS:
		_bones.append(rig.find_bone(row[1]))
		_bones.append(rig.find_bone(row[2]))
	_points.resize(_bones.size())

func _sample_pose():
	var frame := Engine.get_physics_frames()
	if _sample == frame: return
	_sample = frame
	var space := _rig.global_transform
	for i in _bones.size():
		_points[i] = space * _rig.get_bone_global_pose(_bones[i]).origin

static func _sphere(offset: Vector3, direction: Vector3, radius: float) -> float:
	var along := -offset.dot(direction)
	var c := offset.length_squared()-radius*radius
	if c <= 0.: return 0.
	var discriminant := along*along-c
	if along <= 0. or discriminant < 0.: return INF
	return along-sqrt(discriminant)

static func capsule(origin: Vector3, direction: Vector3, a: Vector3, b: Vector3, radius: float) -> float:
	# Solve the ray against the finite cylindrical section and both caps.
	var segment := b-a
	var length := segment.length()
	var offset := origin-a
	if length < .0001: return _sphere(offset,direction,radius)
	var axis := segment/length
	var along := offset.dot(axis)
	var slope := direction.dot(axis)
	var normal := offset-axis*along
	var projected := direction-axis*slope
	var speed := projected.length_squared()
	var c := normal.length_squared()-radius*radius
	if c <= 0. and along >= 0. and along <= length: return 0.
	if speed > .000001:
		var dot := normal.dot(projected)
		var discriminant := dot*dot-speed*c
		if discriminant >= 0.:
			var distance := (-dot-sqrt(discriminant))/speed
			var height := along+distance*slope
			if distance >= 0. and height >= 0. and height <= length: return distance
	return minf(_sphere(offset,direction,radius),_sphere(origin-b,direction,radius))

func trace(origin: Vector3, direction: Vector3, limit: float) -> Dictionary:
	var center := _rig.global_position + Vector3.UP*.85
	var closest := origin + direction*clampf((center-origin).dot(direction),0.,limit)
	if closest.distance_squared_to(center) > 2.25: return {}
	_sample_pose()
	var zone := ""
	for i in SEGMENTS.size():
		var a := _points[2*i]
		var b := _points[2*i+1]
		b += (b-a).normalized()*float(SEGMENTS[i][4])
		var distance := capsule(origin,direction,a,b,SEGMENTS[i][3])
		if distance < limit:
			zone = SEGMENTS[i][0]
			limit = distance
	if zone.is_empty(): return {}
	return {"zone":zone,"position":origin+direction*limit}
