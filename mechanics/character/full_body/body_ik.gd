extends RefCounted
## Coupled position-based IK. Eliminate each limb's two segment constraints
## analytically. Project the remaining reach errors onto the shared body in
## parallel (Jacobi), using one common pose per iteration. Only the final
## solution is written to the follower skeleton.
const Settings = preload("res://mechanics/character/full_body/body_ik_settings.gd")
const Chain = preload("res://mechanics/character/full_body/ik_chain.gd")
const EPS := .000001

class Pivot:
	var id: int
	var parent: Pivot
	var limit: float
	var rest: Transform3D
	var rotation := Quaternion.IDENTITY
	var warp := Transform3D.IDENTITY
	var torque := Vector3.ZERO
	var gradient := Vector3.ZERO
	var weight := 0.

	func update() -> void:
		var change := Basis(rotation)
		warp = Transform3D(change,rest.origin-change*rest.origin)
		if parent: warp = parent.warp*warp
		torque = Vector3.ZERO
		weight = 0.

	func step() -> void:
		if weight == 0.: return
		# Torque is expressed in skeleton space. Integrate the correction
		# before the accumulated rotations of this joint's ancestors.
		var turn := torque/weight
		if parent: turn = parent.warp.basis.transposed()*turn
		if turn.length_squared() < EPS*EPS: return
		rotation = (Quaternion(turn.normalized(),turn.length())*rotation).normalized()
		if rotation.get_angle() > limit:
			rotation = Quaternion(rotation.get_axis(),limit)

class Limb:
	var config: Chain
	var upper: int
	var middle: int
	var end: int
	var parent: Pivot
	var start: Transform3D
	var elbow: Transform3D
	var tip: Transform3D
	var goal: Transform3D
	var first: Vector3
	var second: Vector3
	var a: float
	var b: float
	var shortest: float
	var longest: float
	var swing: Quaternion
	var hinge: Quaternion
	var reached: Vector3

	func snapshot(rig: Skeleton3D, requested: Transform3D) -> void:
		start = rig.get_bone_global_pose(upper)
		elbow = rig.get_bone_global_pose(middle)
		tip = rig.get_bone_global_pose(end)
		goal.origin = tip.origin.lerp(requested.origin,config.position_weight)
		goal.basis = requested.basis.orthonormalized()
		first = elbow.origin-start.origin
		second = tip.origin-elbow.origin
		a = first.length()
		b = second.length()
		shortest = _span(config.maximum_bend)
		longest = _span(config.minimum_bend)

	func _span(degrees: float) -> float:
		return sqrt(maxf(EPS*EPS,a*a+b*b+2.*a*b*cos(deg_to_rad(degrees))))

	func project() -> Vector3:
		# Solve in the incoming animated frame, before the body's correction.
		var delta := parent.warp.inverse()*goal.origin-start.origin
		var distance := clampf(delta.length(),shortest,longest)
		var original := first+second
		if original.length_squared() < EPS*EPS: original = first
		var axis := delta.normalized() if delta.length_squared() > EPS*EPS else original.normalized()
		# Parallel transport keeps the animated pole as the goal rotates.
		var pole := first.slide(original.normalized())
		if pole.length_squared() < EPS:
			pole = config.fallback_pole.slide(axis)
			if pole.length_squared() < EPS:
				pole = axis.cross(Vector3.RIGHT if absf(axis.x)<.8 else Vector3.UP)
		else:
			pole = Quaternion(original.normalized(),axis)*pole
		var along := (a*a-b*b+distance*distance)/(2.*distance)
		var joint := axis*along+pole.normalized()*sqrt(maxf(0.,a*a-along*along))
		swing = Quaternion(first.normalized(),joint.normalized())
		hinge = Quaternion((swing*second).normalized(),(axis*distance-joint).normalized())
		# Clamp the whole triangle about the upper joint so flexion is
		# preserved even if the cone excludes the requested direction.
		var span := axis*distance
		var limit := deg_to_rad(config.swing_limit)
		if swing.get_angle() > limit:
			var clipped := Quaternion(swing.get_axis(),limit)
			var correction := clipped*swing.inverse()
			hinge = correction*hinge*correction.inverse()
			swing = clipped
			span = correction*span
		reached = parent.warp*(start.origin+span)
		return goal.origin-reached

var _rig: Skeleton3D
var _settings: Settings
var _pivots: Array[Pivot] = []
var _limbs: Array[Limb] = []
var iterations_used := 0
var max_error := 0.

func bind(rig: Skeleton3D, mapping: Dictionary, settings: Settings) -> bool:
	if not rig or not settings or _rig or not mapping.has("pelvis"): return false
	var hips: int = mapping["pelvis"]
	var paths := {}
	var occupied := {}
	var limits := {}
	for key in settings.joint_limits:
		if mapping.has(key): limits[mapping[key]] = settings.joint_limits[key]
	for chain in settings.chains:
		if not chain or chain.maximum_bend < chain.minimum_bend: return false
		var limb := Limb.new()
		limb.config = chain
		limb.upper = mapping.get(chain.upper,-1)
		limb.middle = mapping.get(chain.middle,-1)
		limb.end = mapping.get(chain.end,-1)
		if mini(limb.upper,mini(limb.middle,limb.end)) < 0: return false
		var id := limb.end
		var found_middle := false
		while id != hips:
			if id < 0 or occupied.has(id) or paths.has(id): return false
			occupied[id] = true
			if id == limb.middle: found_middle = true
			if id == limb.upper: break
			id = rig.get_bone_parent(id)
		if not found_middle or id != limb.upper: return false
		var joint := rig.get_bone_global_rest(limb.middle).origin
		for bone in [limb.upper,limb.end]:
			if joint.distance_to(rig.get_bone_global_rest(bone).origin) < EPS: return false
		id = rig.get_bone_parent(limb.upper)
		while id != hips:
			if id < 0 or occupied.has(id): return false
			paths[id] = true
			id = rig.get_bone_parent(id)
		_limbs.append(limb)
	# Topological order, independent of bone numbering or chain order.
	var pending := [hips]
	var nearest := {}
	while not pending.is_empty():
		var id: int = pending.pop_back()
		var parent: Pivot = nearest.get(rig.get_bone_parent(id))
		if id == hips or limits.has(id):
			var pivot := Pivot.new()
			pivot.id = id
			pivot.parent = parent
			pivot.limit = deg_to_rad(clampf(limits.get(id,0.),0.,180.))
			_pivots.append(pivot)
			nearest[id] = pivot
		else:
			nearest[id] = parent
		for child in rig.get_bone_children(id):
			if paths.has(child): pending.append(child)
	for limb in _limbs:
		limb.parent = nearest[rig.get_bone_parent(limb.upper)]
	_rig = rig
	_settings = settings
	return true

## Supply an absolute pelvis pose and one transform for each configured end
## bone, all in follower skeleton space. Seed with a fresh FK pose each frame.
func solve(goals: Dictionary) -> void:
	var hips := _pivots[0]
	for pivot in _pivots:
		pivot.rest = _rig.get_bone_global_pose(pivot.id)
		pivot.rotation = Quaternion.IDENTITY
	for limb in _limbs:
		limb.snapshot(_rig,goals[limb.config.end])
	var anchor: Transform3D = goals.get(&"pelvis",hips.rest)
	var base := anchor.basis.orthonormalized()*hips.rest.basis.orthonormalized().transposed()
	var travel := _settings.pelvis_travel
	var shift := Vector3.ZERO
	iterations_used = 0
	for iteration in _settings.iterations+1:
		hips.update()
		hips.warp.basis = hips.warp.basis*base
		hips.warp.origin = anchor.origin+shift-hips.warp.basis*hips.rest.origin
		for i in range(1,_pivots.size()): _pivots[i].update()
		var translation := Vector3.ZERO
		var weight := 0.
		max_error = 0.
		for limb in _limbs:
			var error := limb.project()
			var distance := error.length()
			max_error = maxf(distance,max_error)
			var pull := limb.config.pull*limb.config.position_weight
			if distance <= _settings.tolerance or pull <= 0.: continue
			# One scalar reach constraint per chain. The angular Jacobian
			# is lever cross normal. Squared movement budgets act as inverse
			# masses, so a locked joint contributes no correction.
			var normal := error/distance
			var mobility := travel*travel
			var pivot := limb.parent
			while pivot:
				var lever := limb.reached-pivot.warp*pivot.rest.origin
				pivot.gradient = lever.cross(normal)*pivot.limit
				mobility += pivot.gradient.length_squared()
				pivot = pivot.parent
			if mobility < EPS*EPS: continue
			var impulse := pull*distance/mobility
			translation += normal*(travel*travel*impulse)
			weight += pull
			pivot = limb.parent
			while pivot:
				pivot.torque += pivot.gradient*(pivot.limit*impulse)
				pivot.weight += pull
				pivot = pivot.parent
		iterations_used = iteration
		if weight == 0. or iteration == _settings.iterations: break
		shift = (shift+translation/weight).limit_length(travel)
		for pivot in _pivots: pivot.step()
	var parent := _rig.get_bone_parent(hips.id)
	var frame := _rig.get_bone_global_pose(parent) if parent >= 0 else Transform3D.IDENTITY
	_rig.set_bone_pose_position(hips.id,frame.affine_inverse()*(anchor.origin+shift))
	for pivot in _pivots:
		_orient(pivot.id,pivot.warp.basis*pivot.rest.basis)
	for limb in _limbs:
		var rotation := limb.parent.warp.basis
		_orient(limb.upper,rotation*Basis(limb.swing)*limb.start.basis)
		var turn := rotation*Basis(limb.hinge*limb.swing)
		_orient(limb.middle,turn*limb.elbow.basis)
		var carried := turn*limb.tip.basis.orthonormalized()
		_orient(limb.end,carried.slerp(limb.goal.basis,limb.config.rotation_weight))

func _orient(id: int, rotation: Basis) -> void:
	var parent := _rig.get_bone_parent(id)
	if parent >= 0:
		rotation = _rig.get_bone_global_pose(parent).basis.orthonormalized().transposed()*rotation
	_rig.set_bone_pose_rotation(id,rotation.orthonormalized().get_rotation_quaternion())
