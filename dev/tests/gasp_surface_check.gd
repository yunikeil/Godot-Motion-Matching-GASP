extends "res://dev/tests/gasp_test.gd"
const Surface = preload("res://integrations/surface_lab.gd")
const Field = preload("res://mechanics/ground/contact_field.gd")
const Contacts = preload("res://mechanics/ground/sole_contacts.gd")

func _field_checks() -> void:
	var field := Field.new()
	var point := Vector2(-.625,.625)
	field.boot(point,Vector2.UP,true,1.)
	field.refresh(point)
	var pressed := field.sample(point)
	check(pressed.r>.5 and field.sample(point+Vector2.RIGHT*.12).r==0.,"Bad boot shape or tile seam")
	check(field.sample(point+Vector2.UP*.10).r>.45,"Boot did not follow its axis")
	check(field.fine.image.get_width()==320 and field.coarse.image.get_width()==256,"Unexpected clipmap resolution")
	check(field.coarse.image.get_pixel(128,128).r>.1,"No medium range contact")
	var uploads := field.fine.uploads
	field.refresh(point)
	check(field.fine.uploads==uploads,"Idle texture uploaded again")
	field.refresh(Vector2(30.,-30.))
	check(field.fine.image.get_pixel(160,160).r==0.,"Stale texture after teleport")
	field.refresh(point)
	check(field.fine.image.get_pixel(160,160).r==pressed.r,"Lost a previous imprint")
	field.sweep(Vector2(-.7,-.3),Vector2(.7,-.3),.115,.88)
	for i in 70:
		check(field.sample(Vector2(-.7+i*.02,-.3)).r>.8,"Interrupted swept path")

func _prone_checks(source: Skeleton3D) -> void:
	var rig := Skeleton3D.new()
	root.add_child(rig)
	for id in source.get_bone_count():
		rig.add_bone(source.get_bone_name(id))
		rig.set_bone_parent(id,source.get_bone_parent(id))
		rig.set_bone_rest(id,source.get_bone_rest(id))
	rig.reset_bone_poses()
	rig.position.y = .12
	var contacts := Contacts.new(rig)
	var field := Field.new()
	contacts.sweep.connect(field.sweep)
	contacts.sample(false,false,Vector3.ZERO)
	rig.position.x = .18
	contacts.sample(false,false,Vector3.ZERO)
	var pelvis := rig.get_bone_global_pose(rig.find_bone("pelvis")).origin
	check(field.sample(Vector2(pelvis.x+.09,pelvis.z)).r>.5,"Prone body did not sweep")
	rig.position.x = 6.
	contacts.sample(false,false,Vector3.ZERO)
	check(field.sample(Vector2(pelvis.x+3.,pelvis.z)).r==0.,"Teleport dragged the body")
	rig.queue_free()

func test():
	_field_checks()
	var lab = preload("res://scenes/demos/npc_level.tscn").instantiate()
	root.add_child(lab)
	await frames(32)
	var sample: Surface = lab.surfaces
	var floor_node := lab.get_node("Floor/Grid") as MeshInstance3D
	var collision := lab.get_node("Floor/Ground") as CollisionShape3D
	var shape := collision.shape
	var rig: Skeleton3D = lab.get_node("FullBody").rig
	var skin := rig.find_children("*","MeshInstance3D",true,false)[0] as MeshInstance3D
	var overlay := skin.material_overlay
	_prone_checks(rig)
	check(not sample.is_physics_processing() and sample.field==null,"Default mode ran surface work")
	# Run parallel to the crowd, clear of the benches and other capsules.
	lab.walker.position = Vector3(14.,.01,8.)
	lab.walker.reset_momentum()
	await frames(12)
	await tap(KEY_F6)
	check(sample.mode==Surface.Mode.SNOW and not floor_node.visible,"Snow toggle failed")
	var snow := sample.field
	press(KEY_W,true)
	await frames(90)
	check(sample.boot_count>=3 and sample.boot_count<20 and sample.crowd_count>0,"Expected separate player and NPC footprints")
	check(sample._view._anchors[0].w>0. and skin.material_overlay!=overlay,"Missing player coating")
	print("Snow boot impressions, player ",sample.boot_count," NPC ",sample.crowd_count," active tiles ",snow.tiles.size())
	await tap(KEY_C)
	await frames(28)
	press(KEY_W,false)
	check(sample.swept_count>0,"Missing slide marks")
	await tap(KEY_F6)
	check(sample.mode==Surface.Mode.MUD and sample.field!=snow,"Mud mixed with snow")
	press(KEY_W,true)
	var wet := false
	for tick in 68:
		await physics_frame
		wet = wet or Array(sample._view._rings).any(func(r): return r.w>0.)
	press(KEY_W,false)
	check(wet,"No wet contacts")
	await tap(KEY_F6)
	check(sample.mode==Surface.Mode.DEFAULT and floor_node.visible and skin.material_overlay==overlay,"Default appearance not restored")
	check(not sample.is_physics_processing() and collision.shape==shape and not collision.disabled,"Floor or processing state changed")
	await tap(KEY_F6)
	check(sample.field==snow and not snow.tiles.is_empty(),"Mode switch discarded history")
	print("Swept body marks ",sample.swept_count," texture uploads ",snow.fine.uploads,"/",snow.coarse.uploads)
	check(mouse==Input.mouse_mode,"Mouse capture")
	lab.queue_free()
	await frames(3)
	quit(1 if failed else 0)
