extends SceneTree

## Convert a local Unreal export to the same joint layout and playback
## format as neutral.res. No editor import or source FBX in the game tree.
const OUT := "res://mechanics/character/full_body/"
const Bank = preload(OUT+"bank.gd")
const Track = preload(OUT+"sequences.gd")
const Sample = preload(OUT+"playback.gd").Sample
var source := ""
var output := OUT+"pairs.res"
var bank := Bank.new()
var montages := {}
const Doll = preload(OUT+"active_ragdoll.gd")

func _initialize():
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output="): output = arg.trim_prefix("--output=").replace("\\","/")
		if arg.begins_with("--source="): source = arg.trim_prefix("--source=").replace("\\","/")
	if source.is_empty() or not ResourceLoader.exists(OUT+"neutral.res"):
		push_error("Install the base bank and supply --source=<extracted directory>")
		quit(1)
		return
	var base := load(OUT+"neutral.res") as Bank
	bank.bones = base.bones
	bank.chunks.append(Track.new())
	var pairs := _json("interactions")
	montages = _json("montages")
	for key in pairs:
		var action := _kind(key)
		if action.is_empty(): continue
		var items := {}
		for item in pairs[key].Items: items[item.Role] = item
		if not items.has("Attacker") or not items.has("Victim"): continue
		var roles := []
		for role in ["Attacker","Victim"]:
			var track := _track(items[role])
			if track.is_empty():
				push_error("Missing or incompatible animation for "+key+" "+role)
				quit(1)
				return
			roles.append(track)
		_add(action,key,roles)
	for key in montages:
		var label: String = key.get_file().to_lower()
		if not label.begins_with("am_m_ragdoll_getup_"): continue
		var track := _track({"asset":key})
		if track.is_empty():
			push_error("Missing or incompatible get-up clip for "+key)
			quit(1)
			return
		var variant := "getup"
		if "_run_" in label: variant = "getup_run"
		elif "_roll_" in label: variant = "getup_roll"
		_add(variant,key,[track])
	# The walk and crouch exits are standalone sequences with no montage.
	for gait in ["walk","crouch"]:
		for side in ["F","B","L","R"]:
			var key: String = "M_ragdoll_getup_"+gait+"_"+side
			if not FileAccess.file_exists(source.path_join("anims/"+key+".fbx")): continue
			if not _read_fbx(key):
				push_error("Missing or incompatible recovery clip "+key)
				quit(1)
				return
			montages[key] = {"length":(bank.count(key)-1)/Bank.FPS,"slots":[{"segments":[{"asset":key}]}]}
			_add("getup_"+gait,key,[_track({"asset":key})])
	if not _pack_drives():
		push_error("Incompatible physical animation targets")
		quit(1)
		return
	# Optional single-role response montages, keyed explicitly by zone.
	var responses := _json("responses")
	for key in responses:
		if key not in ["hit_chest","hit_head","hit_pelvis","hit_arm_l","hit_arm_r","hit_leg_l","hit_leg_r"]:
			push_error("Unknown response key "+key)
			quit(1)
			return
		var track := _track({"asset":responses[key]})
		if track.is_empty():
			push_error("Invalid response montage "+key)
			quit(1)
			return
		_add(key,responses[key],[track])
	if bank.groups.is_empty():
		push_error("No supported paired interactions or responses in "+source)
		quit(1)
		return
	for key in bank.groups: print(key,"  ",bank.groups[key].size())
	quit(ResourceSaver.save(bank,output))

# Record relative rotations of the links driven by the physics solver.
# Convert the animated hierarchy only once, offline.
func _pack_drives() -> bool:
	var skin := load(OUT+"performer.scn") as PackedScene
	var actor := skin.instantiate()
	var rig := actor.find_child("Skeleton3D",true,false) as Skeleton3D
	var links := PackedInt32Array()
	for bone in Doll.LINKS: links.append(rig.find_bone(bone))
	var slots := PackedInt32Array()
	for bone in bank.bones: slots.append(rig.find_bone(bone))
	var drives := {}
	for label in ["reach_forward","reach_back","reach_left","reach_right","reach_down",
			"flail_armsFirst","flail_armsDown","flail_legsFirst","poses_injured"]:
		var key: String = "M_ragdoll_"+label
		if not FileAccess.file_exists(source.path_join("anims/"+key+".fbx")): continue
		if not _read_fbx(key):
			actor.free()
			return false
		var sample := Sample.new(bank,key,0.,0.,false)
		var frames := PackedVector4Array()
		for frame in sample.end+1:
			for i in slots.size():
				var offset := frame*sample.stride+i*Bank.CHANNELS
				rig.set_bone_pose_rotation(slots[i],sample.rotation(offset))
			for i in links.size():
				var parent: int = Doll.PARENTS[i]
				var rotation := rig.get_bone_global_pose(links[i]).basis
				if parent >= 0:
					rotation = rig.get_bone_global_pose(links[parent]).basis.inverse()*rotation
				var q := rotation.orthonormalized().get_rotation_quaternion()
				frames.append(Vector4(q.x,q.y,q.z,q.w))
		drives[label] = frames
		bank.features.erase(key)
		bank.chunks[0].data.erase(key)
	if not drives.is_empty(): bank.groups["drives"] = drives
	actor.free()
	return true

func _json(key: String) -> Dictionary:
	var file := source.path_join("data/"+key+".json")
	if not FileAccess.file_exists(file): return {}
	var data = JSON.parse_string(FileAccess.get_file_as_string(file))
	return data if data is Dictionary else {}

func _add(key: String, asset: String, roles: Array):
	if not bank.groups.has(key): bank.groups[key] = []
	bank.groups[key].append({"asset":asset,"roles":roles})

static func _kind(label: String) -> String:
	var name := label.to_lower()
	if "tackle" in name: return "tackle"
	if "shove" in name: return "shove"
	for gait in ["stand","walk","run"]:
		if "takedown_"+gait in name: return "takedown_"+gait
	return ""

static func _origin(value: Dictionary) -> Transform3D:
	if value.is_empty(): return Transform3D.IDENTITY
	var p: Array = value.translation
	var r: Array = value.rotation_xyzw
	# UE mannequin Z-up to FBX Y-up, centimetres to metres. The native
	# performer faces +Z, while our actor transforms face -Z.
	var orientation := Basis(Quaternion(-r[0],r[1],-r[2],r[3]).normalized())
	var up := Basis(Vector3.RIGHT,-PI*.5)
	var basis := up*orientation*up.transposed()*Basis(Vector3.UP,PI)
	return Transform3D(basis,Vector3(p[0],p[2],p[1])*.01)

static func _root(sample: Sample, seconds: float) -> Transform3D:
	sample.frame = clampf(seconds*Bank.FPS,0.,sample.end)
	return Transform3D(Basis(Vector3.UP,sample.feature(0).x),sample.origin().rotated(Vector3.UP,PI))

func _track(item: Dictionary) -> Dictionary:
	var montage: Dictionary = montages.get(item.asset,{})
	if montage.is_empty() or montage.slots.is_empty() or montage.slots[0].segments.size()!=1: return {}
	var segment: Dictionary = montage.slots[0].segments[0]
	var key: String = String(segment.asset).trim_suffix(".fbx")
	if not bank.features.has(key) and not _read_fbx(key): return {}
	var scale := float(montage.get("RateScale",1.))
	var speed := float(segment.get("AnimPlayRate",1.))
	if scale <= 0. or speed <= 0.: return {}
	var offset := float(segment.get("AnimStartTime",0.))-float(segment.get("StartPos",0.))*speed
	var duration := float(montage.length)/scale
	var rate := speed*scale
	if offset < -.001 or duration <= 0.: return {}
	var align := INF
	var fall := INF
	var search := Vector2.ZERO
	var release := INF
	for notify in montage.get("notifies",[]):
		if notify["class"].ends_with("PoseSearchSamplingRange"):
			search = Vector2(notify.time,notify.end_time)/scale
		if notify["class"] == "BP_NotifyState_MontageBlendOut":
			release = float(notify.time)/scale
		if notify["class"] == "BP_AnimNotify_TriggerRagdoll":
			fall = minf(fall,float(notify.time)/scale)
		if notify["class"] == "BP_NotifyState_MMI_MotionWarping":
			align = minf(align,float(notify.end_time)/scale)
	var blend := float(montage.get("BlendIn",{}).get("BlendTime",.12))
	if not is_finite(align): align = blend
	var sample := Sample.new(bank,key,0.,0.,false)
	var origin := _origin(item.get("Origin",{}))*_root(sample,offset).affine_inverse()
	var path := []
	for i in ceili(duration*Bank.FPS)+1:
		path.append(origin*_root(sample,offset+minf(i/Bank.FPS,duration)*rate))
	return {"clip":key,"fall":fall,"search":search,"release":release,
		"offset":offset,"rate":rate,"duration":duration,"align":align,"blend":blend,"path":path}

func _read_fbx(key: String) -> bool:
	if key.is_absolute_path() or ".." in key: return false
	var doc := FBXDocument.new()
	var state := FBXState.new()
	state.set_handle_binary_image(0)
	if doc.append_from_file(source.path_join("anims/"+key+".fbx"),state) != OK: return false
	var scene := doc.generate_scene(state,30,false,false)
	if not scene: return false
	var player := scene.find_child("AnimationPlayer",true,false) as AnimationPlayer
	var ok := false
	if player and not player.get_animation_list().is_empty():
		ok = pack_clip(bank,key,player.get_animation(player.get_animation_list()[0]))
	scene.free()
	return ok

static func pack_clip(data: Bank, key: String, anim: Animation) -> bool:
	var count := roundi(anim.length*Bank.FPS)+1
	if count < 2: return false
	var raw := PackedFloat32Array()
	raw.resize(count*data.bones.size()*Bank.CHANNELS)
	var rows := PackedVector3Array()
	rows.resize(count*Bank.WIDTH)
	for i in data.bones.size():
		var track := NodePath("Skeleton3D:"+data.bones[i])
		var pos := anim.find_track(track,Animation.TYPE_POSITION_3D)
		var rot := anim.find_track(track,Animation.TYPE_ROTATION_3D)
		if pos<0 or rot<0:
			push_error("Missing "+str(track)+" in "+key)
			return false
		var yaw := 0.
		for frame in count:
			var t := minf(frame/Bank.FPS,anim.length)
			var p := anim.position_track_interpolate(pos,t)
			var q := anim.rotation_track_interpolate(rot,t).normalized()
			if not p.is_finite() or not q.is_finite(): return false
			var index := (frame*data.bones.size()+i)*Bank.CHANNELS
			raw[index] = p.x
			raw[index+1] = p.y
			raw[index+2] = p.z
			raw[index+3] = q.x
			raw[index+4] = q.y
			raw[index+5] = q.z
			raw[index+6] = q.w
			if i==0:
				var front := q*Vector3.DOWN
				yaw += angle_difference(yaw,atan2(front.x,front.z))
				rows[frame*Bank.WIDTH] = Vector3(yaw,0.,p.y)
	data.features[key] = rows
	data.chunks[0].data[key] = raw.to_byte_array().compress(FileAccess.COMPRESSION_ZSTD)
	return true
