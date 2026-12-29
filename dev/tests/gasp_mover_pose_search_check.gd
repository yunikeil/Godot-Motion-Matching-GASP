extends "res://dev/tests/gasp_test.gd"
const MoverPoseSearch = preload("res://mechanics/character/full_body/mover_pose_search.gd")
const Search = preload("res://mechanics/character/full_body/search.gd")
const Mover = preload("res://mechanics/character/full_body/mover.gd")
const Playback = preload("res://mechanics/character/full_body/playback.gd")

func test():
	var library := load("res://mechanics/character/full_body/library.res") as Search.Bank
	var bank := load("res://mechanics/character/full_body/neutral.res") as Search.Bank
	var search := Search.new(bank,Mover.new())
	var index := MoverPoseSearch.new(library)
	check(index.databases.size()==6,"Missing Mover chooser databases")
	var sample := Playback.Sample.new(library,"M_Relaxed_Sprint_Loop_F",8.,.1,true)
	sample.blend_age = .4
	search.pose.resize(Search.Bank.WIDTH)
	for i in Search.Bank.WIDTH: search.pose[i] = sample.feature(i)
	for tick in 18:
		var point := Vector3.FORWARD * (tick * 7. / 60.)
		var velocity := Vector3.FORWARD * 7.
		search.motor.update_trajectory(1. / 60., point, 0., velocity,
				Vector3.FORWARD, 7., false, -1., Vector3.UP)
		search.predict(1. / 60., point, 0., velocity, velocity, 0.)
	var count := 0
	var entries := 0
	for name in index.databases:
		var db: Dictionary = index.databases[name]
		var keys := PackedStringArray(db.clips.keys())
		for key in keys:
			var clip: Dictionary = db.clips[key]
			check(clip.rows.size()==clip.indices.size()*db.channels.size(),"Broken index "+key)
			check(library.features.has(key) or bank.features.has(key.trim_prefix("M_Neutral_")),"Missing clip "+key)
			count += 1
			entries += clip.indices.size()
		var result := index.choose(keys,search,[sample],name)
		check(not result.is_empty(),"No valid pose "+name)
		if result.is_empty(): continue
		check(result.key in keys and result.database==name and is_finite(result.cost),"Invalid winner "+name)
		check(roundi(result.frame*db.fps/30.) in db.clips[result.key].indices,"Selected blocked pose "+result.key)
		print(name," ",result.key," ",result.frame," ",result.cost)
	check(count==356 and entries>0,"Incomplete Mover chooser")
	var serial := search.search_serial
	check(index.choose(["not_in_chooser"],search,[]).is_empty() and serial==search.search_serial,"Unexpected fallback")
	var phase := index.choose([sample.key],search,[sample])
	check(not phase.is_empty() and absf(phase.frame-sample.frame)<=.5,"Lost loop phase")
	print("Mover: ",count," clips, ",entries," valid entries")
	quit(1 if failed else 0)
