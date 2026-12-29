extends "res://dev/tests/gasp_test.gd"

const Search = preload("res://mechanics/character/full_body/search.gd")
const Motor = preload("res://mechanics/character/full_body/motor.gd")

func test():
	var bank = load("res://mechanics/character/full_body/neutral.res")
	var search = Search.new(bank,Motor.new())
	var groups := []
	for g in bank.groups:
		var usable := PackedStringArray()
		for key in bank.groups[g]:
			if bank.count(key) > 30: usable.append(key)
		if not usable.is_empty(): groups.append(usable)
	check(groups.size()>5, "Not enough motion groups")
	var comparisons := 0
	var pruned := 0
	var total := 0
	var timings := [0,0]
	for step in 90:
		var keys = groups[(step*31)%groups.size()]
		var goal := Vector3.FORWARD.rotated(Vector3.UP,step*.5)*float(1+step%7)
		search.predict(1./60.,Vector3.ZERO,0.,Vector3.FORWARD*float(step%6),goal,goal.z)
		var rows: PackedVector3Array = bank.features[keys[0]]
		search.pose = rows.slice(0,18)
		var support := step%3-1
		var first := step%11
		var last := 102 if step%5==0 else 2147483647
		search.remember(keys[0],14.)
		var expected := []
		for bounded in [false,true]:
			search.settings.use_bounds = bounded
			search.choose(keys,first,last,17,support,step%2==0)
			var result = [search.result,search.frame,search.best_cost]
			if not bounded:
				expected = result
			else:
				check(result==expected,"Skipped a better pose or changed tie order at %s"%step)
				comparisons+=1
				pruned+=search.pruned
				total+=search.candidates
		# Compare the generic dense path after cache warmup.
		for index in [step%2,1-step%2]:
			search.settings.use_bounds = index==1
			var start := Time.get_ticks_usec()
			for i in 3: search.choose(keys)
			timings[index]+=Time.get_ticks_usec()-start
	check(pruned>0, "No blocks pruned")
	print("Exact queries ",comparisons," pruned ",pruned," of ",total," exhaustive/indexed usec ",timings)
	var key: String = groups[0][0]
	var single := PackedStringArray([key])
	search.remember(key,0.)
	search.choose(single,0,0)
	var base_cost: float = search.best_cost
	search.choose(single,0,0,17,-1,true)
	check(search.best_cost>base_cost,"Optional matching ignored the played pose")
	search.predict(.4,Vector3.ZERO,0.,Vector3.ZERO,Vector3.ZERO,0.)
	search.choose(single,0,0,17,-1,true)
	var expired: float = search.best_cost
	search.sparse = true
	search.choose(single,0,0)
	check(expired==search.best_cost,"Pose history did not expire")
	search.settings.use_bounds = false
	search.choose(single)
	var dense: int = search.evaluated
	search.choose(single,0,2147483647,17,-1,true)
	check(search.evaluated < dense,"Distant actor still queries every optional frame")
	search.choose(single,0,2147483647,17,-1,false)
	check(search.evaluated == dense,"Sparse search affected mandatory entry")
	quit(1 if failed else 0)
