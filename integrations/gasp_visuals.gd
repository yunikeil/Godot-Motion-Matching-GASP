extends Node

const MODELS := preload("res://mechanics/character/full_body/visuals.scn")
const LABELS := ["UEFN Mannequin","Manny","Quinn"]

const Profile = preload("res://mechanics/character/full_body/visual_profile.gd")
const Transfer = preload("res://mechanics/character/full_body/pose_retarget.gd")
var _driver: Transfer
var _custom_name := ""
var _skins: Array[Node3D] = []
var _selected := 0

func attach(body: Node) -> void:
	var rig := body.get("rig") as Skeleton3D
	if not is_instance_valid(rig) or not _skins.is_empty():
		return
	var primary := rig.find_children("*","MeshInstance3D",true,false)[0] as MeshInstance3D
	_skins.append(primary)
	var collection := MODELS.instantiate()
	for label in LABELS.slice(1):
		var skin := collection.get_node(label) as MeshInstance3D
		skin.hide()
		skin.owner = null
		skin.reparent(rig,false)
		skin.skeleton = NodePath("..")
		_skins.append(skin)
	collection.free()
	set_process(false)
	var profile: Profile = body.visual_profile
	if profile and profile.scene:
		_attach_custom(body,profile)

func _attach_custom(body: Node, profile: Profile) -> void:
	var model := profile.scene.instantiate()
	if not model is Node3D:
		model.free()
		push_warning("Custom visual requires a Node3D root")
		return
	var skeleton := model as Skeleton3D
	if not skeleton:
		for node in model.find_children("*","Skeleton3D",true,false):
			skeleton = node
			break
	var mount := Node3D.new()
	mount.transform = Transform3D(Basis(Vector3.UP,deg_to_rad(profile.yaw_degrees)),profile.offset)
	mount.hide()
	body.actor.get_parent().add_child(mount)
	model.process_mode = Node.PROCESS_MODE_DISABLED
	mount.add_child(model)
	_driver = Transfer.new()
	if not _driver.bind(body.rig,skeleton,profile.names,profile.body_ik):
		mount.free()
		_driver = null
		push_warning("Incompatible visual. Check hips, head and bilateral limb mappings and IK chains")
		return
	_custom_name = profile.label
	_skins.append(mount)
	process_priority = body.lab.walker.traveller.process_priority + 2

func _process(_delta: float) -> void:
	if _driver and _skins[_selected].is_visible_in_tree():
		_driver.apply()

func skin_meshes() -> Array[MeshInstance3D]:
	var meshes: Array[MeshInstance3D] = []
	for skin in _skins:
		if skin is MeshInstance3D:
			meshes.append(skin)
		else:
			meshes.append_array(skin.find_children("*","MeshInstance3D",true,false))
	return meshes

func cycle() -> String:
	if not _skins.is_empty():
		_skins[_selected].hide()
		_selected = (_selected+1)%_skins.size()
		var custom := _selected >= LABELS.size()
		set_process(custom)
		if custom: _driver.apply()
		_skins[_selected].show()
		if custom: return _custom_name
	return LABELS[_selected]
