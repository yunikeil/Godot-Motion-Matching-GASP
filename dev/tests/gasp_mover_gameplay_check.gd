extends "res://dev/tests/gasp_test.gd"

func test():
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
	body.reset_motor()
	await frames(30)
	command.axis = Vector2.UP
	await frames(50)
	check(absf(walker.velocity.length()-3.75)<.02,"Run speed")
	command.axis = Vector2(1., -1.).normalized()
	await frames(28)
	command.axis = Vector2.UP
	await frames(17)
	command.sprint = true
	await frames(60)
	check(absf(walker.velocity.length()-5.85)<.02,"Sprint speed")
	command.crouch = true
	await physics_frame
	check(walker.crouch_slide.active,"Missing sprint slide")
	check(absf(walker.velocity.length() - (5.85 - 5. / 60.)) < .02,
			"Mover slide must brake on the first step")
	await frames(26)
	var clip = body.controller.player.current
	check(clip.source_key.begins_with("M_Relaxed_Slide_FootOut_Into_"),
			"Mover left its authored slide entry too early")
	command.crouch = false
	await physics_frame
	check(not walker.crouch_slide.active,"Slide must end on crouch release")
	var longest_recovery := 0.
	var lowest_toe := INF
	var sprint_loop := false
	for tick in 46:
		clip = body.controller.player.current
		if clip.source_key == "M_Relaxed_Slide_FootOut_Out_Moving_Run":
			longest_recovery = maxf(longest_recovery, clip.frame / body.bank.FPS)
			for joint in [&"ball_l", &"ball_r"]:
				var index: int = body.rig.find_bone(joint)
				var toe: Vector3 = body.rig.to_global(body.rig.get_bone_global_pose(index).origin)
				lowest_toe = minf(lowest_toe, toe.y - walker.global_position.y)
		elif clip.source_key == "M_Relaxed_Sprint_Loop_F":
			sprint_loop = true
			break
		await physics_frame
	# UE's Moving_Run recovery switches to the loop at its 0.852 s notify.
	check(longest_recovery > .81 and sprint_loop,"Mover must play its run recovery before returning to sprint")
	check(lowest_toe > -.04 and is_finite(lowest_toe),"Mover slide recovery foot crossed the floor")
	await frames(28)
	var z: float = walker.position.z
	var capsule_heading: float = walker.rotation.y
	var visual_heading: float = body.controller.yaw
	walker.traveller.orbit.yaw += PI
	var pivot := ""
	for tick in 28:
		await physics_frame
		var source: String = body.controller.player.current.source_key
		if pivot.is_empty() and source.begins_with("M_Relaxed_Sprint_Turn_180_"):
			pivot = source
	var capsule_turn := angle_difference(capsule_heading, walker.rotation.y)
	var visual_turn := angle_difference(visual_heading, body.controller.yaw)
	var pivot_turn := 1. if "_180_L_" in pivot else -1.
	check(not pivot.is_empty() and capsule_turn * pivot_turn > 0.,
			"Mover selected a sprint pivot against its capsule turn")
	check(visual_turn * capsule_turn > 0.,
			"Mover visual root turned against its capsule")
	await frames(37)
	check(walker.velocity.z>body.motor.run,"Reversal stalled below running speed")
	await frames(36)
	print("Turn ",walker.velocity," facing ",walker.rotation.y," displacement ",walker.position.z-z)
	check(walker.velocity.z>5.6 and walker.position.z>z and cos(walker.rotation.y)<-.95,"Sprint reversal lost input or facing")
	command.jump_held = true
	command.jump = true
	await frames(3)
	command.jump = false
	command.jump_held = false
	await frames(8)
	check(not walker.is_on_floor() and walker.position.y>.1,"Jump did not leave the floor")
	check(body.controller.player.current.source_key.begins_with("M_Relaxed_Jump_F_Start_Sprint_"),
			"Missing authored Mover sprint takeoff")
	await frames(65)
	print("Landing ",walker.position," velocity ",walker.velocity," sprint ",command.sprint)
	# Check the requested gait on landing separately from sustained ground speed.
	check(walker.is_on_floor() and body._forward_limit==body.motor.sprint,"Lost sprint request on landing")
	await frames(61)
	check(walker.is_on_floor() and walker.velocity.z>5.8,"Lost sprint after landing")
	# Start a controlled drop without sending a jump command.
	walker.position += Vector3.UP * 5.
	var played := PackedStringArray()
	for frame in 95:
		await physics_frame
		var key: String = body.controller.player.current.source_key
		if key not in played:
			played.append(key)
	print("Drop clips ",played)
	check(played.has("M_Relaxed_Jump_F_Off_Run_Lfoot") or played.has("M_Relaxed_Jump_F_Off_Run_Rfoot"),
			"Missing authored Mover step-off")
	check(played.has("M_Relaxed_Jump_Loop_Fall"),"Missing authored Mover fall loop")
	check(played.has("M_Relaxed_Jump_F_Land_Run_Heavy_Lfoot") or played.has("M_Relaxed_Jump_F_Land_Run_Heavy_Rfoot") or
			played.has("M_Relaxed_Jump_F_Land_Sprint_Heavy_Lfoot") or played.has("M_Relaxed_Jump_F_Land_Sprint_Heavy_Rfoot"),
			"Missing authored Mover heavy landing")
	command.sprint = false
	command.axis = Vector2.ZERO
	walker.position = Vector3(24., .01, 70.)
	walker.rotation.y = 0.
	walker.traveller.orbit.reset(0., -.18)
	walker.velocity = Vector3.ZERO
	walker.reset_momentum()
	body.reset_motor()
	await frames(40)
	command.axis = Vector2.UP
	await frames(8)
	check(body.controller.state == "Start", "Short Mover input did not start a step")
	command.axis = Vector2.ZERO
	await frames(12)
	var player = body.controller.player
	check(body.controller.state == "Idle" and player.layers.size() == 1,
			"Mover kept blending the run start after a short step was released")
	check(mouse==Input.mouse_mode,"Mouse capture")
	lab.queue_free()
	await frames(4)
	quit(1 if failed else 0)
