extends SceneTree

const Mover = preload("res://mechanics/character/full_body/mover.gd")
const STEP := 1. / 60.
const FORWARD := Vector3.FORWARD
var failures := 0

func _initialize() -> void:
	check_ground()
	check_transitions()
	check_falling_and_slide()
	check_landing_brake()
	compare_reference("res://dev/tests/fixtures/mover_59.txt")
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--mover-reference="):
			compare_reference(argument.trim_prefix("--mover-reference="))
	if failures == 0:
		print("GASP Mover checks passed")
	quit(0 if failures == 0 else 1)

func check_ground() -> void:
	var mover := Mover.new()
	var independent := Mover.new()
	var diagonal := FORWARD.rotated(Vector3.UP, deg_to_rad(55.))
	check(mover.can_sprint(diagonal, FORWARD, true), "Default Mover strafe alignment should allow 55° input")
	check(not mover.can_sprint(Vector3.RIGHT, FORWARD, true), "Default Mover strafe alignment should reject lateral sprint")
	var velocity := mover.advance(Vector3.ZERO, FORWARD, mover.run, STEP)
	check(velocity.length() > .005 and velocity.length() < .007, "Expected the SmoothWalking spring response after one step")
	var twin := independent.advance(Vector3.ZERO, FORWARD, independent.run, STEP)
	var fixed_forecast := mover.forecast(velocity, FORWARD * mover.run, [.10])
	var traveled := Vector3.ZERO
	for frame in 6:
		velocity = mover.advance(velocity, FORWARD, mover.run, STEP)
		twin = independent.advance(twin, FORWARD, independent.run, STEP)
		check(velocity.is_equal_approx(twin), "A forecast modified live walking state")
		traveled += velocity * STEP
	check(traveled.is_equal_approx(fixed_forecast[0]), "Forecast diverged from the walking spring")
	for frame in 150:
		velocity = mover.advance(velocity, FORWARD, mover.run, STEP)
	check(near(velocity.length(), 3.75), "Run cap did not settle to 3.75 m/s")
	for frame in 150:
		velocity = mover.advance(velocity, FORWARD, mover.sprint, STEP)
	check(near(velocity.length(), 5.85), "Sprint cap did not settle to 5.85 m/s")
	var switched := mover.advance(velocity, FORWARD, mover.walk, STEP)
	check(switched.length() > 5.75 and switched.length() < 5.85, "A gait change should slow down through the spring")
	for frame in 150:
		velocity = mover.advance(velocity, Vector3.ZERO, mover.walk, STEP)
	check(velocity.is_zero_approx(), "Mover failed to stop")
	var yaw := mover.advance_facing(0., PI / 2., 3.75, STEP)
	check(yaw > 0. and yaw < deg_to_rad(3.), "Ground facing jumped instead of smoothing")
	check(near(mover.advance_facing(0., PI / 2., 3.75, STEP, true, true), deg_to_rad(5.)), "Air yaw rate is not capped at 300°/s")

func check_transitions() -> void:
	var mover := Mover.new()
	var sprinting := FORWARD * mover.sprint
	var slowdown := mover.advance(sprinting, FORWARD, mover.walk, STEP)
	mover.reset_motion(sprinting)
	var released := mover.advance(sprinting, Vector3.ZERO, mover.walk, STEP)
	var downshift_drop := sprinting.length() - slowdown.length()
	var coast_drop := sprinting.length() - released.length()
	check(near(downshift_drop / coast_drop, .3), "Gait change and release must use 3 and 10 m/s² respectively")
	var yaw := mover.advance_facing(0., PI / 2., mover.run, STEP, true, true)
	var opposite := yaw - deg_to_rad(160.)
	check(mover.advance_facing(yaw, opposite, mover.run, STEP) < yaw, "Reversal carried stale air yaw past landing")
	mover.reset_motion()
	var fixed := mover.advance_facing(yaw, opposite, mover.run, STEP)
	mover.reset_motion()
	var rotating := mover.advance_facing(yaw, opposite, mover.run, STEP, true, false, false, -PI)
	check(rotating < fixed, "Hard turn ignored controller rotation")
	mover.reset_motion()
	var velocity := sprinting
	for frame in 100:
		velocity = mover.advance(velocity, -FORWARD, mover.sprint, STEP)
		check(velocity.length() <= mover.sprint + .001, "Reversal exceeded sprint speed")
	check(velocity.dot(-FORWARD) > mover.run, "Reversal failed to accelerate in the opposite direction")

func check_falling_and_slide() -> void:
	var mover := Mover.new()
	var air := mover.advance(Vector3.ZERO, FORWARD, mover.run, STEP, true)
	check(near(air.length(), 2.5 * STEP), "Expected 50% of the sample pawn air acceleration")
	air = mover.advance(FORWARD * 5., Vector3.ZERO, mover.run, STEP, true)
	check(near(air.length(), 5.), "Expected zero ordinary falling deceleration without input")
	check(near(mover.advance_vertical(-20., STEP), -20.), "Expected 20 m/s terminal falling speed")
	check(not mover.slide_may_start(3.8) and mover.slide_may_start(3.81), "Slide entry threshold differs from Blueprint")
	check(mover.slide_should_end(2.) and not mover.slide_should_end(2.01), "Slide exit threshold differs from Blueprint")
	var start := FORWARD * 5.
	var boost := mover.move_slide(start, FORWARD, STEP, .10, Vector3.UP)
	var flat := mover.move_slide(start, FORWARD, STEP, .25, Vector3.UP)
	var downhill := mover.move_slide(start, FORWARD, STEP, .25, Vector3(0., 1., -1.).normalized())
	var uphill := mover.move_slide(start, FORWARD, STEP, .25, Vector3(0., 1., 1.).normalized())
	check(near(boost.length(), 5. + 20. * STEP), "Expected initial slide boost acceleration")
	check(near(flat.length(), 5. - 5. * STEP), "Expected flat-ground slide deceleration")
	check(near(downhill.length(), 5. + 3. * STEP), "Expected downhill speed allowance and gentle acceleration")
	check(near(uphill.length(), 5. - 20. * STEP), "Expected uphill slide deceleration")

func check_landing_brake() -> void:
	var mover := Mover.new()
	check(near(mover.crouch, 1.65), "Crouch cap differs from BP_MovementMode_Walking")
	# Release several ticks after touching down. JustLanded stays set for 200 ms.
	for held_frames in [0, 6, 12, 18]:
		var speed := mover.advance(FORWARD * mover.run, Vector3.ZERO, mover.run, STEP, true)
		for i in held_frames:
			speed = mover.advance(speed, FORWARD, mover.run, STEP)
		var prediction := mover.forecast(speed, Vector3.ZERO, [STEP, 6. * STEP], mover.run)
		var traveled := Vector3.ZERO
		for i in 6:
			speed = mover.advance(speed, Vector3.ZERO, mover.run, STEP)
			traveled += speed * STEP
			if i == 0:
				check(traveled.is_equal_approx(prediction[0]), "Landing forecast lost the first step")
				var expected := 3.60 if held_frames < 12 else 3.7425
				check(absf(speed.length() - expected) < .003, "Unexpected landing brake after %d ticks" % held_frames)
		check(traveled.is_equal_approx(prediction[1]), "Landing forecast changed the brake duration")
		mover.reset_motion()

func compare_reference(path: String) -> void:
	var file := FileAccess.open(path, FileAccess.READ)
	if not file:
		check(false, "Missing Mover reference CSV at " + path)
		return
	var mover := Mover.new()
	var fixed := Mover.new()
	var position := 0.
	var fixed_position := 0.
	var speed := Vector3.ZERO
	var fixed_speed := Vector3.ZERO
	var measured_start := 0.
	var maximum_error := 0.
	var squared_error := 0.
	var maximum_speed_error := 0.
	var fixed_max := 0.
	var fixed_squared := 0.
	var count := 0
	while file.get_position() < file.get_length():
		var sample := file.get_csv_line()
		if sample.size() != 8 or sample[0] != "SandboxCharacter_Mover_C" or int(sample[1]) != count:
			check(false, "Invalid UE 5.9 Mover reference at tick %d" % count)
			return
		var n := count
		var measured := float(sample[5]) * .01
		if count == 0:
			measured_start = measured
		# gasp_mover_reference.py queues key events in Slate after the world tick.
		# This PIE capture sees each change three samples later. Network Prediction
		# uses integer milliseconds, with 50 ms shared between three ticks.
		var command_tick := n - 3
		var dt := .016 if n % 3 == 1 else .017
		var gait := mover.walk if command_tick >= 170 and command_tick < 340 else mover.run
		if command_tick >= 350 and command_tick < 550:
			gait = mover.sprint
		var held := ((command_tick >= 30 and command_tick < 140)
			or (command_tick >= 200 and command_tick < 310)
			or (command_tick >= 370 and command_tick < 540))
		var direction := FORWARD if held else Vector3.ZERO
		speed = mover.advance(speed, direction, gait, dt)
		position += speed.dot(FORWARD) * dt
		var error := absf(position - (measured - measured_start))
		maximum_error = maxf(maximum_error, error)
		squared_error += error * error
		maximum_speed_error = maxf(maximum_speed_error, absf(speed.dot(FORWARD) - float(sample[2]) * .01))
		# Also replay at the actual fixed Godot physics step.
		fixed_speed = fixed.advance(fixed_speed, direction, gait, STEP)
		fixed_position += fixed_speed.dot(FORWARD) * STEP
		var fixed_error := absf(fixed_position - (measured - measured_start))
		fixed_max = maxf(fixed_max, fixed_error)
		fixed_squared += fixed_error * fixed_error
		count += 1
	var rms := sqrt(squared_error / maxf(count, 1.))
	var fixed_rms := sqrt(fixed_squared / maxf(count, 1.))
	print("UE 5.9 Mover straight route: ", count, " ticks; position max / RMS (m): ", maximum_error, " / ", rms, ", speed max (m/s): ", maximum_speed_error)
	print("Godot 60 Hz straight route: position max / RMS (m): ", fixed_max, " / ", fixed_rms)
	check(count == 611, "Incomplete UE 5.9 Mover recording")
	check(maximum_error < .0001 and rms < .00005 and maximum_speed_error < .0001, "Mover diverged from the UE 5.9 simulation")
	check(fixed_max < .015 and fixed_rms < .010, "Fixed 60 Hz Mover motion diverged from UE 5.9")

func near(value: float, expected: float) -> bool:
	return absf(value - expected) < .001

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)
