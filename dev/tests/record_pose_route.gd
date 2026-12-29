extends "res://dev/tests/gasp_test.gd"

const Recorder = preload("res://dev/tests/fixtures/pose_recorder.gd")
const Routes = preload("res://dev/tests/fixtures/locomotion_routes.gd")

func test():
	for route in ["cmc","orbit","mover"]:
		await _record(route)
	check(mouse==Input.mouse_mode,"Mouse capture")
	quit(1 if failed else 0)

func _record(route: String):
	var lab = walking_level() if route=="cmc" else preload("res://scenes/demos/default_level.tscn").instantiate()
	lab.start_mover = route=="mover"
	root.add_child(lab)
	await frames(32)
	lab.set_physics_process(false)
	var cmd = lab.input_sample
	cmd.active = true
	var body = lab.get_node("FullBody")
	if route=="orbit": body.strafing = false
	var w = lab.walker
	w.position = Vector3(24.,.01,70.)
	w.traveller.orbit.reset(0.,-.18)
	w.reset_momentum()
	await frames(32)
	var origin: Vector3 = w.position
	var recorder := Recorder.new("res://.godot/"+route+"_parity.csv")
	var orbit = w.traveller.orbit
	var turns := FileAccess.open("res://dev/tests/fixtures/orbit_59.txt",FileAccess.READ)
	var count: int = {"cmc":Routes.MAIN,"orbit":900,"mover":611}[route]
	for i in count:
		var tick := Routes.FIRST+i if route!="mover" else i+1
		match route:
			"cmc":
				Routes.apply_reference(tick,cmd,body)
			"orbit":
				var row := turns.get_line().split_floats(",")
				cmd.axis = Vector2.UP
				cmd.sprint = true
				orbit.rotate_by(Vector2(angle_difference(orbit.yaw,deg_to_rad(row[0])),0.))
				lab.gear.update(1./60.,true)
			"mover":
				# Same Slate-to-simulation offset as gasp_mover_check.
				var n := i-3
				body.normal_run = n<170 or n>=340
				cmd.sprint = n>=350 and n<550
				var held := (n>=30 and n<140) or (n>=200 and n<310) or (n>=370 and n<540)
				cmd.axis = Vector2.UP if held else Vector2.ZERO
		await physics_frame
		recorder.record(tick,body,w,origin)
	print(route," recorded ",count," ticks")
	lab.queue_free()
	await frames(4)
