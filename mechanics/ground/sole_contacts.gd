extends RefCounted
signal boot(point: Vector2, axis: Vector2, left: bool, load: float)
signal sweep(a: Vector2, b: Vector2, radius: float, load: float)
const BONES := ["foot_l","foot_r","ball_l","ball_r","pelvis","spine_05",
		"calf_l","calf_r","lowerarm_l","lowerarm_r","hand_l","hand_r","head"]
const RADII := [.08,.08,.07,.07,.175,.20,.10,.10,.075,.075,.065,.065,.115]
var rig: Skeleton3D
var _ids := PackedInt32Array()
var _planted := [false,false]
var _previous := {}
var _last := Vector3.INF

func _init(skeleton: Skeleton3D) -> void:
	rig = skeleton
	for bone in BONES: _ids.append(rig.find_bone(bone))

func _point(id: int) -> Vector3:
	return rig.global_transform*rig.get_bone_global_pose(_ids[id]).origin

func sample(grounded: bool, sliding: bool, support: Vector3) -> void:
	var pelvis := _point(4)
	var prone := pelvis.y<.34 and _point(5).y<.38
	if _last.distance_squared_to(pelvis)>1. or (not grounded and not prone):
		_planted.fill(false)
		_previous.clear()
	_last = pelvis
	if prone or (grounded and sliding):
		_planted.fill(false)
		for i in BONES.size():
			var p := _point(i)
			var radius: float = RADII[i]
			if p.y>radius+.08:
				_previous.erase(i)
				continue
			var xz := Vector2(p.x,p.z)
			if not _previous.has(i):
				sweep.emit(xz,xz,radius,.82)
			elif _previous[i].distance_to(xz)<.035:
				continue
			else:
				sweep.emit(_previous[i],xz,radius,.82)
			_previous[i] = xz
		return
	_previous.clear()
	if not grounded: return
	for i in 2:
		var ankle := _point(i)
		var ball := _point(i+2)
		var height := minf(ankle.y-.10,ball.y-.04)
		if _planted[i]:
			if height>.055 or support[i]<.22: _planted[i] = false
		elif height<.028 and support[i]>.60:
			var direction := Vector2(ball.x-ankle.x,ball.z-ankle.z).normalized()
			if direction == Vector2.ZERO: continue
			var center := Vector2(ankle.x,ankle.z)+direction*.065
			boot.emit(center,direction,i==0,clampf(.78-height*4.,.70,1.))
			_planted[i] = true
