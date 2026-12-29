extends "res://dev/tests/gasp_test.gd"

# A second reversal can arrive before the first pivot has released its
# support. Cover several stride phases both directly and after a corner.
const Routes = preload("res://dev/tests/fixtures/locomotion_routes.gd")
const STEP := 1. / 60.
var lab
var walker
var body
var cmd
var reversals := 0
var exits := 0
var total_backwards := 0.
var peak_backwards := 0.
var peak_yaw := 0.

func _setup(wait_ticks: int) -> void:
	lab = walking_level()
	root.add_child(lab)
	await frames(32)
	lab.set_physics_process(false)
	body = lab.get_node("FullBody")
	cmd = lab.input_sample
	cmd.active = true
	walker = lab.walker
	walker.position = Vector3(24., .01, 70.)
	walker.traveller.orbit.reset(0., -.18)
	walker.reset_momentum()
	await frames(wait_ticks)

func _chain(sprinting: bool, hold: int, approach: int, corner: bool) -> void:
	await _setup(32)
	body.normal_run = true
	cmd.sprint = sprinting
	cmd.axis = Vector2.UP
	await frames(approach)
	if corner:
		cmd.axis = Vector2.LEFT if approach == 95 else Vector2.RIGHT
		await frames(hold)
	for turn in 4:
		cmd.axis = -cmd.axis
		var goal := Vector3(cmd.axis.x, 0., cmd.axis.y)
		var distance := 0.
		var accelerating := false
		for tick in hold:
			await physics_frame
			var speed: float = walker.velocity.dot(goal)
			if speed <= 0.:
				continue
			var facing := Vector3.FORWARD.rotated(Vector3.UP, body.controller.yaw)
			distance += speed * maxf(0., -facing.dot(goal)) * STEP
			if not accelerating and speed >= 2.:
				peak_yaw = maxf(peak_yaw, facing.angle_to(goal))
				exits += 1
				accelerating = true
		total_backwards += distance
		peak_backwards = maxf(peak_backwards, distance)
		reversals += 1
	lab.queue_free()
	await frames(2)

func _check_exits(corner: bool) -> void:
	reversals = 0
	exits = 0
	total_backwards = 0.
	peak_backwards = 0.
	peak_yaw = 0.
	for sprint in [true, false]:
		for hold in [24, 36, 48, 60]:
			for approach in [83, 95, 107]:
				await _chain(sprint, hold, approach, corner)
	print("Chained pivots, corner ", corner, ", count ", reversals, ", exits ", exits,
			", backwards mean/max (m) ", total_backwards / reversals, " / ", peak_backwards,
			", worst exit angle (deg) ", rad_to_deg(peak_yaw))
	check(reversals == 96 and exits >= 72, "Incomplete reversal sequence")
	check(peak_yaw < PI * .5, "Facing away from the new push at walking speed")
	check(peak_backwards < .10 and total_backwards / reversals < .025, "Excessive backward travel after a pivot")

func _check_side(mirror: bool) -> void:
	await _setup(24)
	var start_yaw := 0.
	var side := 0.
	var checked := 0
	# Three successive reversals on the steering route. The lateral
	# component shrinks on each one, reaching only millimetres per second.
	for phase in range(583):
		Routes.steering(phase, cmd, walker, mirror)
		if phase >= 475 and (phase - 475) % 36 == 0:
			var goal: Vector3 = Vector3(cmd.axis.x, 0., cmd.axis.y).rotated(Vector3.UP, walker.traveller.orbit.yaw)
			side = walker.velocity.cross(goal).y
			start_yaw = body.controller.yaw
		await physics_frame
		if phase >= 475 and (phase - 475) % 36 == 19:
			var angle := angle_difference(start_yaw, body.controller.yaw)
			check(side * angle > 0., "Turn opposed the incoming course, phase %d, mirror %s" % [phase, mirror])
			checked += 1
	check(checked == 3, "Missing a chained turn")
	lab.queue_free()
	await frames(2)

# UE 5.9 PIE reversal.pose and reversal_reference.csv, frames 539-678.
func _check_capture() -> void:
	await _setup(24)
	body.normal_run = true
	cmd.sprint = true
	cmd.axis = Vector2.UP
	await frames(82)
	cmd.axis = Vector2.DOWN
	await frames(67)
	cmd.axis = Vector2.ZERO
	cmd.sprint = false
	await frames(137)
	cmd.axis = Vector2.UP
	await frames(107)
	var source := FileAccess.open("res://dev/tests/fixtures/reversal_chain_59.txt",FileAccess.READ)
	if not source:
		check(false,"Missing UE chained reversal capture")
		lab.queue_free()
		await frames(2)
		return
	var origin: Vector3 = walker.position
	var position_error := 0.
	var velocity_error := 0.
	var yaw_error := 0.
	var clip_differences := 0
	for tick in 140:
		if tick%36==0: cmd.axis = -cmd.axis
		await physics_frame
		var row := source.get_line().split(",")
		var point: Vector3 = walker.position-origin
		position_error = maxf(position_error,Vector2(point.z,point.x).distance_to(Vector2(row[0].to_float(),row[1].to_float())))
		velocity_error = maxf(velocity_error,absf(walker.velocity.z-row[2].to_float()))
		yaw_error = maxf(yaw_error,absf(angle_difference(body.controller.yaw,deg_to_rad(row[3].to_float()))))
		clip_differences += int(body.controller.player.current.key!=row[4])
	print("UE chained reversal max position/speed/root errors ",position_error," / ",velocity_error," / ",rad_to_deg(yaw_error)," degrees, clip differences ",clip_differences)
	check(position_error < .002 and velocity_error < .002,"UE recorded chained reversal trajectory")
	check(yaw_error < deg_to_rad(10.),"UE recorded chained reversal root yaw")
	check(clip_differences <= 7,"UE recorded chained reversal clips")
	lab.queue_free()
	await frames(2)

func test() -> void:
	await _check_capture()
	await _check_side(false)
	await _check_side(true)
	await _check_exits(false)
	await _check_exits(true)
	check(mouse == Input.mouse_mode, "Mouse capture")
	quit(1 if failed else 0)
