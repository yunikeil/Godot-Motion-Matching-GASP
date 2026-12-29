extends Resource
## UE 5.9 Mover calls PoseSearchColumn on the rows passed by the chooser.
## The chooser owns the admissible clips. This index selects their start times.
const PATH := "res://mechanics/character/full_body/mover_schema.res"
const Bank = preload("bank.gd")
const Search = preload("search.gd")
const Trajectory = preload("mover_trajectory.gd")
@export var databases: Dictionary
@export var parents: PackedInt32Array
var _bank: Bank

func _init(library: Bank = null) -> void:
	_bank = library
	if library and ResourceLoader.exists(PATH):
		var data = load(PATH)
		databases = data.databases
		parents = data.parents

func _bone(sample, bone: String, cursor: float) -> Transform3D:
	if not sample or sample.transforms.is_empty(): return Transform3D.IDENTITY
	var index := _bank.bones.find(bone)
	if index<0: return Transform3D.IDENTITY
	var p := Transform3D.IDENTITY
	var frame := clampf(cursor,0.,sample.end)
	var first := int(frame)
	var last := mini(first+1,sample.end)
	var alpha := frame-first
	while index>=0:
		var a: int = first*sample.stride+index*Bank.CHANNELS
		var b: int = last*sample.stride+index*Bank.CHANNELS
		var rotation: Quaternion = sample.rotation(a).slerp(sample.rotation(b),alpha)
		var offset: Vector3 = sample.point(a).lerp(sample.point(b),alpha)
		if index==0:
			var yaw := Search._sample(sample.rows,frame,0).x
			return Transform3D(Basis(Vector3.UP,PI-yaw)*Basis(rotation),Vector3.ZERO)*p
		p = Transform3D(Basis(rotation),offset)*p
		index = parents[index]
	return p

func _body(search: Search, layers: Array, ch: Dictionary) -> Vector3:
	var value := Vector3.ZERO
	var i: int = {"foot_l":5,"foot_r":7,"pelvis":9}.get(ch.bone,-1)
	if i>=0 and not search.pose.is_empty():
		if ch.kind=="Heading": return search.pelvis_axis.slide(Vector3.UP).normalized()
		if ch.kind=="Velocity": return search.foot_velocity[(i-5)/2]
		return search.pose[i]-search.pose[7] if ch.origin=="foot_r" else search.pose[i]
	for layer in layers:
		var next := Vector3.ZERO
		if ch.kind=="Curve":
			var f: float = clampf(layer.frame+ch.time*Bank.FPS,0.,layer.end)
			if not layer.rows.is_empty(): next.x = Search._sample(layer.rows,f,14).z
		else:
			next = _bone(layer,ch.bone,layer.frame).origin
			if ch.kind=="Velocity":
				next = (next-_bone(layer,ch.bone,layer.frame-.5).origin)*60.
		value = value.lerp(next,layer.weight_at(layer.blend_age))
	return value

func _query(db: Dictionary, search: Search, layers: Array) -> PackedVector3Array:
	var trajectory = search.motor.trajectory
	var origin: Transform3D = trajectory.sample(0.)
	# The baked database expresses the visual root in locomotion-forward axes.
	var inv := Basis(Vector3.UP, Trajectory.VISUAL_YAW) * origin.basis.transposed()
	var result := PackedVector3Array()
	for ch in db.channels:
		var v := Vector3.ZERO
		if ch.kind == "Curve" or ch.bone != "root":
			v = _body(search, layers, ch)
		else:
			var sample: Transform3D = trajectory.sample(ch.time)
			match ch.kind:
				"Position":
					v = inv * (sample.origin - origin.origin)
				"Heading":
					v = inv * (sample.basis * Vector3.RIGHT)
				"Velocity":
					var past: Transform3D = trajectory.sample(ch.time - 1. / 60.)
					v = inv * ((sample.origin - past.origin) * 60.)
		if ch.strip=="StripZ": v.y = 0.
		result.append((v*100.).limit_length(1.) if ch.normalized else v)
	return result

func choose(keys: PackedStringArray, search: Search, layers: Array, optional_db := "") -> Dictionary:
	if keys.is_empty() or databases.is_empty(): return {}
	var winner := {}
	var best := INF
	var candidates := 0
	for name in databases:
		if not optional_db.is_empty() and name!=optional_db: continue
		var db: Dictionary = databases[name]
		var query := PackedVector3Array()
		for key in keys:
			if not db.clips.has(key): continue
			if query.is_empty(): query = _query(db,search,layers)
			var clip: Dictionary = db.clips[key]
			var rows: PackedVector3Array = clip.rows
			var weights: PackedFloat64Array = db.weights
			for i in clip.indices.size():
				var cost := -.005 if clip.loop else 0.
				var start: int = i*query.size()
				for j in query.size():
					cost += weights[j]*query[j].distance_squared_to(rows[start+j])
					if cost>=best: break
				candidates += 1
				if cost<best:
					best = cost
					winner = {"key":key,"frame":clip.indices[i]*Bank.FPS/db.fps,"database":name,"cost":cost}
	if not winner.is_empty():
		search.search_serial += 1
		search.search_database = winner.database
		search.best_cost = best
		search.candidates = candidates
	return winner
