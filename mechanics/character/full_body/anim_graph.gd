extends Resource
## Imported values remain immutable. Each controller owns its offset and layer clocks.
const FILE := "res://mechanics/character/full_body/graph.json"
static var _data := {}
@export var profile_override := ""
@export_range(-1.,.5,.005) var translation_radius := -1.
@export_range(.01,2.,.01) var translation_half_life := .20
@export_range(.01,1.,.01) var rotation_half_life := .10
@export_range(0.,1.,.01) var minimum_notify_weight := .015
@export var retain_blended_tail := true
@export var filter_repeats := true

static func data() -> Dictionary:
	if _data.is_empty() and ResourceLoader.exists(FILE):
		var raw := load(FILE) as JSON
		if raw: _data = raw.data
	return _data

func parameters(mover: bool) -> Dictionary:
	return data().get("graphs",{}).get("Mover" if mover else "CMC",{})

func durations(params: Dictionary) -> Dictionary:
	var name := profile_override if profile_override else String(params.get("profile",""))
	var profile: Dictionary = data().get("profiles",{}).get(name,{})
	if profile.is_empty() or profile.mode=="BlendMask": return {}
	var out := {}
	for bone in profile.scales:
		var factor: float = profile.scales[bone]
		out[StringName(bone)] = factor if profile.mode=="TimeFactor" else (1./factor if factor>0. else 1.)
	return out

# Both UE controllers use Accumulate for rotating locomotion and Release
# in slots. Translation is Interpolate on ground, Release during slots and
# flight. The sample's exposed radius overrides the node default (30 cm).
class Root:
	enum Mode { ACCUMULATE, INTERPOLATE, RELEASE, LOCK, LOCK_CONSUME, CONSUME_INWARD }
	var point := Vector3.ZERO
	var yaw := 0.
	var _last := Vector3.INF
	var _heading := 0.

	# FMath::InvExpApprox in the implicit offset damper and SpringMath.
	static func inv_exp(x: float) -> float:
		return 1./(1.+x*(1.00746054+x*(.45053901+x*.25724632)))

	static func residual(dt: float, half_time: float) -> float:
		return inv_exp(log(2.)*dt/(maxf(0.,half_time)+1.e-8))

	func reset(position: Vector3, facing: float) -> void:
		point = position
		yaw = facing
		_last = position
		_heading = facing

	func update(dt: float, position: Vector3, facing: float, travel: Vector3, turn: float,
			linear: Mode, angular: Mode, radius: float, linear_half: float, angular_half: float,
			normal := Vector3.UP) -> void:
		if not _last.is_finite() or _last.distance_squared_to(position)>4.:
			reset(position,facing)
		var offset := point-_last
		if linear in [Mode.ACCUMULATE,Mode.INTERPOLATE]: offset -= position-_last
		if linear == Mode.CONSUME_INWARD:
			var outward := offset.normalized()
			offset += outward*travel.dot(outward)
		elif linear not in [Mode.RELEASE,Mode.LOCK]:
			offset += travel
		if linear in [Mode.INTERPOLATE,Mode.RELEASE]:
			offset *= residual(dt,linear_half)
		offset = offset.slide(normal)
		point = position + (offset.limit_length(radius) if radius>=0. else offset)
		if angular not in [Mode.ACCUMULATE,Mode.INTERPOLATE]:
			yaw += angle_difference(_heading,facing)
		if angular == Mode.CONSUME_INWARD:
			var toward := angle_difference(yaw,facing)
			if turn*toward>0.: yaw += clampf(turn,-absf(toward),absf(toward))
		elif angular not in [Mode.RELEASE,Mode.LOCK]:
			yaw += turn
		if angular in [Mode.INTERPOLATE,Mode.RELEASE]:
			yaw = lerp_angle(yaw,facing,1.-residual(dt,angular_half))
		yaw = wrapf(yaw,-PI,PI)
		_last = position
		_heading = facing
