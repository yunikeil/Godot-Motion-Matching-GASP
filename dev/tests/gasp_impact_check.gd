extends "res://dev/tests/gasp_test.gd"

const Pair = preload("res://mechanics/character/full_body/shove.gd")
const HitZones = preload("res://mechanics/character/full_body/hit_zones.gd")
const Pack = preload("res://dev/tools/pack_pairs.gd")
const Bank = preload("res://mechanics/character/full_body/bank.gd")
const Sample = preload("res://mechanics/character/full_body/playback.gd").Sample

# Round-trip two real excerpts through the importer in memory. These test
# tracks are never installed or registered as gameplay interactions.
func _fixture(source: Bank) -> Bank:
	var data := Bank.new()
	data.bones = source.bones
	data.chunks.append(preload("res://mechanics/character/full_body/sequences.gd").new())
	var roles := []
	for key in ["Stand_Idle_Loop","Walk_Start_F_Lfoot"]:
		var sample := Sample.new(source,key,0.,0.,false)
		var clip := Animation.new()
		clip.length = .5
		for i in data.bones.size():
			var node := NodePath("Skeleton3D:"+data.bones[i])
			var pos := clip.add_track(Animation.TYPE_POSITION_3D)
			var rot := clip.add_track(Animation.TYPE_ROTATION_3D)
			clip.track_set_path(pos,node)
			clip.track_set_path(rot,node)
			for frame in 16:
				var offset := frame*sample.stride+i*Bank.CHANNELS
				clip.position_track_insert_key(pos,frame/30.,sample.point(offset))
				clip.rotation_track_insert_key(rot,frame/30.,sample.rotation(offset))
		check(Pack.pack_clip(data,key,clip),"Importer rejected "+key)
		var track := Sample.new(data,key,0.,0.,false)
		var stage := Transform3D.IDENTITY if roles.is_empty() else Transform3D(Basis(Vector3.UP,PI),Vector3.FORWARD*.8)
		var path := []
		var first := Pack._root(track,0.)
		for frame in 16:
			var root_transform := Pack._root(track,frame/30.)
			path.append(stage*first.affine_inverse()*root_transform)
			check(absf(angle_difference(track.feature(0).x,sample.rows[frame*Bank.WIDTH].x)) < .001,"Imported root yaw")
		roles.append({"clip":key,"rate":1.,"offset":0.,"duration":.5,"align":.1,"blend":.08,"path":path})
	data.groups["test"] = [{"roles":roles}]
	return data

func test():
	var lab = preload("res://scenes/demos/npc_level.tscn").instantiate()
	root.add_child(lab)
	await frames(32)
	var body = lab.get_node("FullBody")
	var npc = lab.crowd
	var actor = npc.people[0]
	var item = npc.actors[0]
	var w = lab.walker
	for row in npc.actors:
		row.wait = 10.
		check(row.motion.motor != body.motor,"Shared motor state")
	w.position = Vector3(3.,.01,4.)
	w.rotation.y = 0.
	w.traveller.orbit.reset(0.,-.18)
	actor.position = Vector3(3.,.01,3.21)
	actor.rotation.y = PI
	await frames(45)
	var before: Vector3 = actor.position
	check(Pair.kind(1.99,false)=="shove" and Pair.kind(2.,false)=="tackle","Speed gate")
	check(Pair.kind(5.,true)=="takedown_run" and Pair.kind(1.6,true)=="takedown_walk","Takedown gate")
	var original = npc.shove
	npc.shove = Pair.new(null)
	await tap(KEY_F)
	await tap(KEY_G)
	check(not npc.shove.active and actor.position.distance_to(before)<.01,"Unrecorded interaction")
	npc.shove = original
	var pair := Pair.new(_fixture(body.bank))
	var choice := pair.match_pair("test",w.global_transform,actor.global_transform)
	check(not choice.is_empty(),"Pair selection")
	pair.begin(choice,[w,actor],[body.controller,item.motion])
	for frame in 12:
		check(pair.advance(1./60.),"Early end of pair")
		check(is_equal_approx(body.controller.player.current.frame,item.motion.player.current.frame),"Role clocks diverged")
	check(actor in w.get_collision_exceptions() and w in actor.get_collision_exceptions(),"Pair collision filter")
	for frame in 21: pair.advance(1./60.)
	check(not pair.active and w.get_collision_exceptions().is_empty() and actor.get_collision_exceptions().is_empty(),"Pair cleanup")
	actor.position = before
	await frames(20)
	var from: Vector3 = w.position+Vector3.UP*1.32
	lab.gear._trace(from,from+Vector3.FORWARD*3.)
	check(npc.last_hit_zone=="","Aim triggered impact")
	var rig: Skeleton3D = item.motion.player.rig
	for zone in ["leg_l","leg_r","arm_l","arm_r","head"]:
		var name: String = "head" if zone=="head" else ("calf" if zone.begins_with("leg") else "lowerarm")+zone.right(2)
		var spot := rig.global_transform*rig.get_bone_global_pose(rig.find_bone(name)).origin
		var ray := PhysicsRayQueryParameters3D.create(spot+Vector3.BACK*.5,spot+Vector3.FORWARD*.5,1,[w.get_rid()])
		var hit: Dictionary = npc._trace(ray)
		check(hit.get("zone","")==zone,"Expected "+zone+", hit "+str(hit.get("zone","")))
	lab.gear._trace(from,from+Vector3.FORWARD*3.,true)
	check(npc.last_hit_zone=="chest","Shot missed chest")
	if item.doll.can_recover():
		check(item.doll.parts.size()==13,"Shot did not activate all rigid bodies")
		await frames(350)
		check(not item.doll.active,"Shot did not recover")
		check(actor.collision_layer!=0 and actor.collision_mask!=0,"Missing collision after shot")
	var cap := HitZones.capsule(Vector3.UP*2.,Vector3.DOWN,Vector3.ZERO,Vector3.UP,.2)
	check(is_equal_approx(cap,.8),"Parallel ray missed cap")
	check(Input.mouse_mode==mouse,"Mouse capture")
	lab.queue_free()
	await frames(4)
	quit(1 if failed else 0)
