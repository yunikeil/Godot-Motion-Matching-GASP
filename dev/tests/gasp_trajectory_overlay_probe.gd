extends "res://dev/tests/gasp_test.gd"
# With --no-mouse-capture, render live running jumps and replay optional UE 5.9 JSON.
# Set GASP_TRAJECTORY_OUTPUT to the directory used by gasp_trajectory_reference.py.

var output := OS.get_environment("GASP_TRAJECTORY_OUTPUT")

func test():
	if output.is_empty():
		check(false, "Set GASP_TRAJECTORY_OUTPUT for trajectory artifacts.")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(output)
	for mode in ["mover", "cmc"]:
		_replay_reference(mode)
		if DisplayServer.get_name() != "headless":
			await _capture_jump(mode)
	check(mouse == Input.mouse_mode, "Mouse capture")
	quit(1 if failed else 0)

func _capture_jump(mode: String) -> void:
	var lab = preload("res://scenes/demos/default_level.tscn").instantiate()
	lab.start_mover = mode == "mover"
	root.add_child(lab)
	await frames(32)
	lab.set_physics_process(false)
	for child in lab.get_children():
		if child is CanvasLayer:
			child.hide()
	var walker = lab.walker
	var command = lab.input_sample
	command.active = true
	walker.position = Vector3(24., .01, 70.)
	walker.traveller.orbit.reset(0., -.18)
	walker.reset_momentum()
	await frames(28)
	await tap(KEY_P)
	command.axis = Vector2.UP
	await frames(60)
	var steps: Array[Dictionary] = []
	var launch_frame := -1
	var captured := false
	var snapshot: Dictionary
	for tick in range(1, 21):
		command.jump_held = tick <= 4
		command.jump = tick == 1
		await physics_frame
		var frame := Engine.get_physics_frames()
		var velocity: Vector3 = walker.velocity
		if launch_frame < 0 and velocity.y > 0. and not walker.is_on_floor():
			launch_frame = frame
		var age := frame - launch_frame if launch_frame >= 0 else -1
		steps.append({
			"frame": frame, "seconds": float(frame) / Engine.physics_ticks_per_second,
			"age": age, "jump_held": command.jump_held,
			"velocity_m_s": [velocity.x, velocity.y, velocity.z], "height_m": walker.global_position.y,
		})
		if age == 5:
			snapshot = lab.prediction_source.call()
			captured = true
			break
	check(captured and lab._preview != null, mode + " running jump overlay was not visible")
	if not captured or lab._preview == null:
		lab.queue_free()
		return
	var points: PackedVector3Array = snapshot.points
	var times: PackedFloat32Array = snapshot.times
	var facings: PackedVector3Array = snapshot.facings
	check(not points.is_empty(), mode + " jump trajectory missing")
	if not points.is_empty():
		var origin := points[_first_future_sample(times)]
		var rows := []
		for index in points.size():
			var offset := points[index] - origin
			var axis := facings[index]
			rows.append([times[index], offset.x, offset.y, offset.z, axis.x, axis.y, axis.z])
		var stream := FileAccess.open(output.path_join(mode + "-godot59-trajectory.json"), FileAccess.WRITE)
		if stream:
			stream.store_string(JSON.stringify({"launch_frame": launch_frame, "steps": steps, "samples": rows}))
		else:
			check(false, "Could not save " + mode + " jump transforms")
	var camera := Camera3D.new()
	lab.add_child(camera)
	camera.fov = 49.
	var at: Vector3 = walker.global_position
	camera.look_at_from_position(at + Vector3(8.3, 3.1, 1.8), at + Vector3(0., -.55, -1.6))
	camera.make_current()
	lab.process_mode = Node.PROCESS_MODE_DISABLED
	lab._prediction()
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(image.save_png(output.path_join(mode + "-jump-pose-search-59.png")) == OK, "Could not save " + mode)
	lab.queue_free()
	await frames(4)

func _replay_reference(mode: String) -> void:
	var path := output.path_join(mode + "-ue59-trajectory.json")
	if not FileAccess.file_exists(path):
		return
	var trace: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	check(trace is Dictionary and trace.has("captures"), mode + " invalid UE trajectory trace")
	if trace is not Dictionary or not trace.has("captures"):
		return
	var captures: Variant = trace.captures
	check(captures is Array and captures.size() == 3, mode + " UE capture incomplete")
	if captures is not Array or captures.size() != 3:
		return
	for capture in captures:
		var points := PackedVector3Array()
		var facings := PackedVector3Array()
		var sides := PackedVector3Array()
		var times := PackedFloat32Array()
		for sample in capture.samples:
			var p: Array = sample.position
			var q: Array = sample.quaternion
			var facing := Quaternion(q[0], q[1], q[2], q[3]).normalized()
			points.append(_ue_axis(Vector3(p[0], p[1], p[2])) * .01)
			facings.append(_ue_axis(facing * Vector3.RIGHT))
			sides.append(_ue_axis(facing * Vector3.UP))
			times.append(sample.time)
		var commands: PackedVector3Array = ClassDB.class_call_static(
			&"GaspPoseIndex", &"trajectory_debug_draw", points, facings, times)
		check(commands.size() == 12 * points.size() - 3, mode + " missed sample draw commands")
		if commands.size() != 12 * points.size() - 3:
			continue
		for i in points.size():
			var command := 12 * i
			var current := points[i]
			check(commands[command].is_equal_approx(current), mode + " moved sample position")
			check(commands[command + 4].is_equal_approx(current + .12 * facings[i]), mode + " changed UE X axis")
			check(commands[command + 7].is_equal_approx(current + .12 * sides[i]), mode + " changed UE Y axis")
			var is_past := times[i] <= 0.
			check(commands[command + 5] == (Vector3(255, 0, 0) if is_past else Vector3(0, 0, 255)),
				mode + " changed X color")
			check(commands[command + 8] == (Vector3(243, 156, 18) if is_past else Vector3(26, 188, 156)),
				mode + " changed Y color")
		var now := points[_first_future_sample(times)]
		print("%s frame %d, age %s, %d samples [%.3f, %.3f] s, final offset %s m" %
			[mode, capture.frame, capture.age, points.size(), times[0], times[-1], points[-1] - now])

func _ue_axis(value: Vector3) -> Vector3:
	return Vector3(value.y, value.z, -value.x)

func _first_future_sample(times: PackedFloat32Array) -> int:
	for index in times.size():
		if times[index] > 0.:
			return index
	return times.size() - 1
