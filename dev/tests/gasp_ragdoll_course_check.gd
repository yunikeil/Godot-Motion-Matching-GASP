extends "res://dev/tests/gasp_test.gd"

func test():
	var lab = preload("res://scenes/demos/ragdoll_level.tscn").instantiate()
	root.add_child(lab)
	await frames(36)
	var course = lab.physics_course
	var full = lab.get_node("FullBody")
	var w = lab.walker
	check(course.pads.size()==8 and course.devices.size()==20 and lab.crowd.people.size()==2,"Incomplete RagdollLevel")
	var origins := []
	for device in course.devices:
		check(not device._bodies.is_empty(),"Obstacle has no moving parts")
		origins.append(device._bodies[0].global_transform)
		check(device._bodies[0].global_position.length()>10.,"Obstacle placed at origin")
	await frames(18)
	var moving := 0
	for i in origins.size():
		if not course.devices[i]._bodies[0].global_transform.is_equal_approx(origins[i]): moving += 1
	print("Moving at rest ",moving)
	check(moving>=8,"Idle mechanisms did not start")
	w.traveller.orbit.reset(.67,-.18)
	for i in course.pads.size():
		course._lock = 0.
		w.reset_momentum()
		w.velocity = Vector3.ZERO
		w.global_position = course.pads[i]+Vector3.UP*.02
		w.traveller.reset_interpolation(true)
		await frames(4)
		check(absf(w.traveller.orbit.yaw-.67)<.01,"Teleporter reset the camera")
		print(i," -> ",w.global_position," goal ",course.goals[i])
		check(w.global_position.distance_to(course.goals[i])<.18,"Sender %d failed"%i)
	w.global_position = course._zone.get_center()
	w.velocity = Vector3.ZERO
	await frames(6)
	check(full.zero_gravity and not full.doll.active,"Gravity zone should not force a fall")
	w.velocity = Vector3.UP
	await frames(15)
	check(absf(w.velocity.y-1.)<.01,"Gravity still applied in zero G")
	w.global_position = Vector3(-28.,5.25,-31.)
	w.velocity = Vector3.ZERO
	await frames(14)
	check(w.is_on_floor() and absf(w.global_position.y-5.2)<.03,"Walkway between the pendulums is missing")
	w.global_position = Vector3(-28.,5.25,-30.)
	for i in 200:
		await physics_frame
		if full.doll.active: break
	print("Pendulum ",w.global_position," fall ",full.doll.active)
	check(not full.zero_gravity and full.doll.active,"Physical hit did not activate ragdoll")
	check(mouse==Input.mouse_mode,"Mouse capture")
	lab.queue_free()
	await frames(4)
	quit(1 if failed else 0)
