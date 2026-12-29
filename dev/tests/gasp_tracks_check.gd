extends "res://dev/tests/gasp_test.gd"

func test():
	var bank = load("res://mechanics/character/full_body/neutral.res")
	var keys := PackedStringArray(["Sprint_Loop_F","Walk_Loop_F","Sprint_Turn_L_180_Rfoot","Sprint_Stop_F_Lfoot"])
	var limit: int = bank.cache_limit
	bank.cache_limit = 0
	var reference := {}
	for key in keys:
		reference[key] = bank.unpack(key)
	var timings := []
	for size in [0,limit]:
		bank.cache_limit = size
		var start := Time.get_ticks_usec()
		for i in 32:
			for key in keys: bank.unpack(key)
		timings.append(Time.get_ticks_usec()-start)
		for key in keys:
			check(bank.unpack(key)==reference[key],"Different decoded data")
		check(bank.resident_bytes <= size,"Overflow")
	print("128 clip requests, uncached/cached usec ",timings," retained ",bank.resident_bytes)
	var held: PackedFloat32Array = bank.unpack(keys[0])
	bank.cache_limit = held.size()*4
	check(bank.resident_bytes == held.size()*4,"Recent track evicted first")
	bank.cache_limit = 0
	check(bank.resident_bytes == 0 and held==reference[keys[0]],"Active layers invalidated")
	bank.cache_limit = limit
	quit(1 if failed else 0)
