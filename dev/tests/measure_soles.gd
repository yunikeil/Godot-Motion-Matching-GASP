extends "res://dev/tests/gasp_test.gd"
## Optional descriptive measurement, run at 60 fixed ticks per second.
## Near-ground motion includes the takeoff and landing part of the swing.
const OFFSETS := [0,5,10,15,20,25]

func sample(foot, leg, previous: Dictionary, distances: Array[float], collect: bool) -> Dictionary:
	var current := {}
	if not leg.on_surface: return current
	var ankle: Transform3D = foot._world(leg.ankle)
	var toe: Transform3D = foot._world(leg.ball)
	var common: Array[float] = []
	for j in leg.sole_ankle.size():
		var vertex: Vector3 = ankle.origin + ankle.basis*leg.sole_ankle[j] + toe.basis*leg.sole_toe[j] \
				+ (toe.origin-ankle.origin)*leg.sole_toe_weights[j]
		if absf(leg.surface.distance_to(vertex)) >= .012: continue
		current[j] = vertex
		if collect and previous.has(j):
			var travel: Vector3 = vertex-previous[j]
			common.append(travel.slide(Vector3.UP).length()*100.)
	if common.size()>=8:
		common.sort()
		distances.append(common[common.size()/2])
	return current

func test():
	var lab = walking_level()
	root.add_child(lab)
	await frames(32)
	lab.set_physics_process(false)
	var cmd = lab.input_sample
	cmd.active = true
	var body = lab.get_node("FullBody")
	var w = lab.walker
	var orbit = w.traveller.orbit
	body.normal_run = true
	if not body.feet._soles_calibrated: body.feet._calibrate_soles()
	var routes := ["left90","right90","panLeft90","panRight90","panLeft180","panRight180"]
	if "--stops" in OS.get_cmdline_user_args():
		routes = ["straight","right90","panLeft90","reverse","panLeft180","stop"]
	for route in routes:
		var distances: Array[float] = []
		for offset in OFFSETS:
			w.position = Vector3(24.,.01,70.)
			w.rotation.y = 0.
			w.velocity = Vector3.ZERO
			w.reset_momentum()
			orbit.reset(0.,-.18)
			cmd.axis = Vector2.ZERO
			cmd.sprint = false
			await frames(70)
			cmd.axis = Vector2.UP
			cmd.sprint = true
			await frames(90+offset)
			check(w.velocity.length()>6.8,"Short approach")
			var previous := [{},{}]
			for i in 66:
				if i==6:
					match route:
						"left90": cmd.axis = Vector2.LEFT
						"right90": cmd.axis = Vector2.RIGHT
						"reverse": cmd.axis = Vector2.DOWN
						"stop": cmd.axis = Vector2.ZERO
				if i>=6 and i<18 and route.begins_with("pan"):
					var arc := 90. if route.ends_with("90") else 180.
					orbit.rotate_by(Vector2(deg_to_rad(arc)/12.*(1. if "Left" in route else -1.),0.))
				await physics_frame
				for side in 2:
					previous[side] = sample(body.feet,body.feet.legs[side],previous[side],distances,i>=6)
		check(not distances.is_empty(),"No ground samples")
		if distances.is_empty(): continue
		distances.sort()
		print("%s n %d cm per tick p90 %.2f max %.2f" % [route,distances.size(),
				distances[int(.90*(distances.size()-1))],distances.back()])
	check(Input.mouse_mode==mouse,"Mouse capture")
	lab.queue_free()
	await frames(4)
	quit(1 if failed else 0)
