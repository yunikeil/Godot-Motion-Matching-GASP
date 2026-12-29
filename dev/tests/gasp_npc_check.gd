extends "res://dev/tests/gasp_test.gd"

func test():
	var lab = preload("res://scenes/demos/npc_level.tscn").instantiate()
	root.add_child(lab)
	await frames(36)
	var npc = lab.crowd
	check(npc.people.size()==5 and npc.slots.size()==6,"NPCLevel layout")
	var w = lab.walker
	var point = npc.slots.front()
	w.position = point.to_global(Vector3(0.,.01,-1.7))
	w.rotation.y = 0.
	await frames(12)
	await tap(KEY_E)
	check(npc.player_action.phase==1,"Missing bench approach")
	print("approach ",lab.get_node("FullBody").controller.player.current.key)
	await frames(335)
	print("seated ",npc.player_action.phase," at ",w.position)
	check(npc.player_action.phase==2,"Seat transition")
	var occupied := 0
	for slot in npc.slots:
		if slot.get_meta("occupied",false): occupied+=1
	print("occupied ",occupied)
	check(occupied>=2,"Missing NPC seat claims")
	await tap(KEY_E)
	await frames(225)
	check(npc.player_action.phase==0 and w.is_on_floor(),"Stand up failed")
	check(w.get_collision_exceptions().is_empty(),"Old collision exception")
	# Walk the observer through both sides of the distance band. Popping
	# between the two rosters at the midpoint would invalidate search history.
	var agent = npc.people[0]
	var motion = npc.actors[0].motion
	var limit: float = motion.settings.sparse_distance
	var margin: float = motion.settings.distance_margin
	for expected in [true,false]:
		w.position = agent.position+Vector3.RIGHT*(limit+(margin+1.)*(1. if expected else -1.))
		await frames(2)
		check(motion.sparse==expected,"LOD switch missed")
		w.position = agent.position+Vector3.RIGHT*limit
		await frames(2)
		check(motion.sparse==expected,"LOD oscillation at midpoint")
	check(mouse==Input.mouse_mode,"Mouse capture")
	lab.queue_free()
	await frames(3)
	quit(1 if failed else 0)
