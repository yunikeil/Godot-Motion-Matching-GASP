extends "res://dev/tests/gasp_test.gd"
const Search = preload("res://mechanics/character/full_body/search.gd")
const Motor = preload("res://mechanics/character/full_body/motor.gd")

func test():
	var bank := load("res://mechanics/character/full_body/neutral.res") as Search.Bank
	var search := Search.new(bank,Motor.new())
	var schema := search._schema
	if not schema:
		check(false,"Rebuild pose_schema.res with the local installer")
		quit(1)
		return
	if schema.source_engine!="5.9":
		check(false,"Expected the UE 5.9 Pose Search resource. Rebuild sample data.")
		quit(1)
		return
	check(bank.bones.size()==91 and "props_root" in bank.bones and "prop_01" in bank.bones and "poi" in bank.bones,
		"Pose schema requires the complete UE 5.9 animation rig")
	check(schema.databases.size()==51 and schema.schemas.size()==4,"Incomplete UE CMC export")
	check(schema.rules.Dense.size()==35 and schema.rules.Sparse.size()==35,"Incomplete chooser")
	check(schema.metadata_version==1 and schema.metadata.size()==718,"Missing per-asset notifications")
	check(schema.trajectory_index_version==Search.Schema.TRAJECTORY_INDEX_VERSION,"Rebuild the CMC trajectory index")
	var stop: Dictionary = schema.metadata["Run_Stop_F_Rfoot"]
	check(stop.indexed[0]==21 and not stop.blocked[27] and stop.blocked[28],"Stop trigger boundaries")
	var probe := Search.new(bank,Motor.new())
	probe.predict(1./60.,Vector3.ZERO,0.,Vector3.ZERO,Vector3.ZERO,0.)
	probe.database("Stand_Run_Stops",5.)
	probe.choose(["Run_Stop_F_Rfoot"])
	check(probe.frame>=21 and probe.frame<=27,"Excluded or blocked stop frame")
	probe.track("Run_Stop_F_Rfoot",23.,"Stand_Run_Stops")
	var recent: Dictionary = probe._recent[probe.active_database+"/Run_Stop_F_Rfoot"]
	check(is_inf(probe._penalty(recent,23)) and probe._penalty(recent,24)==0.,"Wrong reselection window")
	var target := probe._vectors()
	for slot in probe._db.continuing_slots:
		check(target[slot]==probe._rows("Run_Stop_F_Rfoot")[23*Search.Schema.WIDTH+slot],"Wrong continuing pose")
	var transition := probe._rows("Transition_Walk_to_Sprint_Lfoot")
	check(transition[93*Search.Schema.WIDTH+1].length()>4.8,"Truncated sprint prediction at end of asset")
	var specific := 0
	var seen := {}
	search.predict(1./60.,Vector3.ZERO,0.,Vector3.ZERO,Vector3.ZERO,0.)
	for lod in ["Dense","Sparse"]:
		search.sparse = lod=="Sparse"
		for rule in schema.rules[lod]:
			var name: String = rule.database
			var label := name.trim_prefix("PSD_Dense_").trim_prefix("PSD_Sparse_")
			var speed := 0. if label.ends_with("Idles") else 7.
			# UE deliberately uses opposite IsPivoting predicates on the
			# dense and sparse crouch rows. Exercise each authored branch.
			var flags := {}
			if name=="PSD_Sparse_Crouch_Walk_Pivots":
				search.database(label,speed)
				check(search.active_database=="PSD_Dense_Crouch_Walk_Pivots","Invalid crouch pivot fallback")
				flags.IsPivoting = false
			var keys := search.database(label,speed,1.3,flags)
			check(search.active_database==name,"Wrong chooser branch for %s / %s"%[lod,name])
			if seen.has(name): continue
			seen[name] = true
			var db: Dictionary = schema.databases[name]
			var code: String = db.normalization+db.schema
			if name not in schema.sets[db.normalization]:
				code += name
				specific += 1
			check(code==db.profile and schema.coefficients.has(code),"Missing profile "+code)
			var dev: PackedFloat64Array = schema.deviations[code]
			var coeffs: PackedFloat64Array = schema.coefficients[code]
			check(dev.size()==Search.Schema.WIDTH and coeffs.size()==dev.size(),"Invalid feature width")
			if db.schema!="PSS_Jump": check(dev[10]==dev[11],"Ground foot group split")
			for v in coeffs: check(is_finite(v) and v>=0.,"Unsafe weight in "+name)
			search.settings.use_bounds = false
			search.settings.use_native = false
			search.choose(keys,0,20,0)
			var expected := [search.result,search.frame,search.best_cost]
			search.settings.use_bounds = true
			search.settings.use_native = true
			search.choose(keys,0,20,0)
			check([search.result,search.frame,search.best_cost]==expected,"Search mismatch for "+name)
	check(seen.size()==51 and specific==10 and schema.coefficients.size()==16,"UE 5.9 database coverage")
	print("UE ",schema.source_engine,", ",seen.size()," databases, ",schema.coefficients.size()," profiles")
	search.sparse = false
	var state := {"MovementMode":0,"MovementState":1,"Stance":0,"Gait":1,"Speed2D":420.}
	check(schema.eligible(state,false)==PackedStringArray(["PSD_Dense_Stand_Run_Loops"]),"Run chooser")
	state.IsPivoting = true
	check("PSD_Sparse_Stand_Run_Pivots" in schema.eligible(state,true),"Pivot column ignored")
	state.JustLanded_Heavy = true
	check(schema.eligible(state,true)==PackedStringArray(["PSD_Dense_Stand_Run_Lands_Heavy"]),"Sparse landing shared database")
	state = {"MovementMode":1,"TimeToLand":1.3}
	check("PSD_Dense_Jumps_Far" in schema.eligible(state,true),"Long air chooser")
	state.TimeToLand = 1.1
	check("PSD_Dense_Jumps_Far" not in schema.eligible(state,true),"Time to land ignored")
	var dense := search.database("Stand_Run_Loops")
	var dense_weights := search._weights()
	search.sparse = true
	var sparse := search.database("Stand_Run_Loops")
	check(sparse.size()<dense.size() and "Run_Loop_F_L_20" not in sparse,"Sparse roster ignored")
	check(search._weights()!=dense_weights,"Normalization set ignored")
	check(search._db.normalization=="PSN_Sparse_All","Sparse normalization")
	check(not search.improve("Run_Loop_F",0,["Run_Loop_F"]),"Disabled reselection")
	var other := Search.new(bank,Motor.new())
	check(other.database("Stand_Run_Loops")==dense,"Shared bank leaked LOD state")
	search.predict(1./60.,Vector3.ZERO,0.,Vector3.ZERO,Vector3.ZERO,0.)
	search.database("Stand_Idles",0.)
	check(search._db.schema=="PSS_Idle" and schema.idle_rows.has("Stand_Idle_Loop"),"Idle schema")
	search.database("Jumps",0.,1.)
	check(search._db.schema=="PSS_Jump" and schema.jump_rows.has("Jump_F_Start_Run_Lfoot"),"Air schema")
	check(search._vectors()[0].y<=0.,"Grounded trajectory invented a takeoff")
	search.vertical_velocity = search.motor.jump_speed
	search.predict(1./60.,Vector3.UP*.081,0.,Vector3.ZERO,Vector3.ZERO,0.,0.,true)
	search.database("Jumps",0.,1.)
	check(search._weights()[3]>0. and search._vectors()[0].y>.5,"Air velocity or ballistic query missing")
	var jump_key := "Jump_F_Start_Stand_Rfoot"
	var ascent: PackedVector3Array = schema.jump_rows[jump_key]
	check(ascent[12*Search.Schema.WIDTH+8].y>.9,"Jump root velocity lost its vertical direction")
	search.database("Stand_Run_Loops",4.)
	search.remember("Run_Loop_F",5.)
	search.choose(["Run_Loop_F"],5,5,17,-1,true)
	check(search.result.is_empty(),"Hard history exclusion was ignored")
	search.choose(["Run_Loop_F"],5,5)
	check(search.result=="Run_Loop_F","History blocked mandatory entry")
	var labels := ["Stand_Run_Loops","Stand_Walk_Starts","Stand_Run_Stops","Crouch_Walk_Loops",
		"Stand_Run_Pivots","Stand_Sprint_Loops","Stand_Sprint_Stops","Stand_Walk_Pivots"]
	var elapsed := [0,0]
	var skipped := 0
	var tested := 0
	for tick in 96:
		search.sparse = (tick/labels.size())%2 == 1
		var goal := Vector3.FORWARD.rotated(Vector3.UP,.27*tick)*float(1+tick%7)
		search.predict(1./60.,Vector3.ZERO,0.,Vector3.FORWARD*float(tick%6),goal,goal.z)
		var keys := search.database(labels[tick%labels.size()],7.)
		search.pose = bank.features[keys[0]].slice(0,18)
		if tick%5==1: search.pose = PackedVector3Array()
		search.settings.body_weight = (tick%4)*.5
		search.settings.trajectory_weight = (tick%7)*.25
		search.settings.velocity_weight = (tick%5)*.4
		search.remember(keys[0],14.)
		# Both paths start with the same decoded features and bounding boxes.
		for key in keys:
			search._rows(key)
			bank.bounds(key)
		var expected := []
		for mode in 2:
			search.settings.use_bounds = mode==1
			search.settings.use_native = mode==1
			var start := Time.get_ticks_usec()
			search.choose(keys,tick%7,120 if tick%2==0 else 2147483647,17,tick%3-1,tick%4==0)
			elapsed[mode] += Time.get_ticks_usec()-start
			var hit := [search.result,search.frame,search.best_cost]
			if mode==0:
				expected = hit
			else:
				check(hit==expected,"Mismatch at %d: %s vs %s"%[tick,expected,hit])
				skipped += search.pruned
				tested += search.evaluated
	check(skipped>0,"No blocks skipped")
	if search.native_available or "--require-native" in OS.get_cmdline_user_args():
		check(search.native_calls>0 and search.native_rejections==0,"C++ search unavailable or rejected a query")
	print("96 queries, C++ calls ",search.native_calls,", skipped ",skipped,", tested ",tested,
		", exhaustive/indexed usec ",elapsed)
	quit(1 if failed else 0)
