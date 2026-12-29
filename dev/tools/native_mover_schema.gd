extends SceneTree
const Index = preload("res://mechanics/character/full_body/mover_pose_search.gd")

func _initialize() -> void:
	var path := "res://.godot/native/mover_schema.json"
	for arg in OS.get_cmdline_user_args():
		if arg.ends_with("mover_schema.json"): path = arg
	var index := Index.new()
	var dbs: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var file := FileAccess.open(path.get_base_dir()+"/mover_rows.bin",FileAccess.READ)
	var bones: Array = JSON.parse_string(FileAccess.get_file_as_string(path.get_base_dir()+"/../library/bones.json"))
	index.parents = PackedInt32Array(bones[1])
	var poses := 0
	if not file or dbs.size()!=6:
		quit(1)
		return
	for name in dbs:
		var db: Dictionary = dbs[name]
		db.weights = PackedFloat64Array(db.weights)
		for key in db.clips:
			var clip: Dictionary = db.clips[key]
			clip.indices = PackedInt32Array(clip.indices)
			var n: int = clip.indices.size()*db.channels.size()
			file.seek(int(clip.offset))
			clip.rows = file.get_buffer(n*12).to_vector3_array() if n else PackedVector3Array()
			if clip.rows.size()!=n:
				push_error("Truncated Mover features for "+key)
				quit(1)
				return
			poses += clip.indices.size()
	index.databases = dbs
	print("UE Mover PoseSearchColumn: ",dbs.size()," databases, ",poses," entries")
	quit(ResourceSaver.save(index,Index.PATH,ResourceSaver.FLAG_COMPRESS))
