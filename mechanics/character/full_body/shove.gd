extends RefCounted

## Shared timeline for two recorded roles or a single recorded reaction.
## The two capsules follow the clip roots. No authored bone is rewritten.
const Bank = preload("bank.gd")
const PATH := "res://mechanics/character/full_body/pairs.res"
var bank: Bank
var active := false
var target: CharacterBody3D
var elapsed := 0.
var action := ""
var _roles: Array[Dictionary] = []
var _duration := 0.
var _stage: Transform3D

func _init(data: Bank):
	bank = data

static func load_bank(base: Bank) -> Bank:
	if not ResourceLoader.exists(PATH): return null
	var data := load(PATH) as Bank
	if not data or data.bones != base.bones:
		push_warning("Incompatible paired motion bank")
		return null
	return data

static func kind(speed: float, takedown: bool) -> String:
	if not takedown: return "tackle" if speed >= 2. else "shove"
	return "takedown_run" if speed >= 2. else ("takedown_walk" if speed > 1.5 else "takedown_stand")

func available(key: String) -> bool:
	return bank != null and not bank.groups.get(key,[]).is_empty()

static func _sample(role: Dictionary, time: float) -> Transform3D:
	var values: Array = role.path
	var frame := clampf(time*Bank.FPS,0.,values.size()-1.)
	var index := int(frame)
	return values[index].interpolate_with(values[mini(index+1,values.size()-1)],frame-index)

func match_pair(key: String, player: Transform3D, other: Transform3D) -> Dictionary:
	if not available(key): return {}
	var best := {}
	var cost := INF
	var actual := player.affine_inverse() * other
	for record in bank.groups[key]:
		var roles: Array = record.roles
		var interval: Vector2 = roles[0].get("search",Vector2.ZERO)
		var frames := ceili((interval.y-interval.x)*Bank.FPS)
		for frame in frames+1:
			var time := minf(interval.y,interval.x+frame/Bank.FPS)
			var a := _sample(roles[0],time)
			var b := _sample(roles[1],time)
			var relative := a.affine_inverse()*b
			var error := relative.origin.distance_squared_to(actual.origin)
			error += .25*relative.basis.z.distance_squared_to(actual.basis.z)
			if error < cost:
				best = {"time":time,"cost":error,"record":record,"key":key}
				cost = error
	return best

func begin(choice: Dictionary, actors: Array, controllers: Array, dolls := []) -> void:
	if active or choice.is_empty(): return
	action = choice.key
	elapsed = choice.time
	_duration = 0.
	var tracks: Array = choice.record.roles
	var a := _sample(tracks[0],elapsed)
	if tracks.size() == 2:
		target = actors[1]
		var b := _sample(tracks[1],elapsed)
		var heading := (a.origin-b.origin).slide(Vector3.UP)
		var actual: Vector3 = (actors[0].global_position-target.global_position).slide(Vector3.UP)
		var facing := Basis(Vector3.UP,heading.signed_angle_to(actual,Vector3.UP))
		_stage = Transform3D(facing,target.global_position-facing*b.origin)
		actors[0].add_collision_exception_with(target)
		target.add_collision_exception_with(actors[0])
	else:
		_stage = actors[0].global_transform*a.affine_inverse()
	for i in tracks.size():
		var track: Dictionary = tracks[i]
		var controller = controllers[i]
		var actor: CharacterBody3D = actors[i]
		var aligned := _stage*_sample(track,elapsed)
		_roles.append({"body":actor,"motion":controller,"track":track,
			"doll":null if dolls.is_empty() else dolls[i],"released":false,
			"start":elapsed,"delta":actor.global_position-aligned.origin,
			"turn":angle_difference(aligned.basis.get_euler().y,controller.yaw)})
		_duration = maxf(_duration,track.duration)
		controller.player.play(track.clip,(track.offset+elapsed*track.rate)*Bank.FPS,track.blend,false,false,bank)
		controller.state = action
		controller.group = "Recorded interaction"
	active = true

func needs_clock() -> bool:
	return active and _roles[0].released

func advance(dt: float, move_requested := false) -> bool:
	if not active: return false
	elapsed += dt
	var running := false
	var release_now := []
	for role in _roles:
		if role.released: continue
		var actor: CharacterBody3D = role.body
		if not is_instance_valid(actor):
			cancel()
			return false
		var c = role.motion
		var clip: Dictionary = role.track
		var time := minf(elapsed,clip.duration)
		var root := _stage*_sample(clip,time)
		var remaining := 1.-smoothstep(role.start,maxf(role.start+.001,clip.align),time)
		var destination: Vector3 = root.origin + role.delta*remaining
		c.yaw = root.basis.get_euler().y + role.turn*remaining
		actor.global_rotation.y = c.yaw
		actor.velocity = (destination-actor.global_position)/dt
		actor.move_and_slide()
		c.origin = actor.global_position
		if destination.distance_to(c.origin) > .25:
			cancel()
			return false
		c.player.evaluate(dt,(clip.offset+time*clip.rate)*Bank.FPS)
		var doll = role.doll
		if doll and doll.can_recover() and time >= clip.get("fall",INF):
			release_now.append(role)
		else:
			if doll: doll.record_motion()
			running = true
	# Finish both capsule moves first. A newly created forearm or knee
	# must never block the other actor's final authored root displacement.
	for role in release_now:
		role.doll.from_clip(dt)
		role.released = true
		for other in _roles:
			if other != role and not other.released:
				for part in role.doll.parts: part.add_collision_exception_with(other.body)
	var release: float = _roles[0].track.get("release",INF)
	if not running or elapsed >= _duration or (move_requested and elapsed >= release and _roles.back().released):
		var falling: bool = _roles[0].released
		cancel()
		return falling
	return true

func cancel() -> void:
	if not active: return
	if is_instance_valid(target) and is_instance_valid(_roles[0].body):
		_roles[0].body.remove_collision_exception_with(target)
		target.remove_collision_exception_with(_roles[0].body)
	for role in _roles:
		var actor: CharacterBody3D = role.body
		if not is_instance_valid(actor): continue
		if role.released:
			for other in _roles:
				if other == role or not is_instance_valid(other.body): continue
				for part in role.doll.parts: part.remove_collision_exception_with(other.body)
			continue
		actor.velocity = Vector3.ZERO
		actor.apply_floor_snap()
		role.motion.resume_motion(actor.global_position,actor.velocity)
	_roles.clear()
	target = null
	active = false
