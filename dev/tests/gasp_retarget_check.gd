extends "res://dev/tests/gasp_test.gd"
const Profile = preload("res://mechanics/character/full_body/visual_profile.gd")
const Transfer = preload("res://mechanics/character/full_body/pose_retarget.gd")

func test():
	var lab = walking_level()
	var body = lab.get_node("FullBody")
	var profile := Profile.new()
	profile.scene = body.skin
	body.visual_profile = profile
	root.add_child(lab)
	await frames(32)
	var visuals = lab.visuals
	for i in 3: visuals.cycle()
	check(visuals.is_processing(),"Final pose follower inactive")
	if not visuals._driver:
		quit(1)
		return
	var rig: Skeleton3D = body.rig
	var other: Skeleton3D = visuals._driver.target
	check(rig.get_bone_count()==91 and rig.get_bone_count()==other.get_bone_count(),"Wrong UE 5.9 rig")
	for name in [&"props_root",&"prop_01",&"poi"]:
		check(rig.find_bone(name)>=0 and other.find_bone(name)>=0,"Missing 5.9 helper "+name)
	press(KEY_W,true)
	await frames(64)
	await process_frame
	visuals._driver.apply()
	var worst := 0.
	for i in rig.get_bone_count():
		var a := rig.get_bone_global_pose(i)
		var b := other.get_bone_global_pose(i)
		worst = maxf(worst,a.origin.distance_to(b.origin))
	check(worst<.002,"Wrong identical skeleton transform %.5f"%worst)
	print("Maximum position error (m) ",worst)
	press(KEY_W,false)
	check(visuals.cycle()=="UEFN Mannequin" and not visuals.is_processing(),"Inactive follower still runs")
	# Changed names, different upper leg length and a different bind pose.
	var target := Skeleton3D.new()
	rig.get_parent().add_child(target)
	for i in rig.get_bone_count():
		var name := rig.get_bone_name(i)
		target.add_bone(Transfer.ALIASES.get(name,name))
		target.set_bone_parent(i,rig.get_bone_parent(i))
		var rest := rig.get_bone_rest(i)
		if name=="calf_l": rest.origin *= 1.15
		if name=="upperarm_r": rest.basis = rest.basis.rotated(Vector3.FORWARD,.41)
		target.set_bone_rest(i,rest)
	var driver := Transfer.new()
	check(driver.bind(rig,target,{}) and not driver._same_bind,"Alias mapping failed")
	driver.apply()
	var knee := target.find_bone("LeftLowerLeg")
	check(target.get_bone_pose_position(knee).is_equal_approx(target.get_bone_rest(knee).origin),"Leg stretched")
	var a := rig.find_bone("upperarm_r")
	var b := rig.find_bone("lowerarm_r")
	var d := rig.get_bone_global_pose(b).origin-rig.get_bone_global_pose(a).origin
	var e := target.get_bone_global_pose(b).origin-target.get_bone_global_pose(a).origin
	check(d.angle_to(e)<.002,"Different bind angles changed the reach direction")
	check(mouse == Input.mouse_mode,"Mouse capture")
	lab.queue_free()
	await frames(3)
	quit(1 if failed else 0)
