extends Node3D

## The parent imports each component at its exported world transform. Only
## movable components are subsequently driven relative to the actor pivot.
var _lab
var _platform := false
var _source := {}
var _pivot := Transform3D.IDENTITY
var _bodies: Array[AnimatableBody3D] = []
var _starts: Array[Transform3D] = []
var _elapsed := 0.
var _previous := Transform3D.IDENTITY
var _running := false
var _triggered := false
var _trigger := PhysicsShapeQueryParameters3D.new()
var _contact := PhysicsShapeQueryParameters3D.new()
var _radius := 0.

static func _point(p: Array) -> Vector3:
	return Vector3(p[1],p[2],-p[0]-800.)*.01

static func _basis(q: Array) -> Basis:
	return Basis(Quaternion(-q[1],-q[2],q[0],q[3]).normalized())

func setup(row: Dictionary, lab, builder: Callable) -> void:
	if not "Obstacle" in row.kind or "ZeroG" in row.kind:
		set_physics_process(false)
		return
	_lab = lab
	_platform = row.kind.begins_with("BP_PhysicsObstacle")
	_pivot = Transform3D(_basis(row.q),_point(row.p))
	_source = row.get("motion",{})
	_previous = _pivot
	for part in row.parts:
		if not part.visible: continue
		var moves: bool = not _source.is_empty() and part.name not in ["Base","Hinge","Hinge2","Cylinder2","Axel"]
		var body: PhysicsBody3D = builder.call(part,self,moves)
		if not moves or not body is AnimatableBody3D: continue
		_bodies.append(body)
		_starts.append(_pivot.affine_inverse()*body.global_transform)
		_radius = maxf(_radius,_starts.back().origin.length()+Vector3(part.s[0],part.s[1],part.s[2]).length())
	if _bodies.is_empty():
		set_physics_process(false)
		return
	_running = _source.get("auto",true)
	_elapsed = -_source.get("delay",0.)
	_contact.margin = .035
	if _source.has("trigger"):
		var box := BoxShape3D.new()
		var t: Dictionary = _source.trigger
		box.size = Vector3(t.extent[1],t.extent[2],t.extent[0])*.02
		_trigger.shape = box
		_trigger.transform = Transform3D(_basis(t.q),_point(t.p))
		_trigger.collision_mask = 3
	process_physics_priority = 10

func _overlap() -> bool:
	for hit in get_world_3d().direct_space_state.intersect_shape(_trigger,32):
		if hit.collider is CharacterBody3D or hit.collider is RigidBody3D: return true
	return false

func _physics_process(dt: float):
	if _trigger.shape:
		var inside := _overlap()
		if inside and not _triggered and not _running:
			_running = true
			_elapsed = 0.
		_triggered = inside
	if not _running: return
	_elapsed += dt
	if _elapsed < 0.: return
	var t: float = _elapsed/maxf(.001,_source.duration)
	if t >= 1.:
		if _source.get("loop",false) and (not _trigger.shape or _triggered):
			t = fposmod(t,1.)
		else:
			t = 1.
			_running = false
	var current := _pose(t)
	var test_contact := not _platform and _nearby()
	for i in _bodies.size():
		var body := _bodies[i]
		var next := current*_starts[i]
		if test_contact:
			_sweep(body,_previous*_starts[i],next,dt)
		body.global_transform = next
	_previous = current

func _pose(phase: float) -> Transform3D:
	var weight := phase
	if _source.has("samples"):
		var curve: Array = _source.samples
		var frame := phase*(curve.size()-1)
		var i := mini(curve.size()-2,int(frame))
		weight = lerpf(curve[i],curve[i+1],frame-i)
	elif _source.get("shuttle",false):
		# FollowPath uses QuadraticInOut in both directions.
		var alpha := 1.-absf(phase*2.-1.)
		weight = 2.*alpha*alpha if alpha<.5 else 1.-2.*(1.-alpha)*(1.-alpha)
	var angle: Array = _source.angles
	var offset: Array = _source.delta
	# UE RLerp has shortest path disabled, preserving complete revolutions.
	var rot := Basis(Vector3.UP,-deg_to_rad(angle[1])*weight)
	rot *= Basis(Vector3.RIGHT,deg_to_rad(angle[0])*weight)
	rot *= Basis(Vector3.FORWARD,deg_to_rad(angle[2])*weight)
	return _pivot*Transform3D(rot,Vector3(offset[1],offset[2],-offset[0])*(.01*weight))

func _nearby() -> bool:
	var range_squared := (_radius+2.)*(_radius+2.)
	if _pivot.origin.distance_squared_to(_lab.walker.global_position) < range_squared: return true
	if _lab.crowd:
		for agent in _lab.crowd.people:
			if _pivot.origin.distance_squared_to(agent.global_position) < range_squared: return true
	return false

func _sweep(body: AnimatableBody3D, old: Transform3D, next: Transform3D, dt: float):
	# A physical ragdoll already collides with the animatable bodies in
	# Jolt. Hand off only a live character capsule hit by a moving surface.
	for child in body.get_children():
		if not child is CollisionShape3D or child.disabled: continue
		_contact.shape = child.shape
		_contact.transform = next * child.transform
		for hit in get_world_3d().direct_space_state.intersect_shape(_contact,16):
			var actor := hit.collider as CharacterBody3D
			if not actor: continue
			var contact := actor.global_position+Vector3.UP*.87
			contact.y = clampf(_contact.transform.origin.y,contact.y-.62,contact.y+.56)
			var local := next.affine_inverse()*contact
			var velocity := (contact-old*local)/dt
			if velocity.length() < 1.8: continue
			_impact(actor,contact,velocity)

func _impact(actor: CharacterBody3D, point: Vector3, velocity: Vector3):
	var doll
	if actor == _lab.walker:
		var full = _lab.get_node("FullBody")
		if full.in_physics_action() or (full.traversal and full.traversal.active): return
		if full.seat and full.seat.phase!=0: return
		doll = full.doll
	elif _lab.crowd:
		var index: int = _lab.crowd.people.find(actor)
		if index<0 or _lab.crowd.shove.target == actor: return
		var item: Dictionary = _lab.crowd.actors[index]
		if item.seat.phase!=0: return
		doll = item.doll
	if not doll or doll.active or not doll.can_recover(): return
	var transfer := velocity.limit_length(12.)
	doll.fall(actor.velocity.lerp(transfer,.52))
	doll.impulse(point,transfer*3.2)
