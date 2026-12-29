extends SceneTree

func _initialize():
	var doc := FBXDocument.new()
	var state := FBXState.new()
	state.set_handle_binary_image(GLTFState.HANDLE_BINARY_DISCARD_TEXTURES)
	if doc.append_from_file(ProjectSettings.globalize_path("res://.godot/gasp_audit/bench.fbx"),state)!=OK:
		push_error("Cannot read exported bench.fbx")
		quit(1)
		return
	var model := doc.generate_scene(state,30,false,false)
	var meshes := model.find_children("*","MeshInstance3D",true,false) if model else []
	if meshes.size()!=1 or not meshes[0].mesh:
		push_error("Expected one static mesh in bench.fbx")
		if model: model.free()
		quit(1)
		return
	var mesh: Mesh = meshes[0].mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = Color("bf694a")
	material.roughness = .73
	for surface in mesh.get_surface_count(): mesh.surface_set_material(surface,material)
	var back := Vector3.ZERO
	var count := 0
	for p in mesh.get_faces():
		if p.z>.70:
			back += p
			count+=1
	if count==0:
		push_error("Unexpected bench scale or orientation")
		model.free()
		quit(1)
		return
	print("Back centre ",back/count)
	var result := ResourceSaver.save(mesh,"res://scenes/demos/bench.res",ResourceSaver.FLAG_COMPRESS)
	model.free()
	quit(result)
