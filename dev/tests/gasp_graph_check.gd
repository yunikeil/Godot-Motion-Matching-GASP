extends "res://dev/tests/gasp_test.gd"

const PathBase := "res://mechanics/character/full_body/"
const Graph = preload(PathBase+"anim_graph.gd")
const Playback = preload(PathBase+"playback.gd")
const Step := 1./60.

func test():
	var offset := Graph.Root.new()
	const mode = Graph.Root.Mode
	offset.reset(Vector3.ZERO,0.)
	offset.update(.1,Vector3.FORWARD,0.,Vector3.FORWARD*.5,.4,
			mode.ACCUMULATE,mode.ACCUMULATE,.20,.1,.1)
	check(offset.point.is_equal_approx(Vector3.FORWARD*.8),"Offset radius")
	offset.update(.1,Vector3.FORWARD,0.,Vector3.RIGHT,1.,mode.RELEASE,mode.RELEASE,.2,.1,.1)
	# OffsetRootBone::DamperImplicit uses InvExpApprox(ln(2)), not exp.
	check(offset.point.is_equal_approx(Vector3.FORWARD*.900022526) and is_equal_approx(offset.yaw,.199954948),"Offset decay")
	offset.update(.1,Vector3.RIGHT*8.,1.,Vector3.ZERO,0.,mode.LOCK,mode.LOCK,.2,.1,.1)
	check(offset.point==Vector3.RIGHT*8. and is_equal_approx(offset.yaw,1.),"Teleport reset")

	var level = walking_level()
	root.add_child(level)
	await frames(32)
	var body = level.get_node("FullBody")
	var player := Playback.new(body.controller.bank,body.rig)
	check(player.graph.get("profile")=="FastFeet+Root_Weight","CMC profile")
	check(is_equal_approx(player.factors.get(&"root",-1.),.1),"Root weight")
	player.select_graph(true)
	check(player.graph.get("profile")=="FastFeet_FastRoot","Mover profile")
	check(is_equal_approx(player.factors.get(&"foot_l",-1.),.75),"Leg duration")
	check(is_equal_approx(player.factors.get(&"root",-1.),.5),"Mover root duration")
	check(player.graph.steering_time==10.,"Mover steering horizon")
	player.select_graph(false)
	player.notify_tracks = {"Run_Loop_F":[[.01,"Left"],[.02,"Left"],[.025,"Right"]]}
	player.play("Run_Loop_F",0.,0.,true,true)
	var count := 0
	for tick in 5:
		player.evaluate(Step)
		count += player.notifications.size()
	check(count==2,"Notify filtering should retain the other foot")
	player.play("Walk_Loop_F",0.,.5,true,true)
	player.evaluate(Step)
	player.play("Run_Loop_F",0.,.5,true,true)
	check(player.layers.size()==2,"Rapid replacement")
	var frozen := false
	for i in 9:
		for tick in 3: player.evaluate(Step)
		player.play("Walk_Loop_F" if i%2==0 else "Run_Loop_F",0.,.5,true,true)
		player.evaluate(Step)
		var total := 0.
		for sample in player.layers: total += sample.contribution
		check(is_equal_approx(total,1.),"Layer contribution lost")
		check(player.layers.size()<=player.graph.maximum+1,"Stack overflow")
		if player.layers[0].frozen:
			frozen = true
			var saved := player.layers[0].stored_pose.duplicate()
			player.evaluate(Step)
			check(saved==player.layers[0].stored_pose,"Frozen layer mutated")
	check(frozen,"No blended tail stored")
	for i in 48: player.evaluate(Step)
	check(player.layers.size()==1,"Expired transitions still active")
	check(mouse==Input.mouse_mode,"Mouse capture")
	print("Graph profiles, root offsets, notification filters, stack replacement and stored tail checked")
	level.queue_free()
	await frames(4)
	quit(1 if failed else 0)
