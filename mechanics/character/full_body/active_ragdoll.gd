extends RefCounted

## Physics owns the body during a fall. The gameplay capsule follows the
## pelvis with collision disabled until there is room to stand again.
enum Phase { FREE, FALL, BRACE, DOWN, RISE }
var phase := Phase.FREE
var active: bool:
	get: return phase != Phase.FREE
var prone := false
var braced := false
var parts: Array[RigidBody3D] = []
var _actor: CharacterBody3D
var _model: Node3D
var _controller
var _rig: Skeleton3D
var _root: Node3D
var _constraints: Array[RID] = []
var _layer: int
var _mask: int
var _bones: Array[int] = []
var _parents: Array[int] = []
var _bind: Array[Transform3D] = []
var _exclude: Array[RID] = []
var _snapshot: Array[Transform3D] = []
var _elapsed := 0.
var _still := 0.
var _rise_time := 0.
var _brace := 0.
var _weak := ""
var _pelvis: int
const Action = preload("shove.gd")
const Bank = preload("bank.gd")
const LINKS := ["pelvis","spine_03","neck_01","thigh_l","calf_l","foot_l","upperarm_l","lowerarm_l",
		"thigh_r","calf_r","foot_r","upperarm_r","lowerarm_r"]
const PARENTS := [-1,0,1,0,3,4,1,6,0,8,9,1,11]
var _intent := ""
var _roll := false
var _drives := {}
const LANDMARKS := ["pelvis","head","foot_l","foot_r","hand_l","hand_r","thigh_l","thigh_r"]
var _bank: Bank
var _rise: Dictionary
var _stage: Transform3D
var _motion := {}
var _drop_frame := -1

func _init(actor: CharacterBody3D, model: Node3D, controller):
	_actor = actor
	_model = model
	_controller = controller
	_rig = controller.player.rig
	_pelvis = _rig.find_bone("pelvis")
	_bank = Action.load_bank(controller.bank)
	if _bank: _drives = _bank.groups.get("drives",{})

func can_recover() -> bool:
	return _bank != null and _bank.groups.has("getup")

func record_motion() -> void:
	_model.global_transform = Transform3D(Basis(Vector3.UP,_controller.yaw),_controller.origin)
	for bone in LINKS:
		_motion[bone] = _world(bone)
	_drop_frame = Engine.get_physics_frames()

func from_clip(dt: float):
	_model.global_transform = Transform3D(Basis(Vector3.UP,_controller.yaw),_controller.origin)
	fall(_actor.velocity.limit_length(7.))
	if Engine.get_physics_frames() == _drop_frame+1:
		for part in parts:
			var key := String(part.name)
			var travel: Vector3 = (_world(key)-_motion[key])/dt
			part.linear_velocity = travel.limit_length(10.)
			part.angular_velocity = Vector3.ZERO
	_motion.clear()

func _world(bone: String) -> Vector3:
	return (_rig.global_transform * _rig.get_bone_global_pose(_rig.find_bone(bone))).origin

func _part(bone: String, end: Vector3, radius: float, mass: float, parent: int, extension := .0):
	var slot := _rig.find_bone(bone)
	var start := _rig.global_transform * _rig.get_bone_global_pose(slot)
	var segment := end - start.origin
	segment += segment.normalized()*extension
	var rigid := RigidBody3D.new()
	rigid.name = bone
	rigid.mass = mass
	rigid.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	rigid.angular_damp = 5.
	rigid.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	rigid.linear_damp = 0.
	rigid.continuous_cd = true
	# The orbit camera sweeps world geometry on layer 1.
	rigid.collision_layer = 2
	rigid.collision_mask = _mask | 2
	rigid.transform = Transform3D(_model.global_basis.orthonormalized(),start.origin + segment*.5)
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = radius
	capsule.height = maxf(radius*2.,segment.length()+radius*.58)
	shape.shape = capsule
	shape.basis = Basis(Quaternion(Vector3.UP,rigid.basis.transposed()*segment.normalized()))
	rigid.add_child(shape)
	_root.add_child(rigid)
	if parent >= 0:
		_connect_joint(rigid,parts[parent],start,slot)
	# Suppress contact between adjacent chains sharing the same shoulder or
	# hip. Distal limbs still collide with each other, props and the ground.
	for i in parts.size():
		if parent == i or (parent >= 0 and _parents[parent] == i) or _parents[i] == parent:
			rigid.add_collision_exception_with(parts[i])
	parts.append(rigid)
	_bones.append(slot)
	_parents.append(parent)
	_bind.append(rigid.global_transform.affine_inverse()*start)
	_exclude.append(rigid.get_rid())

# UE 5.9 PA_UEFN_Mannequin, rounded neutral joint angles in this rig's
# local FBX axes. A knee's primary DOF is flexion about local Z. The rig
# mirrors the right thigh, while both knees and elbows bend the same way.
# Values are [centre XYZ in degrees, half ranges in degrees].
const LIMITS := {
	"thigh": [Vector3(-4.,-5.,42.),Vector3(20.,30.,60.)],
	"upperarm": [Vector3(-19.,33.,-37.),Vector3(40.,50.,60.)],
	"calf": [Vector3(-1.6,.9,-64.5),Vector3(5.,5.,60.)],
	"lowerarm": [Vector3(2.4,3.9,-58.3),Vector3(5.,5.,60.)],
	"foot": [Vector3(4.,5.8,-5.9),Vector3(10.,10.,20.)],
}

static func _release_constraints(constraints: Array[RID]):
	for joint in constraints: PhysicsServer3D.free_rid(joint)
	constraints.clear()

func _connect_joint(child: RigidBody3D, parent: RigidBody3D, start: Transform3D, slot: int):
	# A joint created in one shared world frame would make the impact pose
	# its zero. Supply both local frames so the limits stay anatomical.
	var joint := PhysicsServer3D.joint_create()
	_constraints.append(joint)
	var name := String(_rig.get_bone_name(slot))
	var key := name.get_slice("_",0)
	var limit := Vector3.ONE*30.
	var reference := start
	if LIMITS.has(key):
		var degrees: Vector3 = LIMITS[key][0]
		if name == "thigh_r": degrees.z -= 180.
		var attached := _rig.global_transform*_rig.get_bone_global_pose(_rig.get_bone_parent(slot))
		reference.basis = attached.basis*Basis.from_euler(degrees*(PI/180.),EULER_ORDER_ZYX)
		limit = LIMITS[key][1]
	var a := parent.global_transform.affine_inverse()*reference
	var b := child.global_transform.affine_inverse()*start
	if key in ["calf","lowerarm"]:
		# The source allows five degrees of cross-axis play. In the
		# reduced chain a hinge keeps lateral error lower on impact.
		PhysicsServer3D.joint_make_hinge(joint,parent.get_rid(),a,child.get_rid(),b)
		PhysicsServer3D.hinge_joint_set_param(joint,PhysicsServer3D.HINGE_JOINT_LIMIT_LOWER,-deg_to_rad(limit.z))
		PhysicsServer3D.hinge_joint_set_param(joint,PhysicsServer3D.HINGE_JOINT_LIMIT_UPPER,deg_to_rad(limit.z))
		PhysicsServer3D.hinge_joint_set_flag(joint,PhysicsServer3D.HINGE_JOINT_FLAG_USE_LIMIT,true)
	elif limit.x == limit.y:
		# Cone twist uses X for its primary axis, the ankle uses Z.
		var map_z := Basis(Vector3.UP,-PI*.5)
		a.basis = (a.basis*map_z).orthonormalized()
		b.basis = (b.basis*map_z).orthonormalized()
		PhysicsServer3D.joint_make_cone_twist(joint,parent.get_rid(),a,child.get_rid(),b)
		PhysicsServer3D.cone_twist_joint_set_param(joint,PhysicsServer3D.CONE_TWIST_JOINT_SWING_SPAN,deg_to_rad(limit.x))
		PhysicsServer3D.cone_twist_joint_set_param(joint,PhysicsServer3D.CONE_TWIST_JOINT_TWIST_SPAN,deg_to_rad(limit.z))
	else:
		PhysicsServer3D.joint_make_generic_6dof(joint,parent.get_rid(),a,child.get_rid(),b)
		for axis in [Vector3.AXIS_X,Vector3.AXIS_Y,Vector3.AXIS_Z]:
			var span := deg_to_rad(limit[axis])
			PhysicsServer3D.generic_6dof_joint_set_flag(joint,axis,PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_LINEAR_LIMIT,true)
			PhysicsServer3D.generic_6dof_joint_set_param(joint,axis,PhysicsServer3D.G6DOF_JOINT_ANGULAR_LOWER_LIMIT,-span)
			PhysicsServer3D.generic_6dof_joint_set_param(joint,axis,PhysicsServer3D.G6DOF_JOINT_ANGULAR_UPPER_LIMIT,span)
			PhysicsServer3D.generic_6dof_joint_set_flag(joint,axis,PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_ANGULAR_LIMIT,true)

func fall(velocity: Vector3, weak_limb := "") -> void:
	if active or not can_recover(): return
	_phase_start(weak_limb)
	# Aggregate the UE body masses for our 13 links. Clavicles travel
	# with the chest and hands travel with the respective forearms.
	_part("pelvis",_world("spine_03"),.147,15.,-1)
	_part("spine_03",_world("neck_01"),.162,19.5,0)
	_part("neck_01",_world("head"),.113,5.,1,.155)
	for side in ["_l","_r"]:
		_part("thigh"+side,_world("calf"+side),.0775,6.,0)
		_part("calf"+side,_world("foot"+side),.0625,3.,parts.size()-1)
		_part("foot"+side,_world("ball"+side),.055,1.,parts.size()-1,.045)
		_part("upperarm"+side,_world("lowerarm"+side),.0575,1.8,1)
		_part("lowerarm"+side,_world("hand"+side),.0475,1.7,parts.size()-1,.135)
	# Carry linear momentum through the hips. The upper body outpaces the
	# feet, producing a fall even when both feet started flat on the floor.
	var center := parts[0].global_position
	var spin := Vector3.UP.cross(velocity).limit_length(4.)
	for part in parts:
		part.linear_velocity = velocity + spin.cross(part.global_position-center)
		part.angular_velocity = spin

func _phase_start(weak_limb: String):
	_elapsed = 0.
	_still = 0.
	_brace = 0.
	braced = false
	phase = Phase.FALL
	_weak = weak_limb
	_roll = false
	_layer = _actor.collision_layer
	_mask = _actor.collision_mask
	_actor.collision_layer = 0
	_actor.collision_mask = 0
	_actor.velocity = Vector3.ZERO
	_root = Node3D.new()
	_root.top_level = true
	_actor.add_child(_root)
	_root.global_transform = Transform3D.IDENTITY
	_constraints = []
	_root.tree_exiting.connect(_release_constraints.bind(_constraints),CONNECT_ONE_SHOT)
	_controller.state = "Fall"

const ZONES := ["pelvis","chest","head","leg_l","leg_l","leg_l","arm_l","arm_l",
		"leg_r","leg_r","leg_r","arm_r","arm_r"]

func impulse(point: Vector3, momentum: Vector3, zone := ""):
	if parts.is_empty(): return
	if zone != "": _weak = zone
	var nearest: RigidBody3D
	for i in parts.size():
		if zone != "" and ZONES[i] != zone: continue
		var part := parts[i]
		if not nearest or part.global_position.distance_squared_to(point) < nearest.global_position.distance_squared_to(point):
			nearest = part
	if nearest:
		nearest.apply_impulse(momentum, (point-nearest.global_position).limit_length(.13))
		_still = 0.

func _target(i: int, key: String, frame: int) -> Basis:
	if not _drives.has(key): return Basis.IDENTITY
	var samples: PackedVector4Array = _drives[key]
	var count := samples.size()/LINKS.size()
	var v := samples[clampi(frame,0,count-1)*LINKS.size()+i]
	var pose := Basis(Quaternion(v.x,v.y,v.z,v.w))
	return (_bind[_parents[i]].basis*pose*_bind[i].basis.transposed()).orthonormalized()

func _drive(dt: float, near_ground: bool):
	var down := parts[1].global_basis.transposed()*Vector3.DOWN
	var reach := "reach_forward" if down.z < 0. else "reach_back"
	if absf(down.x) > .67: reach = "reach_left" if down.x < 0. else "reach_right"
	elif down.y < -.76: reach = "reach_down"
	var flail := "flail_armsFirst" if down.z < 0. else "flail_armsDown"
	if down.y < -.76: flail = "flail_legsFirst"
	var protect := near_ground and _elapsed < 1. and phase != Phase.DOWN
	_brace = move_toward(_brace,1. if protect else 0.,dt*7.)
	if protect:
		phase = Phase.BRACE
		braced = true
	# Convert recorded parent-relative orientations into each body's
	# captured joint frame. Only the velocity servo affects the simulation.
	for i in range(1,parts.size()):
		var part := parts[i]
		var parent := parts[_parents[i]]
		var strength := .28 if ZONES[i] == _weak else 1.
		var airborne := _target(i,flail,int(_elapsed*Bank.FPS))
		var protection := _target(i,reach,roundi(_brace*Bank.FPS))
		var target := airborne.slerp(protection,_brace)
		if _weak != "" and phase == Phase.DOWN:
			target = _target(i,"poses_injured",maxi(0,ZONES.find(_weak)))
		if phase == Phase.DOWN:
			target = Basis.IDENTITY.slerp(target,.15)
		var error := (parent.global_basis * target * part.global_basis.transposed()).orthonormalized().get_rotation_quaternion()
		if error.w < 0.: error = -error
		var swing := Vector3(error.x,error.y,error.z)*2.
		var gain := lerpf(5.,14.,_brace)*strength + 12.*smoothstep(.65,1.15,swing.length())
		var relative := part.angular_velocity-parent.angular_velocity
		var change := (swing*gain-relative).limit_length(17.)*minf(1.,dt*23.)
		var share := .55*part.mass/(part.mass+parent.mass)
		part.angular_velocity += change*(1.-share)
		parent.angular_velocity -= change*share

func _ground(from: Vector3, depth: float) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from,from+Vector3.DOWN*depth,_mask,_exclude)
	return _actor.get_world_3d().direct_space_state.intersect_ray(query)

func move(dt: float, intent := "") -> void:
	if not active: return
	_intent = intent
	if phase == Phase.RISE:
		_rise_time += dt
		if _rise_time >= _rise.duration or (intent != "" and _rise_time >= _rise.release):
			_snapshot.clear()
			phase = Phase.FREE
			var keeping_stride: bool = intent in ["walk","run"] and ("_walk_" in _rise.clip or "_run_" in _rise.clip)
			_actor.velocity = _actor.velocity.slide(Vector3.UP).limit_length(_controller.motor.run) if keeping_stride else Vector3.ZERO
			_actor.apply_floor_snap()
			_controller.resume_motion(_actor.global_position,_actor.velocity)
			return
		var goal := _stage*Action._sample(_rise,_rise_time)
		_controller.yaw = goal.basis.get_euler().y
		_actor.global_rotation.y = _controller.yaw
		_actor.velocity = (goal.origin-_actor.global_position)/dt
		_actor.move_and_slide()
		_controller.origin = _actor.global_position
		return
	_elapsed += dt
	var hips := parts[0]
	var chest := parts[1]
	var head := parts[2]
	var drop := clampf(-head.linear_velocity.y*.17,.0,.78)
	var obstacle := _ground(head.global_position,.46+drop)
	_drive(dt,not obstacle.is_empty())
	var ground := _ground(hips.global_position,1.45)
	var anchor := hips.global_position
	if not ground.is_empty():
		anchor.y = ground.position.y
	else:
		anchor.y -= .94
	_actor.global_position = anchor
	var supported := not ground.is_empty() and hips.global_position.y-anchor.y < .56
	if supported and _elapsed > .5:
		if phase != Phase.DOWN: _roll = hips.linear_velocity.slide(Vector3.UP).length() > 1.5
		phase = Phase.DOWN
		if maxf(hips.linear_velocity.length(),chest.linear_velocity.length()) < .6 or _elapsed > 3.:
			_still += dt
		else:
			_still = 0.
	else:
		_still = 0.
	if _still > .52 and _elapsed > 1.35:
		_try_rise(anchor)

func _try_rise(anchor: Vector3):
	var shape := CapsuleShape3D.new()
	shape.height = 1.72
	shape.radius = .30
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.exclude = _exclude
	query.collision_mask = _mask
	var space := _actor.get_world_3d().direct_space_state
	var found := false
	for offset in [Vector3.ZERO,Vector3.RIGHT,Vector3.LEFT,Vector3.FORWARD,Vector3.BACK]:
		var probe := _ground(anchor+offset*.42+Vector3.UP*.35,.7)
		if probe.is_empty() or probe.normal.y < .72: continue
		query.transform.origin = probe.position+Vector3.UP*.89
		if space.intersect_shape(query,1).is_empty():
			anchor = probe.position
			found = true
			break
	if not found:
		_still = .32
		return
	prone = parts[1].global_basis.z.y > 0.
	_actor.global_position = anchor
	pose()
	var physical := _points()
	_snapshot.clear()
	for i in _rig.get_bone_count(): _snapshot.append(_rig.get_bone_pose(i))
	var angle := _choose_exit(physical)
	_actor.global_rotation.y = angle
	_controller.yaw = angle
	# Preserve the simulation's last pose in the new actor frame.
	pose()
	for i in _rig.get_bone_count(): _snapshot[i] = _rig.get_bone_pose(i)
	_stage = _actor.global_transform*Action._sample(_rise,_rise.search.x).affine_inverse()
	_release()
	phase = Phase.RISE
	_rise_time = _rise.search.x
	_controller.state = "GetUp"
	_controller.player.play(_rise.clip,_rise.offset*Bank.FPS,0.,false,false,_bank)

func _points() -> PackedVector3Array:
	var points := PackedVector3Array()
	var pelvis := _world("pelvis")
	for bone in LANDMARKS:
		points.append(_world(bone)-pelvis)
	return points

func _choose_exit(physical: PackedVector3Array) -> float:
	# Solve planar least squares for a single heading over all landmarks
	# and select the authored get-up whose first pose fits the fall best.
	var best := INF
	var angle := _actor.global_rotation.y
	_model.global_rotation.y = 0.
	var key := "getup_"+_intent if _intent != "" else ("getup_roll" if _roll else "getup")
	for record in _bank.groups.get(key,_bank.groups.getup):
		var track: Dictionary = record.roles[0]
		_controller.player.play(track.clip,track.offset*Bank.FPS,0.,false,false,_bank)
		_controller.player.evaluate(.001,(track.offset+track.search.x*track.rate)*Bank.FPS)
		var sampled := _points()
		var dot := 0.
		var cross := 0.
		for i in sampled.size():
			dot += sampled[i].slide(Vector3.UP).dot(physical[i])
			cross += sampled[i].cross(physical[i]).y
		var yaw := atan2(cross,dot)
		var cost := 0.
		for i in sampled.size():
			cost += sampled[i].rotated(Vector3.UP,yaw).distance_squared_to(physical[i])
		if cost < best:
			best = cost
			angle = yaw
			_rise = track
	for i in _snapshot.size(): _rig.set_bone_pose(i,_snapshot[i])
	return angle

func pose() -> void:
	if not active: return
	_model.global_transform = _actor.global_transform
	if phase == Phase.RISE:
		var t := smoothstep(0.,maxf(.08,_rise.blend),_rise_time-_rise.search.x)
		_controller.player.evaluate(0.,(_rise.offset+_rise_time*_rise.rate)*Bank.FPS)
		if t < 1.:
			for i in _snapshot.size():
				_rig.set_bone_pose(i,_snapshot[i].interpolate_with(_rig.get_bone_pose(i),t))
		return
	var local := _rig.global_transform.affine_inverse()
	for i in parts.size():
		var bone := _bones[i]
		var goal := local * parts[i].global_transform * _bind[i]
		var parent := _rig.get_bone_global_pose(_rig.get_bone_parent(bone))
		var desired := parent.affine_inverse()*goal
		_rig.set_bone_pose_rotation(bone,desired.basis.orthonormalized().get_rotation_quaternion())
		if bone == _pelvis: _rig.set_bone_pose_position(bone,desired.origin)

func _release():
	_actor.collision_layer = _layer
	_actor.collision_mask = _mask
	_root.queue_free()
	_root = null
	parts.clear()
	_exclude.clear()
	_bones.clear()
	_bind.clear()
	_parents.clear()
	_actor.apply_floor_snap()

func cancel() -> void:
	if not active: return
	if _root: _release()
	_snapshot.clear()
	phase = Phase.FREE
	_controller.state = ""
