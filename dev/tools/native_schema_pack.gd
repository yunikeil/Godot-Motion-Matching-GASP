extends RefCounted

const Schema = preload("res://mechanics/character/full_body/pose_schema.gd")
const Bank = preload("res://mechanics/character/full_body/bank.gd")

# Rebuild the common-schema mean deviations on the same resampled FK data
# that will actually be searched. UE stores lengths in cm. Headings and
# normalized velocities are dimensionless.
# Normalize channels sharing type, cardinality and a nonempty UE group
# together. Other channels use their own mean Euclidean deviation.
static func _measure(data: Dictionary, clips: PackedStringArray, channels: Array, jump: bool, metadata: Dictionary) -> PackedFloat64Array:
	var groups := {}
	var active := PackedInt32Array()
	for channel in channels:
		var j := Schema.channel_slot(channel,jump)
		if j < 0: continue
		active.append(j)
		if not channel.group.is_empty():
			var members: Array = groups.get_or_add([channel.kind,channel.strip,channel.group],[])
			members.append(j)
	var mean := PackedVector3Array()
	mean.resize(Schema.WIDTH)
	var n := 0
	for key in clips:
		var rows: PackedVector3Array = data[key]
		for index in metadata[key].indexed:
			var k: int = index*Schema.WIDTH
			for j in active: mean[j] += rows[k+j]
			n += 1
	for j in active: mean[j] /= n
	for members in groups.values():
		var center := Vector3.ZERO
		for j in members: center += mean[j]
		for j in members: mean[j] = center/members.size()
	var result := PackedFloat64Array()
	result.resize(Schema.WIDTH)
	for key in clips:
		var rows: PackedVector3Array = data[key]
		for index in metadata[key].indexed:
			var k: int = index*Schema.WIDTH
			for j in active: result[j] += rows[k+j].distance_to(mean[j])
	for members in groups.values():
		var total := 0.
		for j in members: total += result[j]
		for j in members: result[j] = total/members.size()
	for j in active:
		var scale := 1. if j in [3,4,7,8,12,17] else 100.
		result[j] /= n
		if result[j]*scale <= .1: result[j] = 1./scale
	return result

static func _weights(schema: Dictionary, deviations: PackedFloat64Array, jump := false) -> PackedFloat64Array:
	var result := PackedFloat64Array()
	result.resize(Schema.WIDTH)
	var total := 0.
	for channel in schema.channels:
		var slot := Schema.channel_slot(channel,jump)
		if slot<0 and not (channel.kind=="Heading" and channel.bone=="root" and channel.time==0.):
			push_error("Unsupported Pose Search channel %s"%channel)
			return PackedFloat64Array()
		var weight: float = channel.weight
		total += weight*(2 if channel.strip=="StripZ" else (1 if channel.strip=="StripXY" else 3))
		if slot >= 0: result[slot] = weight / (deviations[slot]*deviations[slot])
	if total<=0.: return PackedFloat64Array()
	for i in result.size(): result[i] /= total
	return result

static func _rotation(samples: PackedFloat32Array, k: int) -> Quaternion:
	return Quaternion(samples[k+3],samples[k+4],samples[k+5],samples[k+6]).normalized()

# UE 5.9 added three attachment tracks. Refuse a mixed installation
# even on the schema-only path, where the skeleton FBX is unavailable.
static func valid_tracks(bones: PackedStringArray) -> bool:
	return bones.size()==91 and bones[0]=="root" and "pelvis" in bones and \
			"props_root" in bones and "prop_01" in bones and "poi" in bones

# UE 5.9 FindValidRanges and PoseSearchAssetIndexer. Excluded frames
# never affect normalization. A block still contributes to normalization
# and can continue playing, but cannot be entered through a new search.
static func _metadata(source: Dictionary, frames: int) -> Dictionary:
	var indexed := PackedInt32Array()
	var excluded := PackedByteArray()
	var blocked := PackedByteArray()
	var modify := {}
	var continuing := {}
	excluded.resize(frames)
	blocked.resize(frames)
	var last := frames-1 if source.loop else frames-1-floori(.3*Bank.FPS)
	for i in frames:
		var t := i/Bank.FPS
		excluded[i] = int(i>last)
		for state in source.states:
			# Trigger times have an animation-boundary tick offset in UE.
			var first: float = 0. if state[1]<=.0001 else state[1]
			if t<first or t>state[2]: continue
			match state[0]:
				"PoseSearchExcludeFromDatabase": excluded[i] = 1
				"PoseSearchBlockTransition": blocked[i] = 1
				"PoseSearchModifyCost": modify[i] = state[3]
				"PoseSearchOverrideContinuingPoseCostBias": continuing[i] = state[3]
		if not excluded[i]: indexed.append(i)
	return {"loop":source.loop, "indexed":indexed, "excluded":excluded, "blocked":blocked,
			"modify":modify, "continuing":continuing}

# FAnimationAssetSampler extrapolates one 30 Hz root delta at a time
# past either endpoint, or continues a loop in its next root frame.
static func _ground(index: PackedVector3Array, samples: PackedVector3Array,
		poses: PackedVector3Array, looped: bool) -> PackedVector4Array:
	var n := poses.size()
	var roots: Array[Transform3D] = []
	for i in n:
		roots.append(Transform3D(Basis(Vector3.UP,samples[i*Bank.WIDTH].x-PI),poses[i]))
	var boxes := PackedVector4Array()
	if n<2: return boxes
	var begin := roots[0].inverse()*roots[1]
	var end := roots[n-2].inverse()*roots[n-1]
	var cycle := roots[n-1]*roots[0].inverse()
	for i in 30:
		roots.append(cycle*roots[i+1] if looped else roots.back()*end)
	roots.append(cycle.inverse()*roots[n-3] if looped and n>=3 else roots[0]*begin.inverse()*begin.inverse())
	roots.append(cycle.inverse()*roots[n-2] if looped else roots[0]*begin.inverse())
	for i in n:
		var k := i*Schema.WIDTH
		var inv := roots[i].inverse()
		var future := inv*roots[i+10].interpolate_with(roots[i+11],.5)
		var far := inv*roots[i+21]
		index[k] = future.origin.slide(Vector3.UP)
		index[k+1] = far.origin.slide(Vector3.UP)
		index[k+2] = (inv*roots[i-2].origin.lerp(roots[i-1].origin,.5)).slide(Vector3.UP)
		index[k+3] = -future.basis.z
		index[k+4] = -far.basis.z
		for j in 3:
			var a: int = i+[0,21,30][j]
			var v := inv.basis*(roots[a].origin-roots[a-1].origin)*Bank.FPS
			index[k+5+j] = v.normalized() if j==2 else v.slide(Vector3.UP)
		index[k+8] = index[k+5].normalized()
		if looped and i==0:
			for foot in 2:
				var slot := 5+foot*2
				index[k+10+foot] = (samples[slot]-samples[(n-2)*Bank.WIDTH+slot])*Bank.FPS
	for first in range(0,n,Bank.BLOCK):
		for slot in 2:
			var low := Vector3.INF
			var high := -Vector3.INF
			for i in range(first,mini(n,first+Bank.BLOCK)):
				var value := index[i*Schema.WIDTH+slot]
				low = low.min(value)
				high = high.max(value)
			boxes.append(Vector4(low.x,low.z,high.x,high.z))
	return boxes

static func _root_position(samples: PackedVector3Array, frame: int) -> Vector3:
	var last := samples.size()-1
	if frame < 0:
		return samples[0]+(samples[1]-samples[0])*frame
	if frame > last:
		return samples[last]+(samples[last]-samples[last-1])*(frame-last)
	return samples[frame]

static func _root_velocity(samples: PackedVector3Array, frame: int, inverse: Basis) -> Vector3:
	# The UE derivative uses the preceding 1/60 s sample. Our baked
	# positions are 30 Hz, with linear interpolation at each half-frame.
	return inverse*(_root_position(samples,frame)-_root_position(samples,frame-1))*Bank.FPS

static func build(bank: Bank, path: String) -> Error:
	if not valid_tracks(bank.bones):
		push_error("Expected UE 5.9 Neutral tracks including props_root, prop_01 and poi")
		return ERR_INVALID_DATA
	var source: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var schema := Schema.new()
	if source.get("source_engine","") != "5.9":
		push_error("Re-export the CMC pose schema from the UE 5.9 project")
		return ERR_INVALID_DATA
	schema.source_engine = source.source_engine
	if not source.has("metadata"):
		push_error("Missing UE pose metadata. Run native_source.py in Unreal Editor 5.9.")
		return ERR_INVALID_DATA
	schema.metadata_version = 1
	schema.trajectory_index_version = Schema.TRAJECTORY_INDEX_VERSION
	schema.rules = source.rules
	schema.databases = source.databases
	schema.sets = source.sets
	schema.schemas = source.schemas
	schema.history = source.history
	var data := {}
	var jump := {}
	var idle := {}
	var pelvis := bank.bones.find("pelvis")*Bank.CHANNELS
	for db in schema.databases.values():
		db.clips = PackedStringArray(db.clips)
		var slots := PackedInt32Array()
		for channel in schema.schemas[db.schema].channels:
			if channel.query=="UseContinuingPose":
				var slot := Schema.channel_slot(channel,db.schema=="PSS_Jump")
				if slot>=0: slots.append(slot)
		db.continuing_slots = slots
		db.locked = PackedStringArray(db.locked)
		for key in db.clips:
			if not bank.features.has(key):
				push_error("Missing CMC clip "+key)
				return ERR_FILE_MISSING_DEPENDENCIES
			if data.has(key): continue
			schema.metadata[key] = _metadata(source.metadata[key],bank.count(key))
			var axes := PackedVector3Array()
			var across := PackedVector3Array()
			var positions := PackedVector3Array()
			var rows: PackedVector3Array = bank.features[key]
			var samples := bank.unpack(key)
			for i in bank.count(key):
				var k := i*bank.bones.size()*Bank.CHANNELS
				var rotation := Quaternion(Vector3.UP,PI-rows[i*Bank.WIDTH].x)*_rotation(samples,k)*_rotation(samples,k+pelvis)
				axes.append(rotation*Vector3.DOWN)
				across.append(rotation*Vector3.RIGHT)
				positions.append(Vector3(samples[k],samples[k+1],samples[k+2]))
			schema.pelvis_axes[key] = axes
			data[key] = Schema.transform(rows,axes)
			schema.ground_bounds[key] = _ground(data[key],rows,positions,schema.metadata[key].loop)
			schema.ground_rows[key] = data[key]
			var air: PackedVector3Array = data[key].duplicate()
			var rest: PackedVector3Array = data[key].duplicate()
			for i in positions.size():
				var k := i*Schema.WIDTH
				rest[k+12] = axes[i]
				rest[k+17] = across[i]
				var yaw := rows[i*Bank.WIDTH].x
				var inverse := Basis(Vector3.UP,PI-yaw)
				air[k+2] = inverse*(_root_position(positions,i-6)-positions[i])
				air[k+8] = (_root_velocity(positions,i,inverse)*100.).limit_length(1.)
				for j in 2:
					var f := i+(6 if j==0 else 15)
					air[k+j] = inverse*(_root_position(positions,f)-positions[i])
					air[k+5+j] = _root_velocity(positions,f,inverse)
					air[k+3+j] = (air[k+5+j]*100.).limit_length(1.)
				air[k+14] = air[k+10]-air[k+11]
				air[k+11] = Vector3.UP*air[k+11].y
			jump[key] = air
			idle[key] = rest
	for db in schema.databases.values():
		for key in db.clips:
			if db.schema=="PSS_Jump": schema.jump_rows[key] = jump[key]
			if db.schema=="PSS_Idle": schema.idle_rows[key] = idle[key]
	# UE indexes the main database first, then adds every distinct member
	# of its normalization set. Some transitions and landings deliberately
	# point at sets which do not themselves contain the requesting database.
	for name in schema.databases:
		var db: Dictionary = schema.databases[name]
		var members: Array = schema.sets[db.normalization]
		var code: String = db.normalization+db.schema
		if name not in members:
			members = [name]+members
			code += name
		db.profile = code
		if schema.coefficients.has(code): continue
		var clips := PackedStringArray()
		for member in members:
			clips.append_array(schema.databases[member].clips)
		var channels: Dictionary = schema.schemas[db.schema]
		var is_air: bool = db.schema=="PSS_Jump"
		var table := jump if is_air else (idle if db.schema=="PSS_Idle" else data)
		var dev := _measure(table,clips,channels.channels,is_air,schema.metadata)
		schema.deviations[code] = dev
		var values := _weights(channels,dev,is_air)
		if values.is_empty(): return ERR_INVALID_DATA
		schema.coefficients[code] = values
	print("UE ",schema.source_engine," normalization profiles ",schema.coefficients.size())
	print("CMC chooser: ",schema.databases.size()," databases, ",data.size()," enabled clips")
	return ResourceSaver.save(schema,Schema.PATH,ResourceSaver.FLAG_COMPRESS)
