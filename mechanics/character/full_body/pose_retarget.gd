extends RefCounted
## Transfer a final UEFN pose into another humanoid's rest frames.
## Precompute rest corrections once. On different rigs only the hips translate. Intermediate
## joints without a binding preserve their own local rest transforms.
const BodyIK = preload("res://mechanics/character/full_body/body_ik.gd")
const ALIASES := {
	"pelvis":"Hips", "spine_01":"Spine", "spine_03":"Chest", "spine_05":"UpperChest",
	"neck_01":"Neck", "head":"Head", "clavicle_l":"LeftShoulder", "clavicle_r":"RightShoulder",
	"upperarm_l":"LeftUpperArm", "upperarm_r":"RightUpperArm",
	"lowerarm_l":"LeftLowerArm", "lowerarm_r":"RightLowerArm", "hand_l":"LeftHand", "hand_r":"RightHand",
	"thigh_l":"LeftUpperLeg", "thigh_r":"RightUpperLeg", "calf_l":"LeftLowerLeg", "calf_r":"RightLowerLeg",
	"foot_l":"LeftFoot", "foot_r":"RightFoot", "ball_l":"LeftToes", "ball_r":"RightToes"
}
const NEXT := {"thigh":"calf","calf":"foot","upperarm":"lowerarm","lowerarm":"hand","foot":"ball"}
const REQUIRED := ["pelvis","head","thigh_l","calf_l","foot_l","thigh_r","calf_r","foot_r",
		"upperarm_l","lowerarm_l","hand_l","upperarm_r","lowerarm_r","hand_r"]
var source: Skeleton3D
var target: Skeleton3D
var _source_ids := PackedInt32Array()
var _targets := PackedInt32Array()
var _parents := PackedInt32Array()
var _adjustments: Array[Basis] = []
var _align := Basis.IDENTITY
var _same_bind := false
var _scale := 1.
var _hips := -1
var _source_origin := Vector3.ZERO
var _destination_origin := Vector3.ZERO

var solver: BodyIK
var _settings: BodyIK.Settings
var _ends := {}
var _goals := {}

func bind(driver: Skeleton3D, visual: Skeleton3D, names: Dictionary, settings: BodyIK.Settings = null) -> bool:
	if not driver or not visual or driver == visual or source: return false
	var mapping := {}
	var used := {}
	for i in driver.get_bone_count():
		var bone := driver.get_bone_name(i)
		var dest := visual.find_bone(names.get(bone,bone))
		if dest < 0 and not names.has(bone) and ALIASES.has(bone):
			dest = visual.find_bone(ALIASES[bone])
		if dest < 0: continue
		if used.has(dest): return false
		mapping[bone] = dest
		used[dest] = i
	for bone in REQUIRED:
		if not mapping.has(bone): return false
	source = driver
	target = visual
	target.reset_bone_poses()
	_hips = mapping["pelvis"]
	_align = (target.global_basis.inverse()*source.global_basis).orthonormalized()
	# The native archive removes a Z-up root conversion at playback.
	var upright := Basis(Vector3.RIGHT,-PI*.5)
	var rest_frame := _align*upright
	var vertical := target.get_bone_global_rest(mapping["head"]).origin-target.get_bone_global_rest(_hips).origin
	var dest_up := upright if vertical.z > absf(vertical.y) else Basis.IDENTITY
	_source_origin = upright*source.get_bone_global_rest(source.find_bone("pelvis")).origin
	_destination_origin = dest_up*target.get_bone_global_rest(_hips).origin
	var reach := 0.
	for side in ["_l","_r"]:
		var foot: String = "foot"+side
		var src := upright*source.get_bone_global_rest(source.find_bone(foot)).origin
		var dst := dest_up*target.get_bone_global_rest(mapping[foot]).origin
		reach += .5*(_destination_origin-dst).length()/maxf(.001,(_source_origin-src).length())
	_scale = reach
	# Identical rigs carry animated translations on the spine and helper
	# bones. Preserve those tracks as well as rotation on the direct path.
	_same_bind = _align.is_equal_approx(Basis.IDENTITY) and used.size()==target.get_bone_count()
	var pending := Array(target.get_parentless_bones())
	while not pending.is_empty():
		var j: int = pending.pop_back()
		pending.append_array(target.get_bone_children(j))
		if not used.has(j): continue
		var i: int = used[j]
		var name := source.get_bone_name(i)
		var src := source.get_bone_global_rest(i)
		var dst := target.get_bone_global_rest(j)
		if _same_bind:
			var parent := target.get_bone_parent(j)
			_same_bind = src.is_equal_approx(dst) and source.get_bone_parent(i)==used.get(parent,-1)
		var correction := Basis.IDENTITY
		var stem := name.trim_suffix("_l").trim_suffix("_r")
		if NEXT.has(stem):
			var child: String = NEXT[stem]+name.right(2)
			if mapping.has(child):
				var a := rest_frame*(source.get_bone_global_rest(source.find_bone(child)).origin-src.origin)
				var b := dest_up*(target.get_bone_global_rest(mapping[child]).origin-dst.origin)
				if a.length_squared()>.000001 and b.length_squared()>.000001:
					correction = Basis(Quaternion(b.normalized(),a.normalized()))
		_source_ids.append(i)
		_targets.append(j)
		_parents.append(target.get_bone_parent(j))
		_adjustments.append((rest_frame*src.basis).orthonormalized().transposed()*correction*dest_up*dst.basis.orthonormalized())
	if settings and not _same_bind:
		solver = BodyIK.new()
		if not solver.bind(target,mapping,settings): return false
		_settings = settings
		for chain in settings.chains:
			_ends[chain.end] = Vector2i(source.find_bone(chain.end),mapping[chain.end])
	return true

func apply() -> void:
	for slot in _targets.size():
		var i := _targets[slot]
		if _same_bind:
			target.set_bone_pose(i,source.get_bone_pose(_source_ids[slot]))
			continue
		var up := _parents[slot]
		var parent := target.get_bone_global_pose(up) if up >= 0 else Transform3D.IDENTITY
		var src := source.get_bone_global_pose(_source_ids[slot])
		var rotation := parent.basis.orthonormalized().transposed()*_align*src.basis.orthonormalized()*_adjustments[slot]
		target.set_bone_pose_rotation(i,rotation.orthonormalized().get_rotation_quaternion())
		if i == _hips:
			var point := _destination_origin+_align*(src.origin-_source_origin)*_scale
			target.set_bone_pose_position(i,parent.affine_inverse()*point)
	if solver:
		var local := target.global_transform.affine_inverse()
		var frame := local*source.global_transform
		for chain in _settings.chains:
			var ids: Vector2i = _ends[chain.end]
			var point := frame*source.get_bone_global_pose(ids.x).origin
			var axes := target.get_bone_global_pose(ids.y).basis.orthonormalized()
			_goals[chain.end] = Transform3D(axes,point+axes*chain.offset)
		_goals[&"pelvis"] = target.get_bone_global_pose(_hips)
		solver.solve(_goals)
