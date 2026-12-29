extends "res://dev/tests/gasp_test.gd"

const TICK := 1. / 60.
const EXIT_SPEED := 2.
const MAX_BACKWARDS_DISTANCE := .10

func _reverse(approach_ticks: int, axis: Vector2, sprinting: bool, from_stop := false) -> void:
	var lab = walking_level()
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
	await frames(24)
	if from_stop:
		await frames(62)
		command.axis = axis
		await frames(145)
		body.normal_run = true
		await frames(115)
		command.sprint = true
		await frames(129)
		command.axis = Vector2.ZERO
		command.sprint = false
		await frames(64)
	body.normal_run = true
	command.sprint = sprinting
	command.axis = axis
	await frames(approach_ticks)
	var approach: Vector3 = walker.velocity.slide(Vector3.UP)
	var course := -approach.normalized()
	var start_yaw: float = body.controller.yaw
	var start_point: Vector3 = walker.position
	# The UE 5.9 PIE fixtures align each approach at the input reversal.
	var reference: FileAccess
	if approach_ticks in [82, 88, 111] and axis == Vector2.UP and sprinting and not from_stop:
		var suffix := "" if approach_ticks == 82 else "_%d" % approach_ticks
		reference = FileAccess.open("res://dev/tests/fixtures/reversal_sprint%s_59.txt" % suffix, FileAccess.READ)
		if not reference:
			check(false, "Missing UE sprint reversal reference for %d ticks" % approach_ticks)
			lab.queue_free()
			await frames(2)
			return
	var root_error := 0.
	var trajectory_error := 0.
	var speed_error := 0.
	var clip_differences := 0
	command.axis = -axis
	var inversion_yaw := -1.
	var exit_error := INF
	var backwards := 0.
	var used_pivot := false
	var grounded := true
	for tick in 67:
		await physics_frame
		var travel: float = walker.velocity.dot(course)
		var graph = body.controller
		var facing := Vector3.FORWARD.rotated(Vector3.UP, graph.yaw)
		used_pivot = used_pivot or graph.state == "Pivot"
		grounded = grounded and walker.is_on_floor()
		if reference:
			var row := reference.get_line().split(",")
			var position: Vector3 = walker.position-start_point
			trajectory_error = maxf(trajectory_error,Vector2(position.z,position.x).distance_to(Vector2(row[0].to_float(),row[1].to_float())))
			speed_error = maxf(speed_error,absf(walker.velocity.z-row[2].to_float()))
			root_error = maxf(root_error,absf(angle_difference(graph.yaw,deg_to_rad(row[3].to_float()))))
			clip_differences += int(graph.player.current.key!=row[4])
		if travel > 0.:
			backwards += travel * maxf(0., -facing.dot(course)) * TICK
			if inversion_yaw < 0.:
				inversion_yaw = absf(angle_difference(start_yaw, graph.yaw))
			if travel >= EXIT_SPEED and not is_finite(exit_error):
				exit_error = facing.angle_to(course)
	var name := "%s, %d ticks, %s" % ["sprint" if sprinting else "run", approach_ticks, axis]
	check(used_pivot and grounded, "Reversal did not use a grounded pivot " + name)
	if reference:
		print("UE sprint reversal ",name," max trajectory/speed/root errors ",trajectory_error," / ",speed_error," / ",rad_to_deg(root_error)," degrees, clip differences ",clip_differences)
		check(trajectory_error < .002 and speed_error < .002,"UE recorded sprint reversal trajectory")
		check(root_error < deg_to_rad(10.),"UE recorded sprint reversal root yaw")
		check(clip_differences <= 3,"UE recorded sprint reversal clip")
	else:
		check(inversion_yaw > deg_to_rad(5.), "The actor reversed before the body started to turn " + name)
		check(exit_error < deg_to_rad(65.), "Too much heading lag at walking speed after the reversal " + name)
		check(backwards < MAX_BACKWARDS_DISTANCE, "The actor traveled backwards during push-off " + name)
	print("GASP reversal ", name, " yaw at inversion/exit error ", rad_to_deg(inversion_yaw), "/",
			rad_to_deg(exit_error), " backwards travel (m) ", backwards)
	lab.queue_free()
	await frames(2)

# A camera sweep can blend a 90-degree plant into a 180-degree pivot.
# Compare the final toe to the incoming IK target on the same physics tick.
# Absolute foot speed alone would also catch the fast swing of a sprint.
func _pivot_release(approach: int, sprinting: bool, side: float) -> void:
	var lab = walking_level()
	root.add_child(lab)
	await frames(32)
	lab.set_physics_process(false)
	var walker = lab.walker
	var body = lab.get_node("FullBody")
	body.normal_run = true
	walker.position = Vector3(24.,.01,70.)
	walker.rotation.y = PI
	walker.traveller.orbit.reset(PI,-.18)
	walker.reset_momentum()
	await frames(32)
	var command = lab.input_sample
	command.active = true
	command.axis = Vector2.UP
	command.sprint = sprinting
	await frames(approach)
	var offsets := [Vector3.ZERO,Vector3.ZERO]
	var toes := [Vector3.ZERO,Vector3.ZERO]
	var correction := 0.
	var low_step := 0.
	var pivot := false
	for tick in 66:
		if tick < 24:
			walker.traveller.orbit.rotate_by(Vector2(side*PI/24.,0.))
		await physics_frame
		pivot = pivot or "_180_" in body.controller.player.current.key
		for i in 2:
			var leg = body.feet.legs[i]
			var toe: Vector3 = leg.previous_ball
			var offset: Vector3 = toe - leg.input * leg.foot_to_ball
			if tick > 0:
				correction = maxf(correction,offset.distance_to(offsets[i]))
				if maxf(toe.y,toes[i].y) < .075:
					low_step = maxf(low_step,toe.distance_to(toes[i]))
			offsets[i] = offset
			toes[i] = toe
	print("Pivot release sprint ",sprinting," peak correction change/low toe travel (m) ",correction," / ",low_step)
	check(pivot and correction < .11 and low_step < .16,"Abrupt foot release during 180-degree turn")
	lab.queue_free()
	await frames(2)

func test() -> void:
	await _pivot_release(109,false,-1.)
	await _pivot_release(114,true,1.)
	for phase in [82, 88, 93, 98, 104, 111]:
		await _reverse(phase, Vector2.UP, true)
	await _reverse(93, Vector2.RIGHT, true)
	await _reverse(93, Vector2.DOWN, true)
	await _reverse(93, Vector2.UP, false)
	await _reverse(93, Vector2.UP, true, true)
	check(mouse == Input.mouse_mode, "Mouse capture")
	quit(1 if failed else 0)
