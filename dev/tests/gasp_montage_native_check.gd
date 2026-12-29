extends SceneTree

const KERNEL := &"GaspPoseIndex"

func _initialize() -> void:
	var error := _check()
	if not error.is_empty():
		push_error(error)
		quit(1)
		return
	print("UE 5.9 montage samples, warping callbacks, CMC offset, Skew Warp translation and Slerp rotation passed")
	quit()


func _check() -> String:
	if not ClassDB.class_exists(KERNEL) or not ClassDB.class_has_method(KERNEL, &"montage_prediction"):
		return "Missing UE 5.9 montage prediction extension"
	var state := PackedFloat64Array()
	state.resize(25)
	state[0] = 0.02
	state[1] = 3.0
	state[2] = 2.0
	state[3] = 1.0
	state[4] = 2.0
	state[23] = 0.25
	var ranges: Array[Vector2] = []
	var root_query := func(a: float, b: float) -> Transform3D:
		ranges.append(Vector2(a, b))
		return Transform3D(Basis.IDENTITY, Vector3(0, b - a, 2.0 * (b - a)))
	var samples: PackedFloat64Array = ClassDB.class_call_static(KERNEL, &"montage_prediction",
		state, root_query, Callable(), PackedFloat64Array())
	if samples.size() != 82 or ranges.size() != 15:
		return "Unexpected montage prediction sample count"
	if ranges[0].distance_to(Vector2(0.27, 0.37)) > 1e-6 or absf(samples[2] - 0.02) > 1e-6:
		return "Montage prediction first step uses the wrong frame or extract range"
	if _point(samples, 15).distance_to(Vector3(3.0, 3.5, 4.0)) > 1e-5:
		return "Raw montage translation is not accumulated"

	var seen: Array[Vector3] = []
	var warp_query := func(raw: Transform3D, _dt: float, _a: float, _b: float,
			actor: Transform3D, visual_root: Vector3) -> Transform3D:
		seen.append(visual_root - actor.origin)
		return Transform3D(raw.basis, raw.origin + Vector3(0, 0, 0.1))
	state[16] = 1.0
	state[24] = 1.0
	samples = ClassDB.class_call_static(KERNEL, &"montage_prediction", state, root_query,
		warp_query, PackedFloat64Array([3, 2.7, 1, 0, 0.2, 0, 0, 0, 0, 1]))
	if seen.size() != 15 or seen[1].distance_to(Vector3(0, 0.9, 0)) > 1e-6:
		return "Predicted visual root or base visual offset is not preserved"
	if _point(samples, 15).distance_to(Vector3(3.2, 3.5, 5.5)) > 1e-5:
		return "Warped montage or non-feedback UE CMC offset is incorrect"

	var skew: Vector3 = ClassDB.class_call_static(KERNEL, &"skew_warp_translation",
		Vector3(0, 0, -0.5), Vector3(0, 0, -2), Vector3(1, 0.5, -4))
	if skew.distance_to(Vector3(0.25, 0.125, -1)) > 1e-5:
		return "UE Skew Warp did not scale and shear toward the target"
	var target := Quaternion(Vector3.UP, PI * 0.5)
	var rotation: Quaternion = ClassDB.class_call_static(KERNEL, &"skew_warp_rotation",
		Quaternion.IDENTITY, Quaternion.IDENTITY, target, Vector4(0.1, 0.2, 0.4, 1.0), 0.8)
	if absf(rotation.angle_to(Quaternion(Vector3.UP, PI * 0.3125))) > 1e-5:
		return "UE Slerp warp did not apply the 0.8 rotation time multiplier"
	return ""


func _point(samples: PackedFloat64Array, index: int) -> Vector3:
	var record := 3 + index * 5
	return Vector3(samples[record], samples[record + 1], samples[record + 2])
