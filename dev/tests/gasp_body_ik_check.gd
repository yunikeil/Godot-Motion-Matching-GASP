extends "res://dev/tests/gasp_test.gd"

const Profile = preload("res://mechanics/character/full_body/visual_profile.gd")
const Transfer = preload("res://mechanics/character/full_body/pose_retarget.gd")

func _variant(skin: PackedScene) -> PackedScene:
	# Keep the real skin and topology, including helper and twist bones.
	var model := skin.instantiate()
	var rig := model.find_child("Skeleton3D",true,false) as Skeleton3D
	for id in rig.get_bone_count():
		var rest := rig.get_bone_rest(id)
		match rig.get_bone_name(id):
			"calf_l", "calf_r": rest.origin *= .85
			"foot_l", "foot_r": rest.origin *= 1.05
			"upperarm_l", "upperarm_r": rest.origin *= 1.10
			"lowerarm_l", "lowerarm_r": rest.origin *= .88
			"hand_l", "hand_r": rest.origin *= 1.04
			"spine_03": rest.origin *= 1.20
		rig.set_bone_rest(id,rest)
	var scene := PackedScene.new()
	check(scene.pack(model)==OK,"Unable to pack variant")
	model.free()
	return scene

func _point(rig: Skeleton3D, key: StringName) -> Vector3:
	return rig.get_bone_global_pose(rig.find_bone(key)).origin

func _bend(rig: Skeleton3D, chain) -> float:
	var a := _point(rig,chain.upper)
	var b := _point(rig,chain.middle)
	var c := _point(rig,chain.end)
	return rad_to_deg((b-a).angle_to(c-b))

func _constraints(driver: Transfer, fk: Transfer, profile: Profile) -> void:
	var settings := profile.body_ik
	var rig := driver.target
	var source := driver.source
	var source_poses := []
	for i in source.get_bone_count(): source_poses.append(source.get_bone_pose(i))
	# Make the transferred contacts mutually incompatible. Pin the shoulder
	# cone, restrict both knees and elbows and check the prescribed budgets.
	settings.pelvis_travel = .018
	for chain in settings.chains:
		chain.minimum_bend = 67.
		chain.maximum_bend = 68.
		if chain.end == &"hand_l": chain.swing_limit = 0.
	fk.apply()
	var hips := _point(rig,"pelvis")
	var initial := {}
	for key in settings.joint_limits:
		initial[key] = rig.get_bone_pose_rotation(rig.find_bone(key))
	var arm := rig.find_bone("upperarm_l")
	var upper := rig.get_bone_pose_rotation(arm)
	driver.apply()
	check(driver.solver.max_error>.01,"Fixture did not saturate reach limits")
	var shift := hips.distance_to(_point(rig,"pelvis"))
	check(shift>.0005 and shift<=.01801,"Pelvis limit violated")
	var turned := false
	for key in initial:
		var angle := rad_to_deg(rig.get_bone_pose_rotation(rig.find_bone(key)).angle_to(initial[key]))
		check(angle<=settings.joint_limits[key]+.02,"Joint limit violated "+key)
		if str(key).begins_with("spine") and angle>.25: turned = true
	check(turned,"Spine did not share hand reach")
	check(upper.angle_to(rig.get_bone_pose_rotation(arm))<.002,"Locked shoulder swung")
	for chain in settings.chains:
		var bend := _bend(rig,chain)
		check(bend>=66.98 and bend<=68.02,"Flexion outside limits for %s (%.4f)"%[chain.middle,bend])
		var target: Transform3D = driver._goals[chain.end]
		var pose := rig.get_bone_global_pose(rig.find_bone(chain.end))
		check(pose.basis.get_rotation_quaternion().angle_to(target.basis.get_rotation_quaternion())<.002,"End orientation drift")
	# Replay this same pose with reversed order. A serial left/right solve
	# gives priority to the last chain, especially at saturated reach.
	var reference := []
	for i in rig.get_bone_count(): reference.append(rig.get_bone_global_pose(i))
	var alternate := Transfer.new()
	settings.chains.reverse()
	check(alternate.bind(source,rig,{},settings),"Alternate chain order failed")
	alternate.apply()
	var worst := 0.
	for i in rig.get_bone_count():
		var pose := rig.get_bone_global_pose(i)
		worst = maxf(worst,pose.origin.distance_to(reference[i].origin))
		check(pose.is_finite(),"Invalid constrained pose")
	check(worst<.0001,"Limb order affected solve %.5f"%worst)
	print("Limits test, pelvis travel (m) ",shift," order error (m) ",worst)
	for i in source.get_bone_count():
		check(source.get_bone_pose(i).is_equal_approx(source_poses[i]),"Visual changed the driver")
	settings.chains.reverse()

func test():
	var lab = walking_level()
	var body = lab.get_node("FullBody")
	var profile := Profile.new()
	profile.scene = _variant(body.skin)
	body.visual_profile = profile
	root.add_child(lab)
	await frames(32)
	var visuals = lab.visuals
	for i in 3: visuals.cycle()
	var driver: Transfer = visuals._driver
	if not driver or not driver.solver:
		push_error("Missing solver on custom visual")
		quit(1)
		return
	var rig := driver.target
	var source := driver.source
	var settings := profile.body_ik
	var fk := Transfer.new()
	check(fk.bind(source,rig,{}),"Failed to construct FK reference")
	var worst := 0.
	var before := 0.
	var after := 0.
	var samples := 0
	var run_usec := 0
	var passes := 0
	var pelvis_travel := 0.
	var joint_change := 0.
	lab.gear.loadout.select(&"carbine")
	press(KEY_W,true)
	for i in 100:
		await physics_frame
		var frame := rig.global_transform.affine_inverse()*source.global_transform
		for chain in settings.chains:
			var goal := frame*_point(source,chain.end)
			var error := _point(rig,chain.end).distance_to(goal)
			worst = maxf(worst,error)
			after += error
			samples += 1
			for key in [chain.middle,chain.end]:
				var id := rig.find_bone(key)
				var length := rig.get_bone_pose_position(id).length()
				check(absf(length-rig.get_bone_rest(id).origin.length())<.00001,"Stretched "+key)
		passes += driver.solver.iterations_used
		var pelvis := _point(rig,"pelvis")
		var spine := rig.get_bone_pose_rotation(rig.find_bone("spine_03"))
		fk.apply()
		pelvis_travel = maxf(pelvis_travel,pelvis.distance_to(_point(rig,"pelvis")))
		joint_change = maxf(joint_change,spine.angle_to(rig.get_bone_pose_rotation(rig.find_bone("spine_03"))))
		for chain in settings.chains:
			before += _point(rig,chain.end).distance_to(frame*_point(source,chain.end))
		var start := Time.get_ticks_usec()
		driver.apply()
		run_usec += Time.get_ticks_usec()-start
	press(KEY_W,false)
	print("Endpoint error (m) FK mean ",before/samples," IK mean ",after/samples," worst ",worst,
		" follower usec ",run_usec/100.)
	print("Solver iterations ",passes," pelvis ",pelvis_travel," spine ",rad_to_deg(joint_change))
	check(after < before*.1 and worst < .005,"Follower lost the animated contact targets")
	check(passes>0 and pelvis_travel>.01,"Fixture bypassed the full-body correction")
	check(lab.gear.loadout.held and lab.walker.velocity.length()>1.,"Follower interfered with gameplay")
	await frames(50)
	_constraints(driver,fk,profile)
	check(mouse==Input.mouse_mode,"Mouse capture")
	lab.queue_free()
	await frames(3)
	quit(1 if failed else 0)
