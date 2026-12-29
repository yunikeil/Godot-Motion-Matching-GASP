extends RefCounted

const Settings = preload("motion_settings.gd")
const Bank = preload("bank.gd")
const StrideWarping = preload("stride_warping.gd")
const OrientationWarping = preload("orientation_warping.gd")
# FastFeet+Root_Weight from the UE 5.9 UEFN skeleton. Weight factors
# divide the nominal duration, and only the explicitly listed bones use them.
const ROOT_BLEND_SCALE := 10.
const LEG_BLEND_SCALE := 1.5
const PROFILE_LEGS := [
	&"ik_foot_root",&"ik_foot_l",&"ik_foot_r",
	&"thigh_l",&"calf_l",&"calf_twist_01_l",&"calf_twist_02_l",&"foot_l",&"ball_l",&"thigh_twist_01_l",
	&"thigh_r",&"calf_r",&"calf_twist_01_r",&"calf_twist_02_r",&"foot_r",&"ball_r",&"thigh_twist_01_r",
]

class Sample:
	var key: String
	var source_key: String
	var quadratic := false
	var transforms: PackedFloat32Array
	var rows: PackedVector3Array
	var end: int
	var frame := 0.
	var cyclic := false
	var rate := 1.
	var age := 0.
	var fade := .15
	var profiled := false
	var settings: Settings
	var longest := 1.
	var durations := {}
	var blend_age := 0.
	var blend_rate := 1.
	var contribution := 1.
	var before := 0.
	var wrapped := false
	var profile := {}
	var stored: Array[Transform3D] = []
	var stored_pose := PackedVector3Array()
	var stored_delta := Vector3.ZERO
	var stored_turn := 0.
	var frozen := false
	var overrides: Dictionary[StringName,float] = {}
	var advance_on_entry := false
	var yaw := 0.
	var delta := Vector3.ZERO
	var turn := 0.
	var stride: int
	var warp := 0.
	var stride_node: StrideWarping
	var orientation := OrientationWarping.new()

	func _init(bank: Bank, name: String, start: float, blend: float, loop: bool, use_profile := false):
		key = name
		source_key = name
		rows = bank.features[name]
		transforms = bank.unpack(name)
		end = bank.count(name)-1
		stride = bank.bones.size()*Bank.CHANNELS
		cyclic = loop
		frame = start
		fade = blend
		profiled = use_profile
		yaw = feature(0).x

	static func blend_scale(bone: StringName) -> float:
		if bone == &"root":
			return ROOT_BLEND_SCALE
		return LEG_BLEND_SCALE if bone in PROFILE_LEGS else 1.

	static func bone_duration(duration: float, bone: StringName) -> float:
		return duration/blend_scale(bone)

	static func bone_weight(elapsed: float, duration: float, bone: StringName) -> float:
		return 1. if duration <= 0. else smoothstep(0.,bone_duration(duration,bone),elapsed)

	func _curve(elapsed: float, duration: float) -> float:
		if duration <= 0.: return 1.
		if not quadratic: return smoothstep(0.,duration,elapsed)
		var t := clampf(elapsed/duration,0.,1.)
		return 2.*t*t if t<.5 else 1.-2.*(1.-t)*(1.-t)

	func weight_at(elapsed: float, bone: StringName = &"") -> float:
		# Playback and transition clocks diverge as a layer moves down the stack.
		elapsed = blend_age + (elapsed-age)*blend_rate
		if fade <= 0.:
			return 1.
		if not profiled or bone == &"": return _curve(elapsed,fade)
		if overrides.has(bone):
			return _curve(elapsed,fade / overrides[bone])
		if not profile.is_empty():
			var duration: float = fade*durations.get(bone,1.)
			return _curve(elapsed,duration)
		return _curve(elapsed,bone_duration(fade,bone))

	func configure(options: Settings, params := {}, factors := {}) -> void:
		settings = options
		profile = params
		durations = factors
		if not profiled: return
		for factor in durations.values():
			longest = maxf(longest,factor)
		for bone in settings.bone_speeds:
			var speed := clampf(settings.bone_speeds[bone],.25,12.)
			overrides[bone] = speed
			longest = maxf(longest, 1./speed)

	func feature(index: int) -> Vector3:
		var j := int(frame)*Bank.WIDTH+index
		return rows[j].lerp(rows[mini(j+Bank.WIDTH,end*Bank.WIDTH+index)],frame-int(frame))

	func point(offset: int) -> Vector3:
		return Vector3(transforms[offset],transforms[offset+1],transforms[offset+2])

	func rotation(offset: int) -> Quaternion:
		return Quaternion(transforms[offset+3],transforms[offset+4],transforms[offset+5],transforms[offset+6]).normalized()

	func origin() -> Vector3:
		return point(stride*int(frame)).lerp(point(stride*mini(end,int(frame)+1)),frame-int(frame))

	func advance(dt: float, position: float) -> void:
		before = frame
		var previous := origin()
		var next := frame+dt*rate*Bank.FPS if position < 0. else position
		if age == 0. and position < 0. and not advance_on_entry:
			next = frame
		var cycles := floori(next/end) if cyclic else 0
		wrapped = cycles > 0
		frame = clampf(next-cycles*end,0.,end)
		var offset := origin()-previous+(point(end*stride)-point(0))*cycles
		delta = offset.rotated(Vector3.UP,PI-yaw).slide(Vector3.UP)
		var angle := feature(0).x
		turn = angle-yaw+(rows[end*Bank.WIDTH].x-rows[0].x)*cycles
		yaw = angle
		age += dt
		blend_age += dt*blend_rate

	static func motion_angle(root_velocity: Vector3, locomotion: Vector3) -> float:
		root_velocity = root_velocity.slide(Vector3.UP)
		locomotion = locomotion.slide(Vector3.UP)
		if root_velocity.length_squared() < .01 or locomotion.length_squared() < .01:
			return 0.
		var angle := root_velocity.signed_angle_to(locomotion,Vector3.UP)
		return wrapf(angle+PI,-PI,PI) if absf(angle)>deg_to_rad(135.) else angle

	func orient(dt: float, locomotion: Vector3, weight: float) -> void:
		# The viewer, paired actions and traversal evaluate a raw clip outside
		# the motion matching graph. A stationary pawn still supplies a vector.
		if not locomotion.is_finite():
			orientation.reset()
			warp = 0.
			return
		var response := settings.warp_response if settings else 8.
		if response == 8.: response = profile.get("interp",8.)
		delta = orientation.evaluate(delta,turn,locomotion,weight,dt,profile,response)
		warp = orientation.angle

var settings: Settings
var bank: Bank
var rig: Skeleton3D
var slots := PackedInt32Array()
var layers: Array[Sample] = []
var graph := {}
var factors := {}
var notify_tracks := {}
var notifications: Array[Dictionary] = []
var _recent_events := {}
var _clock := 0.
var _mover := false
var steer_sample := Callable()

func reset_events() -> void:
	_recent_events.clear()
	notifications.clear()

func select_graph(mover: bool) -> void:
	_mover = mover
	graph = settings.graph.parameters(mover)
	factors = settings.graph.durations(graph)

func _advance_layers(dt: float, position: float, locomotion: Vector3, speed: float) -> void:
	_clock += dt
	notifications.clear()
	var remaining := 1.
	var winners := {}
	for i in range(layers.size()-1,-1,-1):
		var sample := layers[i]
		var depth := layers.size()-1-i
		sample.blend_rate = pow(graph.get("depth",1.),depth+1) if depth>0 and sample.profiled else 1.
		if not sample.frozen:
			# GetCurrentBlendStackAnimAssetTime reads the clip clock during
			# graph Update, before the asset player ticks and supplies root motion.
			var warp_alpha := sample.feature(12).y if locomotion.is_finite() else 0.
			sample.advance(dt,position if sample==current else -1.)
			# The compiled CMC graph steers after OrientationWarping. Mover
			# passes its steered rotation into OrientationWarping instead.
			if _mover and steer_sample.is_valid():
				sample.turn = steer_sample.call(sample,dt)
			if _mover and locomotion.is_finite() and not _stride_bones.is_empty():
				if not sample.stride_node: sample.stride_node = StrideWarping.new()
				sample.delta = sample.stride_node.update(dt,speed,sample.delta,warp_alpha)
			else:
				sample.stride_node = null
			sample.orient(dt,locomotion,warp_alpha)
			if not _mover and steer_sample.is_valid():
				sample.turn = steer_sample.call(sample,dt)
		var weight := sample.weight_at(sample.age) if i else 1.
		sample.contribution = remaining*weight
		remaining *= 1.-weight
		if not sample.frozen and sample.contribution >= settings.graph.minimum_notify_weight and notify_tracks.has(sample.key):
			for event in notify_tracks[sample.key]:
				var at: float = event[0]*Bank.FPS
				var crossed := at>sample.before and at<=sample.frame
				if sample.wrapped: crossed = at>sample.before or at<=sample.frame
				if not crossed: continue
				var tag := str(event[1])
				var filtered := settings.graph.filter_repeats and bool(graph.get("filter",true))
				if filtered and _clock-float(_recent_events.get(tag,-INF)) < float(graph.get("recency",.20)): continue
				var cue := {"key":sample.key,"tag":tag,"frame":at,"weight":sample.contribution,"payload":event}
				if not filtered: notifications.append(cue)
				elif not winners.has(tag) or winners[tag].weight < sample.contribution: winners[tag] = cue
		if i>0 and sample.blend_age >= sample.fade*sample.longest:
			layers = layers.slice(i)
			break
	for tag in winners:
		_recent_events[tag] = _clock
		notifications.append(winners[tag])

var current: Sample
var displacement := Vector3.ZERO
var rotation_delta := 0.
var pose := PackedVector3Array()
var _pelvis: int
var _spines := PackedInt32Array()
var _mover_spines := PackedInt32Array()
var _stride_bones := PackedInt32Array()
var _ik_root: int
var _ik_feet := PackedInt32Array()
var _feet := PackedInt32Array()
var _root_children := PackedByteArray()
var _root_reference: Transform3D
var _root_reference_rotation: Quaternion
var _profile_scales := PackedFloat32Array()

func _init(data: Bank, skeleton: Skeleton3D, options: Settings = null):
	settings = options if options else Settings.new()
	bank = data
	select_graph(false)
	rig = skeleton
	for bone in bank.bones:
		var slot := rig.find_bone(bone)
		assert(slot >= 0)
		slots.append(slot)
		_profile_scales.append(Sample.blend_scale(bone))
	_root_reference = rig.get_bone_rest(slots[0])
	_root_reference_rotation = _root_reference.basis.get_rotation_quaternion()
	for slot in slots:
		_root_children.append(int(rig.get_bone_parent(slot)==slots[0]))
	_pelvis = bank.bones.find("pelvis")
	_ik_root = bank.bones.find("ik_foot_root")
	for name in ["spine_01","spine_02","spine_03","spine_04","spine_05"]:
		var index := bank.bones.find(name)
		if index >= 0: _spines.append(index)
	_stride_bones = StrideWarping.indices(bank.bones)
	_mover_spines = _spines.duplicate()
	for name in ["neck_01","neck_02","head"]:
		var index := bank.bones.find(name)
		if index >= 0: _mover_spines.append(index)
	for name in ["ik_foot_l","ik_foot_r"]:
		var index := bank.bones.find(name)
		if index >= 0: _ik_feet.append(index)
	for name in ["foot_l","foot_r"]:
		var index := bank.bones.find(name)
		if index >= 0: _feet.append(index)
	pose.resize(Bank.WIDTH)

func play(key: String, frame: float, fade: float, cyclic := false, profiled := false, source: Bank = null) -> void:
	current = Sample.new(source if source else bank,key,frame,fade,cyclic,profiled)
	current.configure(settings,graph,factors)
	# Replace an uncommitted entry only if an outgoing pose still exists.
	if layers.size()>1 and profiled and layers.back().profiled and layers.back().blend_age < minf(layers.back().fade,float(graph.get("override",.03))):
		layers.pop_back()
	layers.append(current)
	if layers.size()>int(graph.get("maximum",4))+1:
		layers.pop_front()
		layers[0].frozen = settings.graph.retain_blended_tail and not layers[0].stored.is_empty()

static func strafe_warp_direction(last: Vector3, future: Vector3, yaw_rate: float) -> Vector3:
	# SandboxCharacter_Mover_ABP.Get_StrafeWarpDirection uses degrees/second.
	return last.lerp(future,clampf(inverse_lerp(20.,100.,absf(yaw_rate)),0.,1.))

# Continue outgoing clips during a blend. Never read a render-interpolated
# transform as simulation input. Only the root is split from the recorded pose.
func evaluate(dt: float, position := -1., locomotion := Vector3.INF, speed := -1.) -> void:
	_advance_layers(dt,position,locomotion,speed)
	for sample in layers:
		if sample.frozen:
			for j in slots.size(): rig.set_bone_pose(slots[j],sample.stored[j])
			pose = sample.stored_pose.duplicate()
			displacement = sample.stored_delta
			rotation_delta = sample.stored_turn
			continue
		var first := sample == layers[0]
		var weight := 1. if first else sample.weight_at(sample.age)
		var root_weight := 1. if first else sample.weight_at(sample.age,&"root")
		var feet_weight := 1. if first else sample.weight_at(sample.age,&"foot_l")
		var right_weight := 1. if first else sample.weight_at(sample.age,&"foot_r")
		var pelvis_weight := 1. if first else sample.weight_at(sample.age,&"pelvis")
		displacement = displacement.lerp(sample.delta,root_weight)
		rotation_delta = lerpf(rotation_delta,sample.turn,root_weight)
		for j in Bank.WIDTH:
			var features := sample.feature(j)
			if j == 11:
				# Skeleton curve metadata links contact_l/r to foot_l/r.
				pose[j] = Vector3(lerpf(pose[j].x,features.x,feet_weight),
						lerpf(pose[j].y,features.y,right_weight),lerpf(pose[j].z,features.z,weight))
			else:
				var feature_weight := root_weight if j >= 12 and j <= 14 else weight
				if j == 6: feature_weight = feet_weight
				if j == 8: feature_weight = right_weight
				if j == 10: feature_weight = pelvis_weight
				pose[j] = pose[j].lerp(features,feature_weight)
		var a := int(sample.frame)*sample.stride
		var b := mini(int(sample.frame)+1,sample.end)*sample.stride
		var t := sample.frame-int(sample.frame)
		var root := Quaternion.IDENTITY
		var child_to_rest := Quaternion.IDENTITY
		var child_shift := _root_reference_rotation.inverse()*(-_root_reference.origin)
		var spine_parent := Quaternion.IDENTITY
		var ik_parent := Quaternion.IDENTITY
		var share := settings.spine_share
		if share == .5: share = graph.get("spine",.5)
		var warp_torso := sample.warp*share
		var warp_feet := sample.warp*(1.-share)
		var spines := _mover_spines if _mover else _spines
		var warp_spine := -warp_torso/maxi(spines.size(),1)
		if sample.stride_node:
			sample.stride_node.solve(sample,a,b,t,_stride_bones,dt)
		for j in slots.size():
			var index := slots[j]
			var p := sample.point(a).lerp(sample.point(b),t)
			var q := sample.rotation(a).slerp(sample.rotation(b),t)
			if sample.stride_node and sample.stride_node.pose.has(j):
				var adjusted := sample.stride_node.pose[j]
				p = adjusted.origin
				q = adjusted.basis.get_rotation_quaternion()
			if j == 0:
				root = Quaternion(Vector3.UP,warp_torso-sample.yaw)*q
				child_to_rest = _root_reference_rotation.inverse()*root
				p = _root_reference.origin
				q = _root_reference_rotation
			elif absf(sample.warp) > .0001:
				# Component-space yaw converted to the sample's local bone axes.
				# Accumulate the unblended chain so every layer gets its own warp.
				if j == _pelvis:
					spine_parent = root*q
				elif j in spines:
					q = Quaternion(spine_parent.inverse()*Vector3.UP,warp_spine)*q
					spine_parent *= q
				elif j == _ik_root:
					q = Quaternion(root.inverse()*Vector3.UP,warp_feet)*q
					ik_parent = root*q
				elif j in _ik_feet:
					# Keep the sole orientation after its parent turns the target.
					q = Quaternion(ik_parent.inverse()*Vector3.UP,-warp_feet)*q
			if _root_children[j]:
				# ResetRoot preserves direct children in component space. Bake
				# the change into each local child before mixing the samples.
				p = child_to_rest*p+child_shift
				q = child_to_rest*q
			var bone_weight := weight
			if sample.profiled and not first:
				if not sample.overrides.is_empty() or not sample.durations.is_empty():
					bone_weight = sample.weight_at(sample.age,bank.bones[j])
				elif _profile_scales[j] == ROOT_BLEND_SCALE:
					bone_weight = root_weight
				elif _profile_scales[j] == LEG_BLEND_SCALE:
					bone_weight = feet_weight
			if bone_weight < 1.:
				p = rig.get_bone_pose_position(index).lerp(p,bone_weight)
				var previous := rig.get_bone_pose_rotation(index)
				if sample.profiled:
					if previous.dot(q) < 0.: q = -q
					q = (previous*(1.-bone_weight)+q*bone_weight).normalized()
				else:
					q = previous.slerp(q,bone_weight)
			rig.set_bone_pose_position(index,p)
			rig.set_bone_pose_rotation(index,q)
			a += Bank.CHANNELS
			b += Bank.CHANNELS
		if settings.graph.retain_blended_tail and layers.size()==int(graph.get("maximum",4))+1 and sample==layers[1]:
			sample.stored.resize(slots.size())
			for j in slots.size(): sample.stored[j] = rig.get_bone_pose(slots[j])
			sample.stored_pose = pose.duplicate()
			sample.stored_delta = displacement
			sample.stored_turn = rotation_delta
	# Match the same FK bones as native_features.py before ground IK.
	# IK targets are deliberately offset by orientation warping.
	if _feet.size() == 2:
		pose[5] = _game_point(_feet[0])
		pose[7] = _game_point(_feet[1])
	if _pelvis >= 0:
		pose[9] = _game_point(_pelvis)

func _game_point(bone: int) -> Vector3:
	var point := rig.get_bone_global_pose(slots[bone]).origin
	return Vector3(-point.x,point.y,-point.z)
