extends "res://dev/tests/gasp_test.gd"

const Mover = preload("res://mechanics/character/full_body/mover.gd")

func check_hints(scene):
	var hints: HBoxContainer = scene.shortcuts.lines
	var gap := hints.get_viewport_rect().size.y-hints.get_global_rect().end.y
	check(gap>0. and gap<40. and hints.position.x<40.,"Controls must sit at bottom left")
	check(hints.get_child_count()==2 and hints.get_child(0) is Label,"Unexpected controls decoration")
	for column: Label in hints.get_children():
		check(column.material == null and column.get_theme_color("font_color") == Color.WHITE,
				"Shortcut ink must stay fixed over moving backgrounds")

func check_lighting(scene):
	var env: Environment = scene.get_node("Environment").environment
	var sun: DirectionalLight3D = scene.get_node("Key")
	check(sun.shadow_enabled and sun.rotation_degrees.is_equal_approx(Vector3(-30, 50, 0)), "Wrong sun direction")
	check(env.sky != null and env.fog_enabled and env.fog_depth_begin == 10., "Missing sky or near fog clearance")
	var floor_mat: ShaderMaterial = scene.get_node("Floor/Grid").material_override
	if scene.npc_level:
		check(env.background_color.s < .1 and not floor_mat.get_shader_parameter("floor_grid"), "NPC lighting or lane markings")
		return
	var initial := env.background_color
	check(initial.b > initial.r and initial.r > initial.g, "Expected lavender course")
	var course = scene.get_node("Course")
	course._station_step(Vector3(-2,0,2))
	check_hints(scene)
	check(env.background_color.s < .1, "Grey preset")
	course._station_step(Vector3(0,0,2))
	check_hints(scene)
	check(env.background_color.b > env.background_color.g and env.background_color.g > env.background_color.r, "Blue preset")
	course._station_step(Vector3(2,0,2))
	check_hints(scene)
	check(env.background_color == initial and env.fog_light_color == initial, "Fog and horizon must reset together")

func stand_on_pad(x: float, z: float):
	var walker = current_scene.walker
	walker.reset_momentum()
	walker.velocity = Vector3.ZERO
	walker.global_position = Vector3(x,.01,z)
	await frames(24)

func test():
	var lab = preload("res://scenes/demos/default_level.tscn").instantiate()
	check(lab.scene_file_path == ProjectSettings.get_setting("application/run/main_scene"),"Wrong startup scene")
	root.add_child(lab)
	current_scene = lab
	await frames(30)
	check_hints(lab)
	check_lighting(lab)
	var body = lab.get_node("FullBody")
	check(not lab.has_node("Target"),"Unexpected shooting prop")
	for pos in [Vector3(2.24,1.22,-8.7),Vector3(-48.,1.22,-40.)]:
		var probe := PhysicsRayQueryParameters3D.create(pos+Vector3.BACK,pos+Vector3.FORWARD)
		check(lab.walker.get_world_3d().direct_space_state.intersect_ray(probe).is_empty(),"Invisible barrier at "+str(pos))
	check(not body.motor is Mover and body.controller.motor == body.motor and body.normal_run and body.strafing,"Wrong CMC defaults")
	var course = lab.get_node("Course")
	course._station_step(Vector3(2,0,-1))
	check(course._over == -1,"Unexpected trigger at the former controls pad")
	check(lab.shortcuts.lines.is_visible_in_tree(),"Persistent shortcuts missing")
	await tap(KEY_N)
	check(body.motor is Mover and body.controller.motor == body.motor,"Mover switch failed")
	press(KEY_W,true)
	await frames(55)
	check(lab.walker.velocity.length()>3.,"Mover failed to run")
	press(KEY_W,false)
	await frames(38)
	await tap(KEY_N)
	check(not body.motor is Mover and body.controller.motor == body.motor,"CMC switch failed")
	await frames(360)
	check(lab.shortcuts.lines.is_visible_in_tree(),"Shortcuts expired")
	await tap(KEY_F6)
	check_hints(lab)
	check(body.normal_run and body.strafing,"Unexpected profile change")
	check(not lab.has_node("Gate") and not lab.has_node("Slope"),"Non-sample objects left on course")
	check(lab.model.find_children("*","Skeleton3D",true,false).size()==1,"Multiple player skeletons")
	var start_position: Vector3 = lab.walker.position
	lab.walker.position = Vector3(-2.2,.01,4.5)
	await frames(32)
	check(current_scene==lab and lab.walker.is_on_floor(),"Unexpected travel from clear floor")
	lab.walker.position = start_position
	await frames(3)
	await tap(KEY_F9)
	await frames(20)
	check(current_scene.scene_file_path.ends_with("/npc_level.tscn"),"NPC switch failed")
	check(current_scene.has_node("Shortcuts"),"Missing NPC shortcuts")
	check(not current_scene.get_node("FullBody").motor is Mover,"NPCLevel must start with CMC")
	check_hints(current_scene)
	check_lighting(current_scene)
	check(not current_scene.has_node("Course/Landscape"),"Parkour terrain leaked into NPC scene")
	await tap(KEY_F9)
	await frames(20)
	check(current_scene.scene_file_path.ends_with("/default_level.tscn"),"NPC return failed")
	check_lighting(current_scene)
	var station = current_scene.get_node("Course")
	check(station._buttons.size()==7,"Missing level pads")
	for i in 3:
		await stand_on_pad(-2.+2.*i,2.)
		check(station._over==i,"Style pad did not trigger")
	var style: int = current_scene.camera_presets.style
	await stand_on_pad(3.5,-1.)
	check(current_scene.camera_presets.style != style,"Camera pad failed")
	await stand_on_pad(5.,-1.)
	check(current_scene.visuals._selected == 1,"Model pad failed")
	await stand_on_pad(-6.,2.)
	check(current_scene.scene_file_path.ends_with("/npc_level.tscn"),"NPC pad failed")
	await tap(KEY_F1)
	await frames(60)
	check(current_scene.scene_file_path.ends_with("/default_level.tscn"),"F1 failed")
	await stand_on_pad(6.,2.)
	check(current_scene.scene_file_path.ends_with("/ragdoll_level.tscn"),"Ragdoll pad failed")
	check(not current_scene.get_node("FullBody").motor is Mover,"RagdollLevel must start with CMC")
	await tap(KEY_F1)
	await frames(30)
	check(current_scene.scene_file_path.ends_with("/default_level.tscn"),"F1 from ragdoll failed")
	await tap(KEY_F10)
	await frames(24)
	check(current_scene.scene_file_path.ends_with("/ragdoll_level.tscn"),"F10 to ragdoll failed")
	await tap(KEY_F10)
	await frames(24)
	check(current_scene.scene_file_path.ends_with("/default_level.tscn"),"F10 return failed")
	await tap(KEY_F4)
	await frames(20)
	check(current_scene.scene_file_path.ends_with("/animation_library.tscn"),"Library switch failed")
	for key in ["Relaxed","Tackle","Takedown","Ragdoll","LookAtPOI",""]:
		current_scene._quick_filter(key)
		var count: int = current_scene.clips.item_count
		if key.is_empty():
			check(count==1879,"Library reset")
		else:
			check(count>0 and current_scene.selected.findn(key)>=0,"Empty filter "+key)
		await frames(2)
	await tap(KEY_F4)
	await frames(25)
	check(current_scene.scene_file_path.ends_with("/default_level.tscn"),"Library return failed")
	await tap(KEY_F4)
	await frames(20)
	check(current_scene.scene_file_path.ends_with("/animation_library.tscn"),"Library reopen failed")
	await tap(KEY_F1)
	await frames(25)
	check(current_scene.scene_file_path.ends_with("/default_level.tscn"),"F1 from library failed")
	check(Input.mouse_mode==mouse,"Changed mouse capture")
	print("Checked startup, station pads, Mover/CMC, single player skeleton and all scene shortcuts")
	quit(1 if failed else 0)
