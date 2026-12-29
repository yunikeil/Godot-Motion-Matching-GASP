extends Resource

# Motion data is shared. Bounds are derived lazily on the simulation thread.
@export var bones: PackedStringArray
@export var groups: Dictionary
@export var chunks: Array[Resource]
@export var features: Dictionary
const WIDTH := 18
const FPS := 30.
const CHANNELS := 7
const BLOCK := 12
var _bounds := {}
const Schema = preload("pose_schema.gd")
var _indexed := {}

func indexed_rows(key: String, axes: PackedVector3Array) -> PackedVector3Array:
	# A legacy search with no exported pelvis axes can share the same bank.
	var id := key if not axes.is_empty() else "@"+key
	if not _indexed.has(id):
		_indexed[id] = Schema.transform(features[key],axes)
	return _indexed[id]

# Two planar boxes per block. A query outside a box has to pay at least
# its squared distance to that box, even for an otherwise perfect pose.
func bounds(key: String) -> PackedVector4Array:
	if _bounds.has(key):
		return _bounds[key]
	var rows: PackedVector3Array = features[key]
	var boxes := PackedVector4Array()
	for first in range(0, count(key), BLOCK):
		var end := mini(first + BLOCK, count(key))
		for channel in [2,3]:
			var lo := Vector3.INF
			var hi := -Vector3.INF
			for i in range(first,end):
				var point := rows[i*WIDTH+channel]
				lo = lo.min(point)
				hi = hi.max(point)
			boxes.append(Vector4(lo.x,lo.z,hi.x,hi.z))
	_bounds[key] = boxes
	return boxes

func count(key: String) -> int:
	var rows: PackedVector3Array = features[key]
	return rows.size()/WIDTH

# Recently decoded tracks are shared by all actors using this bank. Eviction
# drops only the cache reference. Active blend layers keep their samples.
var _tracks: Dictionary[String,PackedFloat32Array] = {}
var resident_bytes := 0
var cache_limit := 8*1024*1024:
	set(value):
		cache_limit = maxi(0,value)
		_trim(cache_limit)

func _trim(limit: int) -> void:
	while resident_bytes > limit:
		var oldest: String = _tracks.keys()[0]
		resident_bytes -= _tracks[oldest].size()*4
		_tracks.erase(oldest)

func unpack(key: String) -> PackedFloat32Array:
	if _tracks.has(key):
		var stored := _tracks[key]
		_tracks.erase(key)
		_tracks[key] = stored
		return stored
	var data := _decode(key)
	var size := data.size()*4
	if size > 0 and size <= cache_limit:
		_trim(cache_limit-size)
		_tracks[key] = data
		resident_bytes += size
	return data

func _decode(key: String) -> PackedFloat32Array:
	var compressed: PackedByteArray
	for chunk in chunks:
		if chunk.data.has(key):
			compressed = chunk.data[key]
			break
	return compressed.decompress(count(key)*bones.size()*CHANNELS*4, FileAccess.COMPRESSION_ZSTD).to_float32_array()
