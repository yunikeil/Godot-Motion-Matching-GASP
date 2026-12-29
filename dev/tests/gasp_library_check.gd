extends "res://dev/tests/gasp_test.gd"

func test():
	var lib = preload("res://scenes/demos/animation_library.tscn").instantiate()
	root.add_child(lib)
	await frames(2)
	check(lib.index.size()==1879,"Wrong catalog size")
	for key in ["LookAtPOI_test_relaxed_gesture_agree_v2","M_ragdoll_getup_crouch_F","M_relaxed_ragdoll_tackle_run_F_Lfoot_A"]:
		check(lib.index.has(key),"Missing UE 5.9 sequence "+key)
	var counts := {}
	var idx := 0
	for label in lib.index:
		var pair: Array = lib.index[label]
		var bank = lib.bank_for(pair[0])
		check(bank.features.has(pair[1]),"Missing key "+label)
		if not bank.features.has(pair[1]): break
		check(bank.bones==lib.bank_for("neutral").bones,"Different bone order")
		check(bank.unpack(pair[1]).size()==bank.count(pair[1])*bank.bones.size()*7,"Broken sample "+label)
		if not counts.has(pair[0]):
			counts[pair[0]]=0
			lib.select(idx)
			await frames(4)
			check(lib.player.current.key==pair[1],"Selection failed")
		counts[pair[0]]+=1
		idx+=1
	lib.filter_clips("relaxed")
	check(lib.clips.item_count>400,"Relaxed set unavailable")
	print("Decoded library ",counts)
	lib.queue_free()
	await frames(3)
	quit(1 if failed else 0)
