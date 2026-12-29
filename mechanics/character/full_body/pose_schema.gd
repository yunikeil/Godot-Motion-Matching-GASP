extends Resource
## Runtime CMC chooser and common-schema data. No per-actor state lives here.
const PATH := "res://mechanics/character/full_body/pose_schema.res"
const WIDTH := 20
const SOURCE_WIDTH := 18
const TRAJECTORY_INDEX_VERSION := 1
@export var source_engine: String
@export var metadata_version := 0
@export var trajectory_index_version := 0
@export var metadata: Dictionary
@export var databases: Dictionary
@export var rules: Dictionary
@export var schemas: Dictionary
@export var sets: Dictionary
@export var history: float
@export var deviations: Dictionary
@export var coefficients: Dictionary
@export var pelvis_axes: Dictionary
@export var ground_rows: Dictionary
@export var ground_bounds: Dictionary
@export var jump_rows: Dictionary
@export var idle_rows: Dictionary

func eligible(context: Dictionary, sparse: bool) -> PackedStringArray:
	var result := PackedStringArray()
	for rule in rules["Sparse" if sparse else "Dense"]:
		var fits := true
		for field in rule["if"]:
			var condition: Variant = rule["if"][field]
			var value: Variant = context.get(field,0)
			if condition is Array:
				fits = value >= condition[0] and value <= condition[1]
			elif condition is bool:
				fits = condition == bool(value)
			else:
				fits = int(value) == int(condition)
			if not fits: break
		if fits: result.append(rule.database)
	return result

# Slots 0..12 hold the two CMC locomotion schemas. The zero-time root
# heading coincides with the reference frame and always has zero error.
# Slot 13 is support. 14..19 retain the optional local body channels.
static func encode(target: PackedVector3Array, k: int, path: PackedVector3Array, p: int,
		vel: PackedVector3Array, v: int, body: PackedVector3Array, b: int, axis: Vector3) -> void:
	target[k] = path[p+2].slide(Vector3.UP)
	target[k+1] = path[p+3].slide(Vector3.UP)
	target[k+2] = path[p+1].slide(Vector3.UP)
	target[k+3] = Vector3.FORWARD.rotated(Vector3.UP,path[p+2].y)
	target[k+4] = Vector3.FORWARD.rotated(Vector3.UP,path[p+3].y)
	target[k+5] = vel[v].slide(Vector3.UP)
	target[k+6] = vel[v+1].slide(Vector3.UP)
	target[k+7] = vel[v+2].normalized()
	target[k+8] = vel[v].normalized()
	if body.is_empty(): return
	target[k+9] = body[b+5]-body[b+7]
	target[k+10] = body[b+6]-target[k+5]
	target[k+11] = body[b+8]-target[k+5]
	target[k+12] = axis.slide(Vector3.UP).normalized()
	target[k+13] = Vector3(body[b+11].x,body[b+11].y,0.)
	for j in 3:
		target[k+14+j] = body[b+5+2*j]
		target[k+17+j] = body[b+6+2*j]

static func transform(rows: PackedVector3Array, axes: PackedVector3Array) -> PackedVector3Array:
	var data := PackedVector3Array()
	var frames := rows.size()/SOURCE_WIDTH
	data.resize(frames*WIDTH)
	for i in frames:
		var b := i*SOURCE_WIDTH
		var k := i*WIDTH
		encode(data,k,rows,b,rows,b+15,rows,b,Vector3.ZERO if axes.is_empty() else axes[i])
		var before := maxi(i-1,0)*SOURCE_WIDTH
		# GetSampleVelocity uses a backward finite difference in character
		# space. Linear interpolation at the intervening 60 Hz sample
		# gives the slope of the previous 30 Hz bank interval.
		for foot in 2:
			var j := 5+2*foot
			data[k+10+foot] = (rows[b+j]-rows[before+j])*30.
	return data

static func channel_slot(channel: Dictionary, jump: bool) -> int:
	if channel.bone == "pelvis":
		if channel.kind=="Position": return 16
		return 17 if channel.axis=="X" else 12
	if channel.bone != "root":
		if channel.kind=="Position": return 9
		if channel.origin=="foot_r": return 14
		return 10 if channel.bone=="foot_l" else 11
	var ms := roundi(channel.time*1000.)
	if jump:
		if channel.kind=="Position": return {-200:2,200:0,500:1}.get(ms,-1)
		if channel.kind=="Velocity":
			if channel.normalized: return {0:8,200:3,500:4}.get(ms,-1)
			return {200:5,500:6}.get(ms,-1)
		return -1
	match channel.kind:
		"Position": return {-50:2,350:0,700:1}.get(ms,-1)
		"Heading": return {350:3,700:4}.get(ms,-1)
		"Velocity":
			if channel.normalized: return {0:8,1000:7}.get(ms,-1)
			return {0:5,700:6}.get(ms,-1)
	return -1
