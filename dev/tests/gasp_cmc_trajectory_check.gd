extends SceneTree

const CMC := preload("res://mechanics/character/full_body/cmc_trajectory.gd")
const DT := 1. / 60.
var _errors: Array[String] = []
var _ray_count := 0

func _initialize() -> void:
	var trajectory := CMC.new()
	if not trajectory.available():
		printerr("CMC trajectory extension must be loaded for this test")
		quit(1)
		return

	var velocity := Vector3(0., 0., -4.)
	trajectory.advance_history(DT, Vector3.ZERO, velocity, 0.)
	trajectory.predict(DT, Vector3.ZERO, velocity, Vector3(0., 0., -8.), 9.8,
		false, _flat_floor, 0., 0., true, 5., 20., 5.)
	_check(trajectory.times.size() == 46, "Blueprint initializes 30 history and 16 current/prediction samples")
	_check(trajectory.times[29] == 0., "latest history timestamp is zero")
	_check(_near(trajectory.point_at(0.).z, 4. * DT), "first history update applies CMC ground delta")
	_check(_near(trajectory.point_at(DT + .1).z, -.4), "first step uses current velocity")
	_check(_near(trajectory.point_at(DT + .2).z, -.88), "second step uses integrated acceleration")
	_check(_near(trajectory.point_at(DT + .3).z, -1.38), "third step uses max speed")
	_check(_near(trajectory.point_at(DT + .3).y, .0001), "floor hit applies Blueprint clearance")
	_check(trajectory.facing_at(.3).is_equal_approx(Vector3.FORWARD), "query heading uses character forward")
	_check(trajectory.facings[-1].is_equal_approx(Vector3.LEFT), "debug heading includes UE mesh yaw")
	_check(_ray_count == 16, "each positive sample uses the collision adapter")

	var brake := CMC.new()
	brake.advance_history(DT, Vector3.ZERO, velocity, 0.)
	brake.predict(DT, Vector3.ZERO, velocity, Vector3.ZERO, 0., false, Callable(),
		0., 0., false, 0., 20., 5.)
	_check(_near(brake.points[-1].z, -.6), "braking predicts 0.6 m without reversal")

	var reversal := CMC.new()
	reversal.advance_history(DT, Vector3.ZERO, velocity, 0.)
	reversal.predict(DT, Vector3.ZERO, velocity, Vector3.BACK * 8., 0., false, Callable(),
		0., 0., true, 5., 20., 7.)
	_check(reversal.facing_at(DT).is_equal_approx(Vector3.FORWARD), "reversal retains current mesh heading")
	_check(reversal.facing_at(DT + .05).is_normalized(), "opposite headings interpolate a unit facing")
	_check(reversal.facing_at(.50).is_equal_approx(Vector3.BACK), "reversal forecasts acceleration heading")
	_check(_near(reversal.point_at(DT + .2).z, -.32), "reversal turns velocity only after integrating position")


	var air := CMC.new()
	var point := Vector3(0., 1., 0.)
	var falling_velocity := velocity + Vector3.DOWN * 2.
	air.advance_history(DT, point, falling_velocity, 0.)
	air.predict(DT, point, falling_velocity, Vector3.ZERO, 9.8, true, _flat_floor,
		0., 0., false, 0., 20., 5.)
	var height := air.point_at(0.).y - .0001
	var expected_time := (-2. + sqrt(4. + 2. * 9.8 * height)) / 9.8
	_check(_near(air.time_to_land, expected_time), "first floor collision computes analytic time to land")
	_check(_near(air.land_speed, -2. - 9.8 * expected_time), "collision computes impact speed")
	_check(_near(air.points[-1].y, .0001), "subsequent samples project along the floor")
	_check(_near(air.points[-1].z, -6.), "falling prediction preserves lateral inertia")

	print("CMC sample count ", trajectory.times.size(), " | braking distance ", -brake.points[-1].z,
		" m | time to land ", air.time_to_land, " s | land speed ", air.land_speed, " m/s")
	for error in _errors:
		printerr(error)
	quit(0 if _errors.is_empty() else 1)

func _flat_floor(start: Vector3, end: Vector3) -> float:
	_ray_count += 1
	return 0. if start.y >= 0. and end.y <= 0. else -INF

func _near(a: float, b: float) -> bool:
	return absf(a - b) < .00002

func _check(condition: bool, label: String) -> void:
	if not condition:
		_errors.append(label)
