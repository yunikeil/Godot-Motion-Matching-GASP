extends "res://dev/tests/gasp_test.gd"

const Mover = preload("res://mechanics/character/full_body/mover.gd")
const Trajectory = preload("res://mechanics/character/full_body/mover_trajectory.gd")
const DT := 1. / 60.

func test():
	check(ClassDB.class_exists(Trajectory.KERNEL), "Build the UE 5.9 trajectory extension")
	if failed:
		quit(1)
		return
	var mover := Mover.new()
	var forward_speed := Vector3.FORWARD * mover.run
	mover.reset_motion(forward_speed)
	for tick in 60:
		var point := forward_speed * (tick * DT)
		mover.update_trajectory(DT, point, 0., forward_speed, Vector3.FORWARD,
				mover.run, false, -1., Vector3.UP)
	var route := mover.trajectory_snapshot()
	var current := Trajectory.HISTORY_COUNT
	check(route.times.size() == 31, "Expected 15 history, one current and 15 prediction samples")
	if failed:
		quit(1)
		return
	# UE 5.9 PIE, steady run at actor yaw 0: mesh yaw -90°, 3.75 m/s.
	check(route.facings[current].distance_to(Vector3.LEFT) < .00001, "Expected mesh facing")
	check(absf(route.times[current] - DT) < .00001, "Current is one frame ahead of time zero")
	check(absf(route.times[current - 1] - route.times[current - 2] - 3. * DT) < .00001,
			"History interval is three frames at the 60 Hz update rate")
	var walking_error: float = absf(route.points[current].distance_to(route.points[current + 15])
			- 5.62498259)
	check(walking_error < .00003, "Steady run prediction diverged from UE capture")
	# UE 5.9 PIE, tick 202 of running jump: use capture's current state.
	var velocity := Vector3(0., 4.18659996, -3.74989410)
	mover.update_trajectory(DT, Vector3.ZERO, 0., velocity, Vector3.FORWARD,
			mover.run, true, -1., Vector3.UP)
	route = mover.trajectory_snapshot()
	var jump_error: float = absf(route.points[current + 1].y - .36149329)
	check(jump_error < .00001, "Jump prediction diverged from UE capture")
	var jump_horizontal_error: float = absf(route.points[current + 15].z + 5.62484145)
	check(jump_horizontal_error < .00003, "W-held running jump lost UE takeoff speed")
	var launch_vy := mover.advance_vertical(mover.jump_speed, .017)
	check(absf(launch_vy - 4.83339999) < .00001 and absf(launch_vy * .017 - .08216781) < .00001,
			"UE launch integration uses the proposed end-of-step velocity")

	# Brackets must come from the simulation timestamps rather than frame indices.
	var data := PackedFloat64Array()
	data.resize(16)
	var raw := PackedFloat64Array([0., 0., 0., 0., 0., 0., 0., 1.,
			50., 5., 0., 0., 0., 0., 0., 1., 150., 25., 0., 0., 0., 0., 0., 1.])
	var result: PackedFloat64Array = ClassDB.class_call_static(Trajectory.KERNEL, &"mover_resample",
			data, raw, PackedFloat64Array([0., 1., .033, .1, 1.]))
	check(result.size() == 16 and is_equal_approx(result[9], 15.), "Nonuniform Mover brackets")
	print("UE 5.9 trajectory absolute error (m), 1.5 s run ", walking_error,
			", .1 s running jump height ", jump_error, ", 1.5 s running jump advance ", jump_horizontal_error)
	quit(1 if failed else 0)
