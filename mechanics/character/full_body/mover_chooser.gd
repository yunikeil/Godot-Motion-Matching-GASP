extends RefCounted

# A chooser row supplies an actual sequence, its start and its blend.
# The movement controller retains the semantic key for its state transitions.
const Bank = preload("bank.gd")
const LIBRARY := "res://mechanics/character/full_body/library.res"
var library: Bank
var matching
var serial := 0
var result := {}

func _init():
	library = load(LIBRARY)
	if ResourceLoader.exists("res://mechanics/character/full_body/mover_schema.res"):
		matching = load("res://mechanics/character/full_body/mover_pose_search.gd").new(library)

# SandboxCharacter_Mover_ABP.Update_Trajectory and Get_DynamicPlayRate.
var angular_speed := 0.
var _circling := 0.
var _history: Array[Vector2] = []
var _time := 0.

func update_turn(dt: float, facing: float) -> void:
	_time += dt
	_history.append(Vector2(_time,facing))
	while _history.size()>2 and _history[1].x<=_time-.4:
		_history.pop_front()
	var past := rad_to_deg(angle_difference(_heading(_time-.4),_heading(_time-.3)))/.1
	var circling := (past>200. and angular_speed>200.) or (past< -200. and angular_speed< -200.)
	_circling = _circling+dt if circling else 0.

func _heading(time: float) -> float:
	var a := _history[0]
	for b in _history:
		if b.x>=time:
			if a.x==b.x: return a.y
			return lerp_angle(a.y,b.y,inverse_lerp(a.x,b.x,time))
		a = b
	return a.y

func play_rate(sample, speed: float) -> float:
	var values: Vector3 = sample.feature(12)
	if values.y<=0.: return 1.
	var limits: Vector3 = sample.feature(13)
	var ratio := speed/clampf(values.x,.001,9.99)
	var rate := lerpf(1.,clampf(ratio,limits.x,limits.y),values.y)
	var boost := clampf((absf(angular_speed)-100.)/300.,0.,1.)*.2
	return rate*(1.+boost*clampf(_circling/.5,0.,1.))

func select_stop(speed: float, sector: String, facing_delta: float, player, search) -> Dictionary:
	# Stand Stops chooser filters speed, recent movement direction and FutureFacingDelta.
	var families := PackedStringArray()
	var paces := ["Walk"] if speed < 2. else ["Run", "Sprint"]
	var direction := sector if sector in ["B", "LL", "RL"] else "F"
	var arc := absf(rad_to_deg(facing_delta))
	for pace in paces:
		if direction != "F" or arc <= 60.:
			families.append(pace + "_Stop_" + direction)
		if direction == "F" and arc >= 60. and pace != "Sprint":
			var side := "L" if facing_delta > 0. else "R"
			if arc <= 120.:
				families.append(pace + "_Reface_Stop_090_" + side)
			families.append(pace + "_Reface_Stop_180_" + side)
	return _select_rows(families, "", player, search)

func select_pivot(pace: String, facing_delta: float, player, search) -> Dictionary:
	# Forward locomotion transition rows bind turn side and angle to FutureFacingDelta.
	var arc := absf(rad_to_deg(facing_delta))
	if is_zero_approx(arc):
		return {}
	var side := "L" if facing_delta > 0. else "R"
	var families := PackedStringArray()
	if arc <= 135.:
		families.append(pace + "_Turn_" + side + "_090")
	if arc >= 135.:
		families.append(pace + "_Turn_" + side + "_180")
	return _select_rows(families, "", player, search)

func select(key: String, player, search) -> Dictionary:
	var family := key.trim_suffix("_Lfoot").trim_suffix("_Rfoot")
	return _select_rows(PackedStringArray([family]), "M_Relaxed_" + key, player, search)

func _select_rows(families: PackedStringArray, preferred: String, player, search) -> Dictionary:
	var rows := {}
	for family in families:
		rows.merge(player.graph.chooser.get(family, {}))
	if rows.is_empty(): return {}
	var name: String = rows.keys()[0]
	if rows.has(preferred): name = preferred
	var database: String = rows[name].database
	var frame: float = rows[name].frame
	if matching and not database.is_empty():
		var selection: Dictionary = matching.choose(PackedStringArray(rows.keys()),search,player.layers,database)
		if selection:
			name = selection.key
			frame = selection.frame
			result = selection
			serial += 1
	var row: Dictionary = rows[name]
	var neutral := name.begins_with("M_Neutral_")
	var sequence := name.trim_prefix("M_Neutral_")
	var source: Bank = player.bank if neutral else library
	return {"bank":source,"name":sequence,"frame":frame,"row":row}
