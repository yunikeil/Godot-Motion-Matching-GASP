extends SceneTree

const OUT := "res://mechanics/character/full_body/"
const IN := "res://.godot/native/"
const Bank = preload(OUT+"bank.gd")

const SchemaPack = preload("native_schema_pack.gd")

func _initialize():
	var args := OS.get_cmdline_user_args()
	if args.has("--schema-only"):
		var path := args[args.find("--schema-only")+1]
		quit(SchemaPack.build(load(OUT+"neutral.res"),path))
		return
	var bones := PackedStringArray(JSON.parse_string(FileAccess.get_file_as_string(IN+"bones.json"))[0])
	if not SchemaPack.valid_tracks(bones):
		push_error("Expected the UE 5.9 UEFN animation skeleton")
		quit(ERR_INVALID_DATA)
		return
	if not args.has("--bank-only"):
		skin(bones)
	if args.has("--skin-only"):
		quit()
		return
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(IN+"catalog.json"))
	var dense: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(IN+"dense.json"))
	var bank := Bank.new()
	bank.bones = bones
	for label in dense:
		var list := PackedStringArray()
		for key in dense[label]:
			assert(catalog.has(key))
			list.append(key.trim_prefix("M_Neutral_"))
		bank.groups[label.trim_prefix("PSD_Dense_")] = list
	var frames := 0
	for i in 2: bank.chunks.append(preload(OUT+"sequences.gd").new())
	for key in catalog:
		var raw := FileAccess.get_file_as_bytes(IN+"samples/"+key+".bin")
		var info := FileAccess.get_file_as_bytes(IN+"search/"+key+".bin").to_vector3_array()
		var name: String = key.trim_prefix("M_Neutral_")
		if raw.size()!=catalog[key][1]*bones.size()*Bank.CHANNELS*4 or info.size()!=catalog[key][1]*Bank.WIDTH:
			push_error("Unexpected sample or feature width in "+key)
			quit(ERR_INVALID_DATA)
			return
		frames += catalog[key][1]
		bank.chunks[bank.features.size()%2].data[name] = raw.compress(FileAccess.COMPRESSION_ZSTD)
		bank.features[name] = info
	print("Clips ",catalog.size()," frames ",frames," groups ",bank.groups.size())
	for i in bank.chunks.size():
		var result := ResourceSaver.save(bank.chunks[i],OUT+"clips_%d.res"%i,ResourceSaver.FLAG_CHANGE_PATH)
		assert(result==OK)
		bank.chunks[i].take_over_path(OUT+"clips_%d.res"%i)
	var error := ResourceSaver.save(bank,OUT+"neutral.res")
	quit(SchemaPack.build(bank,IN+"pose_schema.json") if error==OK else error)

func texture(file: String) -> Texture2D:
	var img := Image.load_from_file(IN+file)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func skin(bones: PackedStringArray):
	var doc := FBXDocument.new()
	var state := FBXState.new()
	state.set_handle_binary_image(0)
	var error := doc.append_from_file(IN+"skin.fbx",state)
	assert(error==OK)
	var imported := doc.generate_scene(state,30,false,false)
	var rig: Skeleton3D = imported.find_child("Skeleton3D",true,false)
	var surface: MeshInstance3D = rig.find_children("*","MeshInstance3D",true,false)[0]
	for b in bones: assert(rig.find_bone(b)>=0)
	print("Imported ",rig.get_bone_count()," bind ",surface.skin.get_bind_count()," pre ",rig.get_parent().transform)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = texture("D.png")
	mat.normal_enabled = true
	mat.normal_texture = texture("N.png")
	mat.roughness = .67
	surface.mesh.surface_set_material(0,mat)
	var root := Node3D.new()
	root.name = "Performer"
	surface.owner = null
	rig.owner = null
	rig.reparent(root,false)
	rig.owner = root
	surface.owner = root
	imported.free()
	var scene := PackedScene.new()
	var result := scene.pack(root)
	assert(result==OK)
	result = ResourceSaver.save(scene,OUT+"performer.scn",ResourceSaver.FLAG_COMPRESS)
	assert(result==OK)
	root.free()
