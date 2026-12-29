extends "res://dev/tests/gasp_test.gd"

const Base := "res://mechanics/character/full_body/"
const Warp = preload(Base+"orientation_warping.gd")
const Playback = preload(Base+"playback.gd")
const Step := 1./60.
const Forward := Vector3.FORWARD*.05

func test():
	check(Playback.strafe_warp_direction(Forward,Vector3.LEFT,-60.).is_equal_approx(Forward.lerp(Vector3.LEFT,.5)),"Trajectory yaw anticipation")
	var state := Warp.new()
	var result := state.evaluate(Forward,0.,Vector3.LEFT,.5,Step,{},8.)
	check(result.is_equal_approx(Vector3.LEFT*.05),"Root displacement must follow the full target")
	check(is_equal_approx(state.angle,PI/4.),"First update applies Enable_Warping")
	state.evaluate(Forward,0.,Vector3.LEFT,.5,Step,{},8.)
	check(is_equal_approx(state.angle,lerpf(PI/4.,PI/2.,8.*Step)*.5),"FInterpTo must start at the previous output")
	var previous := state.angle
	state.evaluate(Vector3.ZERO,0.,Vector3.LEFT,1.,Step,{},8.)
	check(is_equal_approx(state.angle,previous*(1.-8.*Step)),"Root below the threshold should interpolate to zero")
	state.evaluate(Forward,0.,Vector3.LEFT,0.,Step,{},8.)
	state.evaluate(Forward,0.,Vector3.RIGHT,1.,Step,{},8.)
	check(is_equal_approx(state.angle,-PI/2.),"A reactivated node should snap to its target")
	state = Warp.new()
	state.evaluate(Forward,0.,Forward.rotated(Vector3.UP,deg_to_rad(160.)),1.,Step,{},8.)
	check(absf(rad_to_deg(state.angle)+20.)<.001,"Reverse clip fallback")
	state = Warp.new()
	state.evaluate(Forward,deg_to_rad(20.),Forward,1.,Step,{},8.)
	state.evaluate(Forward,0.,Forward,1.,Step,{},8.)
	check(absf(rad_to_deg(state.angle)+13.)<.001,"Previous rotation must be removed before counter compensation")
	state.evaluate(Vector3.LEFT*.05,0.,Vector3.LEFT,1.,Step,{},8.)
	check(absf(rad_to_deg(state.angle)+13.*(1.-8.*Step))<.001,"A pivot must pause counter compensation")
	var rig_scene = load(Base+"performer.scn").instantiate()
	root.add_child(rig_scene)
	var rig: Skeleton3D = rig_scene.find_child("Skeleton3D",true,false)
	var player := Playback.new(load(Base+"neutral.res"),rig)
	var relaxed = load(Base+"library.res")
	for mover in [false,true]:
		player.select_graph(mover)
		var clip := "M_Relaxed_Run_Loop_F" if mover else "Run_Loop_F"
		var source = relaxed if mover else player.bank
		player.layers.clear()
		player.play(clip,0.,0.,true,true,source)
		player.evaluate(Step,1.)
		var raw := player.displacement
		var bones := ["pelvis","head","spine_05","ik_foot_root","ik_foot_l","ik_foot_r"]
		var initial := {}
		for bone in bones:
			var fk: String = bone.trim_prefix("ik_") if mover and bone in ["ik_foot_l","ik_foot_r"] else bone
			initial[bone] = rig.get_bone_global_pose(rig.find_bone(fk))
		var seen := []
		player.steer_sample = func(sample, _dt):
			seen.append(sample.delta)
			return sample.turn
		player.layers.clear()
		player.play(clip,0.,0.,true,true,source)
		var arc := deg_to_rad(38.)
		var motion := raw.rotated(Vector3.UP,arc)
		player.evaluate(Step,1.,motion,raw.length()/Step)
		check(raw.length()>.001 and player.current.feature(12).y>.99,"Invalid test clip or frame")
		check(absf(player.current.warp-arc)<.0001,"Clip orientation")
		check(player.displacement.distance_to(motion)<.00001,"Warped motion missing")
		check(seen.size()==1 and seen.front().distance_to(raw if mover else motion)<.00001,"Wrong steering order")
		for bone in bones:
			var before: Transform3D = initial[bone]
			var after := rig.get_bone_global_pose(rig.find_bone(bone))
			var share := .6 if mover else .5
			if bone=="ik_foot_root": share=1.
			if bone=="head": share=0.
			if bone=="spine_05": share*=3./8. if mover else 0.
			var expected := Basis(Vector3.UP,arc*share)*before.basis
			check(expected.x.distance_to(after.basis.x)<.0001 and expected.z.distance_to(after.basis.z)<.0001,"Incorrect rotation of "+bone)
			if bone in ["ik_foot_l","ik_foot_r"]:
				var goal := before.origin.rotated(Vector3.UP,arc)
				check(after.origin.distance_to(goal)<.0001,"Incorrect translation of "+bone)
		print("Mover ",mover," target and output (deg) ",rad_to_deg(player.current.orientation.target)," ",rad_to_deg(player.current.warp))
		if mover:
			player.layers.clear()
			player.play(clip,0.,0.,true,true,source)
			player.evaluate(Step,1.,raw,raw.length()*.5/Step)
			check(player.displacement.distance_to(raw*.5)<.00001,"Stride length")
			var axis := raw.normalized()
			for side in ["l","r"]:
				var p: Vector3 = initial["ik_foot_"+side].origin
				var hip := rig.get_bone_global_pose(rig.find_bone("thigh_"+side)).origin
				var ankle := rig.get_bone_global_pose(rig.find_bone("ik_foot_"+side)).origin
				check(absf(axis.dot(ankle-hip)-axis.dot(p-hip)*.5)<.0001,"Stride projection")
	player.layers.clear()
	player.play("M_Relaxed_Run_Reface_Start_090_L_Lfoot",5.,0.,false,true,relaxed)
	player.evaluate(Step,6.,Vector3.LEFT,0.)
	check(player.current.feature(12).y>.09 and player.current.warp==0. and player.current.stride_node.scale==1.,
			"Exposed inputs must read the pre-tick curve")
	rig_scene.queue_free()
	await frames(3)
	check(mouse==Input.mouse_mode,"Mouse capture")
	quit(1 if failed else 0)
