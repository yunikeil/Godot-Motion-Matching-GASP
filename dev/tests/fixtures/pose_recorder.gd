extends RefCounted

# Capture the evaluated physics pose, before interpolation to the render clock.
const JOINTS := ["ball_l","ball_r","pelvis","head","thigh_l","thigh_r","calf_l","calf_r","foot_l","foot_r","ik_foot_l","ik_foot_r","clavicle_l","clavicle_r","root"]
var _out: FileAccess
var _serial := 0
var _mover_serial := -1

func _init(path: String):
	_out = FileAccess.open(path,FileAccess.WRITE)
	var header := PackedStringArray(["tick","clip","time","database","searched","cost","winner","sample","state"])
	for joint in JOINTS:
		for axis in ["x","y","z"]:
			header.append(joint+"_"+axis)
	_out.store_csv_line(header)

func record(n: int, body, w, origin: Vector3):
	var c = body.controller
	var s = c.search
	var current = c.player.current
	var changed: bool = s.search_serial!=_serial
	_serial = s.search_serial
	var data := PackedStringArray([str(n),current.source_key,str(current.frame/30.),s.search_database if changed else s.active_database,
		str(int(changed)),str(s.best_cost) if changed and is_finite(s.best_cost) else "",s.result if changed else "",
		str(s.frame) if changed else "",str(c.state)])
	if c.chooser and current.source_key.begins_with("M_Relaxed_"):
		var fresh: bool = _mover_serial>=0 and c.chooser.serial != _mover_serial
		_mover_serial = c.chooser.serial
		var winner: Dictionary = c.chooser.result
		data[3] = winner.database if fresh else ""
		data[4] = str(int(fresh))
		data[5] = str(winner.cost) if fresh else ""
		data[6] = winner.key if fresh else ""
		data[7] = str(winner.frame) if fresh else ""
	var pose = w.traveller._history.current
	var placement: Transform3D = pose.model*body.actor.transform*body.rig.transform
	for joint in JOINTS:
		var i: int = body.rig.find_bone(joint)
		assert(i>=0,"Missing joint "+joint)
		var local := Transform3D.IDENTITY
		while i>=0:
			local = pose.bones[i]*local
			i = body.rig.get_bone_parent(i)
		var v: Vector3 = (placement*local).origin-origin
		data.append_array([str(v.x),str(v.y),str(v.z)])
	_out.store_csv_line(data)
