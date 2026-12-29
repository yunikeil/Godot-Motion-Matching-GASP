extends "res://dev/tests/gasp_test.gd"
# Set GASP_TRAJECTORY_OUTPUT to render the same DROP forecast before and after projection.

var output := OS.get_environment("GASP_TRAJECTORY_OUTPUT")

func test():
	var native := &"GaspPoseIndex"
	var method := &"trajectory_debug_draw"
	var native_draw := ClassDB.class_exists(native) and ClassDB.class_has_method(native, method, true)
	check(native_draw, "UE 5.9 trajectory debug draw is unavailable")
	if not native_draw:
		quit(1)
		return
	_check_native_draw(native, method)
	var lab = preload("res://scenes/demos/default_level.tscn").instantiate()
	lab.start_mover = true
	root.add_child(lab)
	await frames(32)
	lab.set_physics_process(false)
	var walker = lab.walker
	var body = lab.get_node("FullBody")
	var command = lab.input_sample
	command.active = true
	walker.position = Vector3(24., .01, 70.)
	walker.traveller.orbit.reset(0., -.18)
	walker.reset_momentum()
	await frames(28)
	check(lab._preview == null,"Prediction was allocated before P")
	await tap(KEY_P)
	for mode in ["Mover", "CMC"]:
		check(lab._preview != null,"P did not enable prediction")
		if lab._preview == null:
			quit(1)
			return
		command.axis = Vector2.UP
		await frames(32)
		command.axis = Vector2.ZERO
		await frames(2)
		var braking: Dictionary = body._prediction()
		var points: PackedVector3Array = braking.get("points",PackedVector3Array())
		var times: PackedFloat32Array = braking.get("times",PackedFloat32Array())
		var facings: PackedVector3Array = braking.get("facings",PackedVector3Array())
		check(points.size() > 10 and times.size() == points.size() and facings.size() == points.size(),
				mode + " trajectory sample arrays")
		if points.size() > 10:
			check(times[0] < 0. and times[-1] > .5,mode + " missing history or future")
			var current := times.bsearch(0.)
			check(points[-1].distance_to(points[current]) > .05,mode + " lacks braking inertia")
			for facing in facings:
				check(is_equal_approx(facing.length(),1.),mode + " facing is not a unit vector")
		lab._prediction()
		check(lab._preview.visible and lab._preview.mesh.get_surface_count() == 1,mode + " missing geometry")
		await frames(48)
		command.jump_held = true
		command.jump = true
		await frames(3)
		command.jump = false
		command.jump_held = false
		await frames(5)
		if mode == "Mover":
			check(body.controller.player.current.source_key.begins_with("M_Relaxed_Jump_F_Start_Stand_"),
					"Missing authored Mover standing takeoff")
		var airborne: Dictionary = body._prediction()
		check(not walker.is_on_floor(),mode + " test jump failed")
		var display: Dictionary = lab.trajectory_display_source.call()
		var jump: PackedVector3Array = display.get("points", PackedVector3Array())
		var jump_times: PackedFloat32Array = airborne.get("times",PackedFloat32Array())
		if jump.size() > 10:
			var current := jump_times.bsearch(0.)
			check(jump[jump_times.bsearch(.16)].y > jump[current].y + .06,mode + " flattened the jump")
			if mode == "CMC":
				var raw_jump: PackedVector3Array = airborne.points
				check(jump.size() == raw_jump.size() and display.get("times") == jump_times
					and display.get("facings") == airborne.facings, "CMC changed jump sample count, times or facings")
				for index in mini(raw_jump.size(), jump.size()):
					var raw_point := raw_jump[index]
					var display_point := jump[index]
					var tolerance := .02 if absf(raw_point.y) <= .02 else .0001
					check(is_equal_approx(display_point.x, raw_point.x) and is_equal_approx(display_point.z, raw_point.z)
						and absf(display_point.y - raw_point.y) <= tolerance,
						"CMC changed its jump outside the floor clearance at sample %d" % index)
		else:
			check(false,mode + " missing jump trajectory")
		await frames(90)
		if mode == "Mover":
			await _check_drop(lab, body)
			command.axis = Vector2.ZERO
			walker.position = Vector3(24., .01, 70.)
			walker.reset_momentum()
			body.reset_motor()
			await frames(32)
			await tap(KEY_N)
	await tap(KEY_P)
	check(lab._preview == null,"P did not release prediction geometry")
	check(mouse == Input.mouse_mode,"Mouse capture")
	lab.queue_free()
	await frames(4)
	quit(1 if failed else 0)

func _check_drop(lab, body) -> void:
	var walker = lab.walker
	var command = lab.input_sample
	# Start at the DROP course destination and run off the existing platform.
	walker.global_position = Vector3(24., 30.212, -58.)
	walker.rotation.y = 0.
	walker.traveller.orbit.reset(0., -.18)
	walker.reset_momentum()
	body.reset_motor()
	await frames(20)
	check(walker.is_on_floor(), "Mover DROP platform did not support the walker")
	command.axis = Vector2.UP
	for tick in 230:
		await physics_frame
		if walker.is_on_floor() or walker.velocity.y >= -.1:
			continue
		var raw: Dictionary = lab.prediction_source.call()
		var points: PackedVector3Array = raw.get("points", PackedVector3Array())
		if points.size() < 10 or points[-1].y >= -1.0:
			continue
		var query := PhysicsRayQueryParameters3D.create(Vector3(points[-1].x, 1., points[-1].z),
			Vector3(points[-1].x, -1., points[-1].z), walker.collision_mask, [walker.get_rid()])
		var hit: Dictionary = walker.get_world_3d().direct_space_state.intersect_ray(query)
		check(hit.get("collider") == lab.get_node("Floor"), "Mover DROP did not forecast through the course floor")
		if hit.is_empty():
			return
		var floor_y: float = hit.position.y
		var display: Dictionary = lab.trajectory_display_source.call()
		var displayed_points: PackedVector3Array = display.get("points", PackedVector3Array())
		check(displayed_points.size() == points.size() and display.get("times") == raw.times
			and display.get("facings") == raw.facings, "Mover DROP changed sample times, facings or count")
		if displayed_points.size() == points.size():
			var first_future: int = raw.times.bsearch(.0001)
			check(displayed_points.slice(0, first_future) == points.slice(0, first_future),
				"Mover DROP changed trajectory history")
			check(absf(displayed_points[-1].y - floor_y) <= .001,
				"Mover DROP's final sample did not meet the floor")
			check(Vector2(displayed_points[-1].x, displayed_points[-1].z)
				.is_equal_approx(Vector2(points[-1].x, points[-1].z)), "Mover DROP changed horizontal landing position")
		lab._prediction()
		var minimum: float = lab._preview.mesh.get_aabb().position.y
		# The native sample marker has a 1 cm radius around its trajectory point.
		check(minimum >= floor_y - .0101,
			"Mover DROP drew beneath the floor: %.3f m (raw final %.3f m)" % [minimum - floor_y, points[-1].y - floor_y])
		check(lab.prediction_source.call() == raw, "Drawing Mover DROP altered the raw trajectory")
		print("Mover DROP overlay floor %.3f m, rendered minimum %.3f m, raw final %.3f m"
			% [floor_y, minimum, points[-1].y])
		if not output.is_empty() and DisplayServer.get_name() != "headless":
			await _capture_drop(lab, raw, Vector3(points[-1].x, floor_y, points[-1].z))
		return
	check(false, "Mover DROP never produced an airborne trajectory penetrating the floor")

func _capture_drop(lab, raw: Dictionary, landing: Vector3) -> void:
	DirAccess.make_dir_recursive_absolute(output)
	for child in lab.get_children():
		if child is CanvasLayer:
			child.hide()
	var camera := Camera3D.new()
	lab.add_child(camera)
	camera.fov = 46.
	camera.look_at_from_position(landing + Vector3(6., 1.8, 2.), landing + Vector3.UP)
	camera.make_current()
	paused = true
	lab._draw_path(raw.points, raw.facings, raw.times)
	await RenderingServer.frame_post_draw
	check(root.get_texture().get_image().save_png(output.path_join("mover-drop-overlay-before.png")) == OK,
		"Could not save uncorrected DROP overlay")
	lab._prediction()
	await RenderingServer.frame_post_draw
	check(root.get_texture().get_image().save_png(output.path_join("mover-drop-overlay-after.png")) == OK,
		"Could not save corrected DROP overlay")
	paused = false
	camera.queue_free()
	lab.walker.traveller.follow_actor()

func _check_native_draw(native: StringName, method: StringName) -> void:
	var commands: PackedVector3Array = ClassDB.class_call_static(native, method,
		PackedVector3Array([Vector3.ZERO, Vector3.FORWARD]),
		PackedVector3Array([Vector3.FORWARD, Vector3.RIGHT]), PackedFloat32Array([0., .1]))
	check(commands.size() == 21, "Two trajectory samples must issue two spheres, four axes and one link")
	if commands.size() != 21:
		return
	check(commands[1].is_equal_approx(Vector3(.01, 4., 0.)) and commands[2] == Vector3(-256, 0, 0),
		"Unexpected native sphere command")
	check(commands[4].is_equal_approx(Vector3.FORWARD * .12) and commands[5] == Vector3(255, 0, 0),
		"Unexpected zero-time forward axis")
	check(commands[7].is_equal_approx(Vector3.RIGHT * .12) and commands[8] == Vector3(243, 156, 18),
		"Unexpected zero-time right axis")
	check(commands[10] == Vector3.FORWARD and commands[11] == Vector3.ZERO, "Unexpected native link")
	check(commands[16].is_equal_approx(Vector3.FORWARD + Vector3.RIGHT * .12) and commands[17] == Vector3(0, 0, 255),
		"Unexpected future forward axis")
	check(commands[19].is_equal_approx(Vector3.FORWARD + Vector3.BACK * .12) and commands[20] == Vector3(26, 188, 156),
		"Unexpected future right axis")
