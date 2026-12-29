extends "res://dev/tests/gasp_test.gd"
# Run with --no-mouse-capture. Set GASP_TRAJECTORY_OUTPUT to save trace and rendered PNGs.

const Traversal = preload("res://mechanics/character/full_body/traversal.gd")

const ROUTES := [
	{"name": "Hurdle", "edge": Vector3(-24., 0., -32.), "near": .86, "distance": 3.6},
	{"name": "Climb", "edge": Vector3(-16., 0., -32.), "near": .86, "distance": 3.6},
	{"name": "Vault", "edge": Vector3(-16., 2.5, -47.8), "near": .86, "distance": 3.6},
	{"name": "Climb", "label": "Angled climb", "edge": Vector3(-16., 0., -32.), "near": .88, "yaw": .25},
	{"name": "Catch", "edge": Vector3(7., 3.2, -40.2), "near": 4.52, "distance": 7.},
]
var output := OS.get_environment("GASP_TRAJECTORY_OUTPUT")

func test():
	if not output.is_empty():
		DirAccess.make_dir_recursive_absolute(output)
	for mode in ["Mover", "CMC"]:
		var lab = preload("res://scenes/demos/default_level.tscn").instantiate()
		lab.start_mover = mode == "Mover"
		root.add_child(lab)
		await frames(32)
		lab.set_physics_process(false)
		lab.input_sample.active = true
		if not output.is_empty():
			for child in lab.get_children():
				if child is CanvasLayer:
					child.hide()
		check(lab._preview == null, mode + " allocated geometry before P")
		await tap(KEY_P)
		check(lab._preview != null, mode + " did not enable P overlay")
		var results := {}
		for route in ROUTES:
			results[route.get("label", route.name)] = await _traverse(lab, mode, route)
		await _check_stationary_clearance(lab, mode)
		await tap(KEY_P)
		check(lab._preview == null, mode + " did not release P overlay")
		if not output.is_empty():
			var file := FileAccess.open(output.path_join(mode.to_lower() + "-godot59-traversal.json"), FileAccess.WRITE)
			check(file != null, mode + " could not write trace")
			if file:
				file.store_string(JSON.stringify(results))
		lab.queue_free()
		await frames(4)
	check(mouse == Input.mouse_mode, "Mouse capture")
	quit(1 if failed else 0)

func _traverse(lab, mode: String, route: Dictionary) -> Dictionary:
	var body = lab.get_node("FullBody")
	var action = body.traversal
	var walker = lab.walker
	var command = lab.input_sample
	var edge: Vector3 = route.edge
	var label: String = route.get("label", route.name)
	var tag := mode + " " + label
	var angle: float = route.get("yaw", 0.)
	var late_toggle := angle != 0.
	if late_toggle:
		await tap(KEY_P)
		check(lab._preview == null, tag + " did not start with the overlay disabled")
	command.axis = Vector2.ZERO
	command.jump = false
	command.jump_held = false
	walker.global_position = edge + Vector3(0., .01, route.get("distance", 2.1))
	walker.rotation.y = angle
	walker.traveller.orbit.reset(angle, -.18)
	walker.velocity = Vector3.ZERO
	walker.reset_momentum()
	body.reset_motor()
	var positions := PackedVector3Array()
	for tick in 36:
		await physics_frame
		positions.append(walker.global_position)
	if not late_toggle and route.name != "Catch":
		var far := _snapshot(lab.prediction_source.call())
		var locomotion: Dictionary = body.motor.trajectory_snapshot() if mode == "Mover" else body.controller.search.trajectory_snapshot()
		check(not far.is_empty() and far == _snapshot(locomotion), tag + " predicted traversal while out of range")
	var previews_action: bool = not late_toggle and route.name != "Catch"
	var live_probe := Traversal.new(action.bank) if previews_action else null
	var first_eligible := -1
	var eligible_distance := 0.
	var early_tick := -1
	var early_distance := 0.
	var early := {}
	command.axis = Vector2.UP
	for tick in 100:
		if live_probe:
			var distance: float = walker.global_position.z - edge.z
			# This is the live action gate used on the next physics step when Space is pressed.
			if first_eligible < 0 and live_probe._find_action(walker, body.controller) and live_probe._has_warp_data():
				first_eligible = tick
				eligible_distance = distance
			if first_eligible < 0 and early_tick < 0:
				var candidate := _snapshot(lab.prediction_source.call())
				if not candidate.get("traversal_preview", "").is_empty():
					early_tick = tick
					early_distance = distance
					early = candidate
					var locomotion: Dictionary = body.motor.trajectory_snapshot() if mode == "Mover" else body.controller.search.trajectory_snapshot()
					_check_early_prefix(tag, early, locomotion, edge, walker.global_position)
					if mode == "Mover" and route.name == "Vault":
						_check_early_vault_display(tag, early, lab.trajectory_display_source.call(), edge)
					check(not action.active and not command.jump and not command.jump_held,
						tag + " started the early forecast without Space")
					if not output.is_empty() and DisplayServer.get_name() != "headless":
						await _capture_approach(lab, edge, mode, label.to_snake_case() + "-early-before-space")
		if walker.global_position.z - edge.z < route.near:
			break
		await physics_frame
		positions.append(walker.global_position)
	if previews_action:
		check(first_eligible >= 0, tag + " never reached the live traversal gate during the approach")
		check(early_tick >= 0 and early_tick + 2 < first_eligible and early_distance > eligible_distance + .15,
			"%s preview appeared at %.3f m (tick %d), live Space eligible at %.3f m (tick %d)"
			% [tag, early_distance, early_tick, eligible_distance, first_eligible])
		print("%s preview lead %.3f m / %d physics ticks (%.3f m vs %.3f m)"
			% [tag, early_distance - eligible_distance, first_eligible - early_tick, early_distance, eligible_distance])
	var approach_position: Vector3 = walker.global_position
	var approaches := _snapshot(lab.prediction_source.call())
	if previews_action:
		check(not action.active and not command.jump and not command.jump_held,
			tag + " started traversal without Space")
		check(walker.global_position.is_equal_approx(approach_position), tag + " preview moved the character")
		lab._prediction()
		check(lab._preview != null and lab._preview.visible and lab._preview.mesh.get_surface_count() == 1,
			tag + " P lost geometry before Space")
		if not output.is_empty() and DisplayServer.get_name() != "headless":
			await _capture_approach(lab, edge, mode, label.to_snake_case() + "-before-space")
	command.jump = true
	command.jump_held = true
	var approach_ticks := positions.size()
	var was_airborne := false
	var yaws := PackedFloat32Array()
	var predictions: Array[Dictionary] = []
	var first_traversal_frame := -1
	var exit_frame := -1
	var clip := ""
	var camera: Camera3D
	for tick in 215:
		await physics_frame
		command.jump = false
		command.jump_held = route.name == "Catch" and first_traversal_frame < 0
		positions.append(walker.global_position)
		yaws.append(walker.global_rotation.y)
		if action.active:
			if first_traversal_frame < 0:
				first_traversal_frame = tick
				clip = body.controller.player.current.key
			var elapsed := tick - first_traversal_frame
			if late_toggle and elapsed == 3:
				press(KEY_P, true)
			if late_toggle and elapsed == 4:
				press(KEY_P, false)
			if not late_toggle or elapsed >= 4:
				lab._prediction()
				check(lab._preview != null and lab._preview.visible and lab._preview.mesh.get_surface_count() == 1,
					tag + " P lost geometry while traversing")
		elif first_traversal_frame >= 0 and exit_frame < 0:
			exit_frame = tick
		elif first_traversal_frame < 0 and not walker.is_on_floor():
			was_airborne = true
		var active_tick := tick - first_traversal_frame
		if first_traversal_frame >= 0 and (active_tick == 0 or active_tick == 6 or (exit_frame >= 0 and tick in [exit_frame, exit_frame + 3])):
			var prediction := _snapshot(lab.prediction_source.call())
			predictions.append({"tick": tick, "active": action.active, "position": walker.global_position, "prediction": prediction})
			if active_tick == 6 and not output.is_empty() and DisplayServer.get_name() != "headless":
				camera = _camera(lab, edge)
				RenderingServer.frame_post_draw.connect(_save_view.bind(mode, label.to_snake_case()), CONNECT_ONE_SHOT)
		if exit_frame >= 0 and tick >= exit_frame + 8:
			break
	if camera:
		camera.queue_free()
		walker.traveller.follow_actor()
	check(first_traversal_frame >= 0 and clip.begins_with(route.name), tag + " started " + clip)
	check(exit_frame > first_traversal_frame, tag + " did not exit traversal")
	check(not approaches.is_empty(), tag + " missing approach data")
	if late_toggle:
		check(approaches.get("traversal_preview", "").is_empty(), tag + " predicted traversal while P was off")
	if previews_action and first_traversal_frame >= 0 and not approaches.is_empty():
		check(approaches.get("traversal_preview", "") == clip, tag + " preview picked a different clip than Space")
		_check_approach(tag, approaches, edge, approach_position, positions, approach_ticks, first_traversal_frame, exit_frame)
	if route.name == "Catch":
		check(was_airborne, tag + " did not jump before catching the ledge")
	if late_toggle and not approaches.is_empty() and not predictions.is_empty():
		var entry: Dictionary = predictions[0].prediction
		if not entry.is_empty():
			var before: Vector3 = approaches.facings[approaches.times.bsearch(.0001)]
			var index: int = entry.times.bsearch(.39)
			var after: Vector3 = entry.facings[index]
			var after_tick := first_traversal_frame + roundi((entry.times[index] - entry.times[entry.times.bsearch(.0001)]) * Engine.physics_ticks_per_second)
			check(before.angle_to(after) > .09, tag + " did not predict reorientation toward the obstacle")
			check(after.angle_to(Vector3.LEFT) < .03, tag + " forecast did not align with the ledge")
			if after_tick < exit_frame:
				var actual := Vector3.FORWARD.rotated(Vector3.UP, yaws[after_tick] + PI * .5)
				check(after.angle_to(actual) < .06, tag + " predicted facing missed the obstacle alignment")
	var compared := 0
	var max_error := 0.
	var history_error := 0.
	for row in predictions:
		var data: Dictionary = row.prediction
		var points: PackedVector3Array = data.get("points", PackedVector3Array())
		var times: PackedFloat32Array = data.get("times", PackedFloat32Array())
		var facings: PackedVector3Array = data.get("facings", PackedVector3Array())
		check(points.size() > 5 and points.size() == times.size() and points.size() == facings.size(),
			tag + " missing aligned trajectory samples at tick " + str(row.tick))
		if points.size() <= 5 or points.size() != times.size() or points.size() != facings.size():
			continue
		var now := times.bsearch(.0001)
		check(now > 0 and now < times.size(), tag + " lacks history or future")
		if now <= 0 or now >= times.size():
			continue
		check(points[now].distance_to(row.position) < .24, tag + " trajectory jumped away from the character")
		for index in points.size():
			if index > 0:
				check(times[index] > times[index - 1], tag + " sample time did not advance")
			check(is_equal_approx(facings[index].length(), 1.), tag + " facing is not a unit vector")
			# In the UE sample clock, t = dt is the current pose and t = 0 is the prior tick.
			var target := approach_ticks + int(row.tick) + roundi((times[index] - times[now]) * Engine.physics_ticks_per_second)
			if times[index] <= 0. and target >= 1:
				var residual := points[index].distance_to(positions[target])
				history_error = maxf(history_error, residual)
				check(residual < .20, "%s t=%.3f missed history by %.3f m" % [tag, times[index], residual])
			if not row.active or times[index] < .05 or times[index] > 1.52:
				continue
			if target >= approach_ticks + exit_frame:
				continue
			var error := points[index].distance_to(positions[target])
			max_error = maxf(max_error, error)
			compared += 1
			check(error < .20, "%s t=%.3f missed live warp by %.3f m" % [tag, times[index], error])
		if row.active:
			check(points[-1].z < edge.z, tag + " prediction did not cross the obstacle")
		else:
			var oldest_recent := times.bsearch(-.28)
			var matched := false
			for i in range(oldest_recent, now):
				for sample_tick in range(maxi(first_traversal_frame, int(row.tick) - 18), exit_frame):
					if points[i].distance_to(positions[approach_ticks + sample_tick]) < .12:
						matched = true
						break
			check(matched, tag + " lost actual traversal history at exit")
	check(compared > 1, tag + " did not compare enough predictions with live warp")
	print("%s %s, %d future comparisons, future residual %.3f m, history residual %.3f m" % [tag, clip, compared, max_error, history_error])
	var rows := []
	for prediction in predictions:
		rows.append({"tick": prediction.tick, "active": prediction.active, "samples": _pack(prediction.prediction)})
	var actual := []
	for position in positions.slice(approach_ticks):
		actual.append([position.x, position.y, position.z])
	return {"clip": clip, "start": first_traversal_frame, "exit": exit_frame, "actual": actual,
		"approach": _pack(approaches), "predictions": rows,
		"early": {"samples": _pack(early), "tick": early_tick, "distance": early_distance,
			"launch_time": early.get("traversal_start_time", 0.),
			"live_eligible_tick": first_eligible, "live_eligible_distance": eligible_distance}}

func _check_early_prefix(tag: String, data: Dictionary, locomotion: Dictionary, edge: Vector3,
		origin: Vector3) -> void:
	var times: PackedFloat32Array = data.times
	var now := times.bsearch(.0001)
	if now >= times.size() or data.points.size() != times.size() or data.facings.size() != times.size():
		check(false, tag + " early forecast lacks aligned trajectory samples")
		return
	var launch_time: float = data.traversal_start_time
	check(launch_time > times[now] and launch_time <= times[now] + .501,
		tag + " early forecast launch time was outside its horizon")
	check(data.points[now].distance_to(origin) < .24, tag + " early forecast detached from the character")
	check(data.points[-1].z < edge.z or (data.points[-1].z < edge.z + .5 and data.points[-1].y > origin.y + 1.),
		tag + " early forecast did not traverse the obstacle")
	var compared := 0
	for index in range(now, times.bsearch(launch_time + .0001)):
		var baseline: int = locomotion.times.bsearch(times[index] - .0001)
		check(baseline < locomotion.times.size()
			and absf(locomotion.times[baseline] - times[index]) < .0001
			and locomotion.points[baseline].is_equal_approx(data.points[index])
			and locomotion.facings[baseline].is_equal_approx(data.facings[index]),
			tag + " early forecast replaced a pre-launch locomotion sample")
		compared += 1
	check(compared > 1, tag + " early forecast lacked future locomotion before launch")

func _check_early_vault_display(tag: String, raw: Dictionary, display: Dictionary, edge: Vector3) -> void:
	var points: PackedVector3Array = raw.points
	var displayed: PackedVector3Array = display.get("points", PackedVector3Array())
	var times: PackedFloat32Array = raw.times
	check(displayed.size() == points.size() and display.get("times") == times
		and display.get("facings") == raw.facings, tag + " display changed its early Vault sampling")
	if displayed.size() != points.size():
		return
	var launch := times.bsearch(raw.traversal_start_time + .0001)
	check(launch < points.size(), tag + " display lacked its early Vault warp")
	var peak := -INF
	for index in points.size():
		var before := points[index]
		var after := displayed[index]
		check(is_equal_approx(before.x, after.x) and is_equal_approx(before.z, after.z),
			tag + " display changed its early Vault horizontal path")
		if times[index] <= 0.:
			check(after == before, tag + " display moved recorded approach history")
		elif index >= launch:
			peak = maxf(peak, before.y)
			check(after.y + .0001 >= before.y, tag + " display flattened the early Vault arc")
	check(peak > edge.y + .1, tag + " early Vault arc never rose above the platform")

func _capture_approach(lab, edge: Vector3, mode: String, label: String) -> void:
	lab._prediction()
	var camera := _camera(lab, edge)
	if label.ends_with("-early-before-space"):
		camera.fov = 54.
		camera.look_at_from_position(edge + Vector3(7., 3.4, 3.2), edge + Vector3(0., .65, .15))
	paused = true
	RenderingServer.frame_post_draw.connect(_save_view.bind(mode, label), CONNECT_ONE_SHOT)
	await process_frame
	await physics_frame
	paused = false
	camera.queue_free()
	lab.walker.traveller.follow_actor()

func _check_stationary_clearance(lab, mode: String) -> void:
	var body = lab.get_node("FullBody")
	var walker = lab.walker
	lab.input_sample.axis = Vector2.ZERO
	walker.global_position = Vector3(-22., .01, -31.34)
	walker.rotation.y = 0.
	walker.traveller.orbit.reset(0., -.18)
	walker.velocity = Vector3.ZERO
	walker.reset_momentum()
	body.reset_motor()
	await frames(36)
	var clear: Dictionary = lab.prediction_source.call()
	check(walker.is_on_floor() and walker.velocity.is_zero_approx(), mode + " clearance test was not stationary")
	check(clear.get("traversal_preview", "").begins_with("Mantle"), mode + " missing a stationary mantle preview")
	check(not body.traversal.active, mode + " stationary mantle preview started traversal")

	var obstacle := StaticBody3D.new()
	var ceiling := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2., .15, 1.)
	ceiling.shape = box
	obstacle.add_child(ceiling)
	lab.add_child(obstacle)
	obstacle.position = Vector3(-22., 2.31, -32.6)
	await frames(8)
	var blocked: Dictionary = lab.prediction_source.call()
	var locomotion: Dictionary = body.motor.trajectory_snapshot() if mode == "Mover" else body.controller.search.trajectory_snapshot()
	check(not blocked.is_empty() and _snapshot(blocked) == _snapshot(locomotion),
		mode + " preview tried to mantle into a low ceiling")
	obstacle.queue_free()

func _check_approach(tag: String, data: Dictionary, edge: Vector3, origin: Vector3,
		positions: PackedVector3Array, approach_ticks: int, start_frame: int, exit_frame: int) -> void:
	var times: PackedFloat32Array = data.times
	var points: PackedVector3Array = data.points
	var now := times.bsearch(.0001)
	check(now > 0 and now < times.size() and points.size() == times.size() and data.facings.size() == times.size(),
		tag + " missing aligned approach samples")
	if now <= 0 or now >= times.size() or points.size() != times.size():
		return
	check(points[now].distance_to(origin) < .24, tag + " preview is detached from the approach")
	check(points[-1].z < edge.z, tag + " preview did not cross the obstacle")
	var compared := 0
	var max_error := 0.
	for i in range(now + 1, times.size()):
		# The approach snapshot is one physics step before the first traversal pose.
		var tick := start_frame - 1 + roundi((times[i] - times[now]) * Engine.physics_ticks_per_second)
		if tick >= exit_frame:
			break
		var error := points[i].distance_to(positions[approach_ticks + tick])
		max_error = maxf(max_error, error)
		compared += 1
		check(error < .20, "%s before Space t=%.3f missed live warp by %.3f m" % [tag, times[i], error])
	check(compared > 1, tag + " did not compare enough pre-Space predictions with live warp")
	print("%s before Space, %d future comparisons, residual %.3f m" % [tag, compared, max_error])

func _pack(data: Dictionary) -> Array:
	var packed := []
	var times: PackedFloat32Array = data.get("times", PackedFloat32Array())
	for i in times.size():
		var point: Vector3 = data.points[i]
		var facing: Vector3 = data.facings[i]
		packed.append([times[i], point.x, point.y, point.z, facing.x, facing.y, facing.z])
	return packed

func _snapshot(data: Dictionary) -> Dictionary:
	if data.is_empty():
		return {}
	return {
		"points": data.points.duplicate(),
		"facings": data.facings.duplicate(),
		"times": data.times.duplicate(),
		"traversal_preview": data.get("traversal_preview", ""),
		"traversal_start_time": data.get("traversal_start_time", 0.),
	}

func _save_view(mode: String, route: String) -> void:
	var image := root.get_texture().get_image()
	var filename := mode.to_lower() + "-" + route.to_lower() + "-trajectory.png"
	check(image.save_png(output.path_join(filename)) == OK, "Could not save " + filename)

func _camera(lab, edge: Vector3) -> Camera3D:
	var camera := Camera3D.new()
	lab.add_child(camera)
	camera.fov = 49.
	camera.look_at_from_position(edge + Vector3(5.4, 2.8, 3.5), edge + Vector3(0., .65, -.55))
	camera.make_current()
	return camera
