extends Node3D
const Source = preload("npc_level.json")
const Seat = preload("res://mechanics/character/full_body/bench_action.gd")
const Controller = preload("res://mechanics/character/full_body/controller.gd")
const Impact = preload("res://mechanics/character/full_body/impact_response.gd")
const Shove = preload("res://mechanics/character/full_body/shove.gd")
var shove: Shove
const Doll = preload("res://mechanics/character/full_body/active_ragdoll.gd")
const HitZones = preload("res://mechanics/character/full_body/hit_zones.gd")
var _request := ""
var last_hit_zone := ""
const Bench = preload("bench.res")
var slots: Array[Marker3D] = []
var people: Array[CharacterBody3D] = []
var actors := []
var lab
var player_action := Seat.new()
var rng := RandomNumberGenerator.new()

var _participants := []

func setup(scene, participants := []):
	_participants = participants
	lab = scene
	rng.seed = 57
	lab.get_node("FullBody").seat = player_action
	if not _participants.is_empty():
		_spawn.call_deferred()
		return
	for row in Source.data.benches:
		var b := StaticBody3D.new()
		b.position = Vector3(row[0],0.,row[1])
		b.rotation.y = deg_to_rad(row[2])
		add_child(b)
		var surface := MeshInstance3D.new()
		surface.mesh = Bench
		surface.basis = Basis(Vector3.UP,PI*.5)*Basis(Vector3.RIGHT,-PI*.5)
		b.add_child(surface)
		var shape := CollisionShape3D.new()
		shape.shape = surface.mesh.create_trimesh_shape()
		shape.transform = surface.transform
		b.add_child(shape)
		for offset in [-.45,.45]:
			var point := Marker3D.new()
			point.position.x = offset
			b.add_child(point)
			slots.append(point)
	_spawn.call_deferred()

func _spawn():
	var source = lab.get_node("FullBody")
	shove = Shove.new(Shove.load_bank(source.bank))
	source.move_action = _move_action
	lab.gear.shot_query = _trace
	lab.gear.struck.connect(_impact)
	for row in (Source.data.agents if _participants.is_empty() else _participants):
		var agent := CharacterBody3D.new()
		agent.collision_layer = 2
		agent.collision_mask = 3
		agent.position = Vector3(row[0],row[3] if row.size()>3 else .02,row[1])
		agent.rotation.y = deg_to_rad(row[2])
		add_child(agent)
		var shape := CollisionShape3D.new()
		shape.shape = source.lab.walker.capsule.duplicate()
		shape.position.y = .87
		agent.add_child(shape)
		var model := Node3D.new()
		add_child(model)
		var mesh = source.skin.instantiate()
		mesh.rotation.y = PI
		model.add_child(mesh)
		var rig = mesh.find_child("Skeleton3D",true,false)
		var c := Controller.new(source.bank,rig,source.motor.duplicate(),source.motion_settings)
		people.append(agent)
		var demo := _participants.is_empty() and people.size()==1 and shove.available("tackle")
		if demo:
			agent.position = Vector3(0.,.02,-5.)
			agent.rotation.y = PI
		actors.append({"doll":Doll.new(agent,model,c),"reaction":Impact.new(shove.bank),"zones":HitZones.new(rig),"model":model,"motion":c,"seat":Seat.new(),"target":agent.position,"wait":INF if not _participants.is_empty() else (12. if demo else rng.randf_range(.2,3.)),"time":0.,"point":null,"cooldown":0.})

func _nearest(pos: Vector3, limit: float) -> Marker3D:
	var choice: Marker3D
	for slot in slots:
		if slot.get_meta("occupied",false): continue
		var distance := pos.distance_to(slot.global_position)
		if distance < limit:
			limit = distance
			choice = slot
	return choice

func request_shove() -> void:
	_request_action(false)

func request_takedown() -> void:
	_request_action(true)

func _request_action(takedown: bool):
	if not shove or shove.active: return
	if not _free():
		lab.get_node("Caption").say("Stand or run with empty hands",1.3)
		return
	_request = Shove.kind(lab.walker.velocity.slide(Vector3.UP).length(),takedown)
	if not shove.available(_request):
		lab.get_node("Caption").say("No recorded %s clip installed" % _request.replace("_"," "),2.)
		_request = ""

func cancel_pair():
	_request = ""
	if shove: shove.cancel()

func _free() -> bool:
	var w = lab.walker
	var body = lab.get_node("FullBody")
	return player_action.phase==Seat.Phase.FREE and w.is_on_floor() and not body.low \
			and not body.traversal.active and not w.crouch_slide.active \
			and not lab.gear.loadout.current and not lab.gear.loadout.requested

func _can_touch(i: int, frame: Transform3D) -> bool:
	var a := people[i]
	if actors[i].seat.phase != Seat.Phase.FREE or actors[i].reaction.action.active or actors[i].doll.active: return false
	var offset := a.global_position-frame.origin
	if not a.is_on_floor() or absf(offset.y) > .5 or offset.length() > 2.: return false
	if offset.slide(Vector3.UP).normalized().dot(-frame.basis.z) < .5: return false
	var ray := PhysicsRayQueryParameters3D.create(frame.origin+Vector3.UP*1.35,
			a.global_position+Vector3.UP*1.3,lab.walker.collision_mask,[lab.walker.get_rid()])
	return get_world_3d().direct_space_state.intersect_ray(ray).get("collider")==a

func _move_action(dt: float) -> bool:
	if shove.active: return shove.advance(dt,lab.walker.travel_requested)
	if _request.is_empty(): return false
	var key := _request
	_request = ""
	if not _free(): return false
	var body = lab.get_node("FullBody")
	var frame: Transform3D = lab.walker.global_transform
	frame.basis = Basis(Vector3.UP,body.controller.yaw)
	var best := {}
	var index := -1
	for i in people.size():
		if not _can_touch(i,frame): continue
		var candidate := shove.match_pair(key,frame,actors[i].model.global_transform)
		if not candidate.is_empty() and candidate.cost < best.get("cost",INF):
			best = candidate
			index = i
	if index < 0:
		lab.get_node("Caption").say("Face someone within two metres",1.3)
		return false
	actors[index].wait = .5
	shove.begin(best,[lab.walker,people[index]],[body.controller,actors[index].motion],[body.doll,actors[index].doll])
	return shove.advance(dt)

func _trace(query: PhysicsRayQueryParameters3D) -> Dictionary:
	# Leave props and walls in the physics ray. Test the articulated
	# silhouettes only up to the nearest solid obstruction.
	var original := query.exclude
	var excluded := original.duplicate()
	for agent in people: excluded.append(agent.get_rid())
	query.exclude = excluded
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	query.exclude = original
	var limit := query.from.distance_to(hit.get("position",query.to))
	var direction := query.from.direction_to(query.to)
	for i in people.size():
		if actors[i].doll.active: continue
		var zones: HitZones = actors[i].zones
		var result := zones.trace(query.from,direction,limit)
		if result.is_empty(): continue
		limit = query.from.distance_to(result.position)
		hit = result
		hit.collider = people[i]
	return hit

func _impact(other: Object, point: Vector3, direction: Vector3) -> void:
	if other is RigidBody3D:
		for actor in actors:
			if other in actor.doll.parts:
				actor.doll.impulse(point,direction*15.,Doll.ZONES[actor.doll.parts.find(other)])
				return
		return
	if not other is CharacterBody3D: return
	var index := people.find(other)
	if index < 0: return
	last_hit_zone = lab.gear.hit_zone
	if shove.target == other: return
	var item: Dictionary = actors[index]
	if item.doll.active: return
	if item.seat.phase != Seat.Phase.FREE:
		if not item.doll.can_recover(): return
		item.seat.cancel(other)
		item.cooldown = 5.
	if item.reaction.hit(other,item.motion,point,last_hit_zone): return
	if item.doll.can_recover():
		item.doll.fall(other.velocity.slide(Vector3.UP)*.6+direction*.9,last_hit_zone)
		item.doll.impulse(point,direction*16.,last_hit_zone)
		item.wait = .7

func interact():
	if shove and shove.active: return
	if player_action.phase!=Seat.Phase.FREE:
		player_action.leave()
		return
	var w = lab.walker
	var body = lab.get_node("FullBody")
	if not w.is_on_floor() or body.traversal.active or w.crouch_slide.active: return
	var target := _nearest(w.global_position,3.)
	if target==null:
		lab.get_node("Caption").say("E  ·  Move closer to an empty seat",1.5)
		return
	lab._crouch_toggled = false
	lab.gear.loadout.select(&"")
	player_action.enter(w,body.controller,target,Source.data.entries)

func _physics_process(dt: float):
	if not lab: return
	if shove and shove.needs_clock(): shove.advance(dt)
	for i in people.size():
		var a := people[i]
		var item: Dictionary = actors[i]
		var c: Controller = item.motion
		var motor = c.motor
		var reaction: Impact = item.reaction
		if item.doll.active:
			item.doll.move(dt)
			item.doll.pose()
			continue
		# Keep movement and interaction timing at the physics rate. Only
		# sample fewer optional poses for distant walkers, with hysteresis.
		var limit := c.settings.sparse_distance
		var margin := minf(limit*.5,c.settings.distance_margin)
		var viewer_distance := a.global_position.distance_to(lab.walker.global_position)
		c.sparse = limit > 0. and viewer_distance > limit + (-margin if c.sparse else margin)
		var seat: Seat = item.seat
		item.cooldown -= dt
		c.strafe_limit = 0.
		if shove.target == a:
			item.model.global_transform = Transform3D(Basis(Vector3.UP,c.yaw),c.origin)
			continue
		if reaction.action.advance(dt):
			item.model.global_transform = Transform3D(Basis(Vector3.UP,c.yaw),c.origin)
			continue
		if seat.phase!=Seat.Phase.FREE:
			if seat.phase==Seat.Phase.SEATED:
				item.wait -= dt
				if item.wait<=0.: seat.leave()
			seat.advance(dt,a,c,false,false)
			if seat.phase==Seat.Phase.FREE:
				item.cooldown = 5.
				item.wait = 0.
				item.time = 0.
		else:
			item.time -= dt
			item.wait = INF if not _participants.is_empty() else item.wait-dt
			if item.wait<=0. and item.time<=0.:
				var point := _nearest(a.position,10.) if item.cooldown<=0. else null
				item.point = point
				if point:
					item.target = point.to_global(Vector3(0.,0.,-1.6))
				else:
					item.target = Vector3(0.,0.,-8.)+Vector3.FORWARD.rotated(Vector3.UP,rng.randf()*TAU)*rng.randf_range(1.,10.)
				item.time = 10.
			var dir := Vector3.ZERO
			if item.wait<=0.:
				var distance: Vector3 = (item.target-a.position).slide(Vector3.UP)
				if distance.length()>.32:
					dir = distance.normalized()
					if a.is_on_wall():
						dir = dir.slide(a.get_wall_normal()).normalized()
				else:
					item.time = 0.
					item.wait = 3.
					if item.point and seat.enter(a,c,item.point,Source.data.entries):
						item.wait = 5.
						continue
			a.velocity = motor.advance(a.velocity.slide(Vector3.UP),dir,motor.walk,dt)+Vector3.DOWN*.3
			a.move_and_slide()
			if not dir.is_zero_approx(): a.rotation.y = atan2(-dir.x,-dir.z)
			c.update(dt,a.position,a.rotation.y,a.velocity.slide(Vector3.UP),dir*motor.walk,false,-1.,0.,0.)
		item.model.global_transform = Transform3D(Basis(Vector3.UP,c.yaw),c.origin)
