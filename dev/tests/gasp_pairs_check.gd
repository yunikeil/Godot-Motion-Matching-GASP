extends "res://dev/tests/gasp_test.gd"

const Action = preload("res://mechanics/character/full_body/shove.gd")
const Doll = preload("res://mechanics/character/full_body/active_ragdoll.gd")

func test():
	if not ResourceLoader.exists(Action.PATH):
		print("No local paired motion bank. The base install is covered by gasp_impact_check.")
		quit(0)
		return
	if "--all-pairs" in OS.get_cmdline_user_args():
		var bank := load(Action.PATH) as Action.Bank
		for action in ["tackle","shove","takedown_stand","takedown_run","takedown_walk"]:
			for record in bank.groups.get(action,[]):
				await _sample_pair(action,record)
		quit(1 if failed else 0)
		return
	var lab = preload("res://scenes/demos/npc_level.tscn").instantiate()
	root.add_child(lab)
	await frames(32)
	var body = lab.get_node("FullBody")
	var npc = lab.crowd
	var actor = npc.people[0]
	var item = npc.actors[0]
	var w = lab.walker
	for row in npc.actors: row.wait = 35.
	for key in ["tackle","shove","takedown_stand","takedown_run","takedown_walk"]:
		check(npc.shove.available(key),"Missing "+key)
		for record in npc.shove.bank.groups.get(key,[]):
			check(record.roles[1].fall < record.roles[1].duration,"No victim release "+record.asset)
			if key == "tackle": check(record.roles[0].fall < record.roles[0].duration,"No attacker release")
	# Enter a live run. Stop sending movement commands after the input
	# event so recovery chooses one of the recorded stationary exits.
	press(KEY_W,true)
	for i in 100:
		await frames(1)
		if w.position.z < -3.1: break
	check(w.velocity.length() >= 2.,"Failed to run towards demo actor")
	await tap(KEY_F)
	press(KEY_W,false)
	check(npc.shove.active and npc.shove.action=="tackle","Running F did not select a tackle")
	print("Tackle ",body.controller.player.current.key," ",item.motion.player.current.key)
	check(body.controller.player.current.key.ends_with("_A"),"Incorrect attacker role")
	check(item.motion.player.current.key.ends_with("_V"),"Incorrect victim role")
	var both_fell := false
	var framed := 0
	var grounded := false
	var recovered := false
	var minimum := INF
	var max_head_step := 0.
	var previous := Vector3.INF
	var max_knee := 0.
	var max_elbow := 0.
	for frame in 390:
		await frames(1)
		if item.doll.active and body.doll.active: both_fell = true
		for doll in [item.doll, body.doll]:
			if doll.parts.is_empty(): continue
			max_knee = maxf(max_knee,_off_axis(doll,"calf"))
			max_elbow = maxf(max_elbow,_off_axis(doll,"lowerarm"))
		if body.doll.phase == Doll.Phase.DOWN:
			var camera: Camera3D = lab.camera_presets.active_camera()
			var pelvis: Vector3 = body.doll.parts[0].global_position
			if camera and not camera.is_position_behind(pelvis):
				var pixel := camera.unproject_position(pelvis)
				if root.get_visible_rect().has_point(pixel): framed += 1
		if item.doll.phase == Doll.Phase.DOWN:
			grounded = true
			minimum = minf(minimum,item.doll.parts[0].global_position.y)
		if item.doll.phase == Doll.Phase.RISE and body.doll.phase == Doll.Phase.RISE: recovered = true
		var point: Vector3 = body.rig.global_transform*body.rig.get_bone_global_pose(body.rig.find_bone("head")).origin
		if previous.is_finite(): max_head_step = maxf(max_head_step,previous.distance_to(point))
		previous = point
		if recovered and not item.doll.active and not body.doll.active: break
	print("Both fell ",both_fell,", minimum hip body ",minimum,", maximum player head step ",max_head_step)
	print("Peak lateral drift in degrees, knee ",max_knee,", elbow ",max_elbow)
	check(max_knee < 20. and max_elbow < 20.,"Lateral joint rotation during contact")
	check(framed>10,"Fallen player outside the gameplay camera")
	check(both_fell and grounded and recovered,"Incomplete collision or recovery")
	check(minimum > .04 and minimum < .55,"Hip did not contact ground")
	check(max_head_step < .35,"Abrupt pose change during tackle")
	check(not body.doll.active and not item.doll.active and not npc.shove.active,"Permanent physics state")
	check(w.get_collision_exceptions().is_empty() and actor.get_collision_exceptions().is_empty(),"Old collision exceptions")
	check(w.collision_mask==3 and actor.collision_layer==2,"Collision filters not restored")
	await tap(KEY_R)
	await frames(14)
	actor.position = Vector3(0.,.01,-.8)
	actor.rotation.y = PI
	item.wait = 20.
	await frames(15)
	await tap(KEY_G)
	check(npc.shove.active and npc.shove.action=="takedown_stand","Stationary G did not select a takedown")
	await frames(102)
	check(item.doll.active and not body.doll.active,"Takedown release")
	await tap(KEY_R)
	check(not npc.shove.active and w.get_collision_exceptions().is_empty(),"Reset did not release pair")
	await frames(16)
	await tap(KEY_K)
	check(body.doll.parts.size()==13 and w.collision_layer==0,"Manual fall")
	await tap(KEY_R)
	await frames(10)
	check(not body.doll.active and w.collision_layer!=0 and w.is_on_floor(),"Manual reset")
	check(mouse==Input.mouse_mode,"Mouse capture")
	lab.queue_free()
	await frames(4)
	for row in [[0.,KEY_F,"shove"],[1.7,KEY_G,"takedown_walk"],[4.5,KEY_G,"takedown_run"]]:
		await _interaction(row[0],row[1],row[2])
	for intent in ["run","walk","crouch"]: await _exit_to(intent)
	for zone in ["leg_l","arm_r","head"]: await _shot(zone)
	check(mouse==Input.mouse_mode,"Mouse capture during recovery")
	quit(1 if failed else 0)

# Measure the visible hinge axis, including any error left by the physics
# solver. A single Euler component can wrap by 180 degrees during a fall.
func _off_axis(doll: Doll, limb: String) -> float:
	var peak := 0.
	var neutral: Vector3 = Doll.LIMITS[limb][0]
	var axis := Basis.from_euler(neutral*(PI/180.),EULER_ORDER_ZYX).z
	for side in ["_l","_r"]:
		var id := doll._rig.find_bone(limb+side)
		var pose := doll._rig.get_bone_pose_rotation(id)
		peak = maxf(peak,rad_to_deg(axis.angle_to(pose*Vector3.BACK)))
	return peak

func _level():
	var lab = preload("res://scenes/demos/npc_level.tscn").instantiate()
	root.add_child(lab)
	await frames(36)
	for actor in lab.crowd.actors: actor.wait = 35.
	return lab

func _interaction(speed: float, key: Key, expected: String):
	var lab = await _level()
	var npc = lab.crowd
	var actor = npc.actors[0]
	var w = lab.walker
	w.position = Vector3(0.,.01,-4.2 if speed==0. else -3.4)
	w.rotation.y = 0.
	w.traveller.orbit.reset(0.,-.18)
	await frames(15)
	w.velocity = Vector3.FORWARD*speed
	await tap(key)
	check(npc.shove.active and npc.shove.action==expected,"Action selection "+expected)
	var fell := false
	for i in 445:
		await frames(1)
		if actor.doll.active: fell = true
		if fell and not actor.doll.active and not npc.shove.active: break
	print(expected," recovery ",actor.doll._rise.get("clip"))
	check(fell and not actor.doll.active and not npc.shove.active,"Incomplete "+expected)
	check(w.get_collision_exceptions().is_empty(),"Stale exclusion after "+expected)
	lab.queue_free()
	await frames(4)

func _exit_to(intent: String):
	var lab = await _level()
	var body = lab.get_node("FullBody")
	lab.walker.position = Vector3(3.,.01,4.)
	lab.walker.traveller.orbit.reset(0.,-.18)
	await frames(18)
	body.normal_run = intent=="run"
	await tap(KEY_K)
	await frames(32)
	check(body.doll.active,"K did not start a fall")
	if intent == "crouch": await tap(KEY_C)
	else: press(KEY_W,true)
	for i in 445:
		await frames(1)
		if not body.doll.active: break
	print(intent," recovery ",body.doll._rise.get("clip"))
	check(not body.doll.active and intent in body.doll._rise.get("clip",""),"Wrong exit to "+intent)
	press(KEY_W,false)
	lab.queue_free()
	await frames(4)

func _shot(zone: String):
	var lab = await _level()
	var item = lab.crowd.actors[0]
	var rig: Skeleton3D = item.motion.player.rig
	var bone := "head" if zone=="head" else ("calf_l" if zone=="leg_l" else "lowerarm_r")
	var spot := rig.global_transform*rig.get_bone_global_pose(rig.find_bone(bone)).origin
	lab.gear._trace(spot+Vector3.BACK*.5,spot+Vector3.FORWARD*.5,true)
	check(item.doll._weak==zone and item.doll.parts.size()==13,"Incorrect physical response to "+zone)
	for i in 445:
		await frames(1)
		if not item.doll.active: break
	check(not item.doll.active and not item.doll._rise.is_empty(),"No recovery after shot to "+zone)
	lab.queue_free()
	await frames(4)

# Optional --all-pairs pass. Start from the middle of each recorded search
# window and use the exact relative root transforms for the two actors.
func _sample_pair(key: String, record: Dictionary):
	var lab = await _level()
	var a = lab.walker
	var b = lab.crowd.people[0]
	var body = lab.get_node("FullBody")
	var item = lab.crowd.actors[0]
	var npc = lab.crowd
	var start: float = (record.roles[0].search.x+record.roles[0].search.y)*.5
	var attacker := Action._sample(record.roles[0],start)
	var defender := Action._sample(record.roles[1],start)
	a.global_position = Vector3(3.,.01,2.)
	a.rotation.y = 0.
	a.traveller.orbit.reset(0.,-.18)
	b.global_transform = a.global_transform*attacker.affine_inverse()*defender
	await frames(12)
	npc.shove.begin({"key":key,"time":start,"record":record},[a,b],[body.controller,item.motion],[body.doll,item.doll])
	var fell := false
	var maximum := Vector2.ZERO
	var bad_pose := false
	var player_fell := false
	for i in 430:
		await frames(1)
		if item.doll.active: fell = true
		if body.doll.active: player_fell = true
		for d in [body.doll,item.doll]:
			if d.parts.is_empty(): continue
			if not d.parts[0].global_position.is_finite(): bad_pose = true
			# Allow the physics solver to settle after the recorded handoff.
			if d._elapsed < .08: continue
			maximum = maximum.max(Vector2(_off_axis(d,"calf"),_off_axis(d,"lowerarm")))
		if fell and not item.doll.active and not body.doll.active and not npc.shove.active: break
	var ok: bool = fell and not bad_pose and not item.doll.active and not npc.shove.active and not body.doll.active
	print(record.asset," ",maximum," ",ok)
	check(ok,"Failed "+record.asset)
	if key == "tackle": check(player_fell,"Missing attacker handoff "+record.asset)
	check(maximum.x < 35. and maximum.y < 35.,"Excessive lateral rotation "+record.asset)
	check(body.doll._constraints.is_empty() and item.doll._constraints.is_empty(),"Leaked physics joints")
	lab.queue_free()
	await frames(4)
