extends RefCounted
## Sparse world-space stamps back two moving height windows. RG stores
## compaction and displaced material separately. One tile spans exactly
## 32 fine cells and 8 coarse cells, including at negative coordinates.
const TILE := .625
const CELLS := 32
const STEP := TILE/CELLS
const DETAIL := 10
const MEDIUM := 32
const LIMIT := 1024

class ClipWindow:
	var count: int
	var pixels: int
	var first := Vector2i.MAX
	var image: Image
	var texture: ImageTexture
	var uploads := 0

	func _init(side: int, resolution: int) -> void:
		count = side
		pixels = resolution
		image = Image.create_empty(count*pixels,count*pixels,false,Image.FORMAT_RG8)
		texture = ImageTexture.create_from_image(image)

	func refresh(center: Vector2i, tiles: Dictionary, dirty: Dictionary) -> void:
		var corner := center-Vector2i.ONE*(count>>1)
		var changed := corner != first
		var keys: Array = dirty.keys()
		if changed:
			first = corner
			image.fill(Color.BLACK)
			keys = tiles.keys()
		var bounds := Rect2i(first,Vector2i.ONE*count)
		for key: Vector2i in keys:
			if not bounds.has_point(key): continue
			var tile: Array = tiles.get(key,[])
			var area := Rect2i(Vector2i.ZERO,Vector2i.ONE*pixels)
			var pos := (key-first)*pixels
			if tile.is_empty():
				image.fill_rect(Rect2i(pos,area.size),Color.BLACK)
			else:
				image.blit_rect(tile[0 if pixels==CELLS else 1],area,pos)
			changed = true
		if changed:
			texture.update(image)
			uploads += 1

var fine := ClipWindow.new(DETAIL,CELLS)
var coarse := ClipWindow.new(MEDIUM,CELLS>>2)
var tiles := {}
var dirty := {}
var center := Vector2.INF

func _tile(key: Vector2i) -> Image:
	if not tiles.has(key):
		if tiles.size() >= LIMIT:
			var oldest: Vector2i = tiles.keys()[0]
			tiles.erase(oldest)
			dirty[oldest] = true
		tiles[key] = [Image.create_empty(CELLS,CELLS,false,Image.FORMAT_RG8),null]
	dirty[key] = true
	return tiles[key][0]

func sample(point: Vector2) -> Color:
	var key := Vector2i((point/TILE).floor())
	if not tiles.has(key): return Color.BLACK
	var pixel := Vector2i(((point-Vector2(key)*TILE)/STEP).floor())
	return tiles[key][0].get_pixelv(pixel)

func refresh(at: Vector2) -> void:
	var cell := Vector2i((at/TILE).round())
	var next := Vector2(cell)*TILE
	if next == center and dirty.is_empty(): return
	center = next
	for key in dirty:
		if not tiles.has(key): continue
		var tile: Array = tiles[key]
		var reduced: Image = tile[0].duplicate()
		reduced.resize(CELLS>>1,CELLS>>1,Image.INTERPOLATE_BILINEAR)
		reduced.resize(CELLS>>2,CELLS>>2,Image.INTERPOLATE_BILINEAR)
		tile[1] = reduced
	fine.refresh(cell,tiles,dirty)
	coarse.refresh(cell,tiles,dirty)
	dirty.clear()

## A boot spans about 29 cm. The point is mid-sole, direction heel to toe.
func boot(point: Vector2, direction: Vector2, left: bool, load: float) -> void:
	var forward := direction.normalized()
	if forward == Vector2.ZERO: return
	var across := forward.orthogonal()*(1. if left else -1.)
	var radius := Vector2.ONE*.20
	_stamp(point-radius,point+radius,point,across,forward,load,0.,0.)

## A single capsule stamp spans consecutive low body contacts without gaps.
func sweep(from: Vector2, to: Vector2, radius: float, load: float) -> void:
	var axis := (to-from).normalized() if from!=to else Vector2.RIGHT
	var pad := Vector2.ONE*(radius+.05)
	_stamp(from.min(to)-pad,from.max(to)+pad,from,axis.orthogonal(),axis,load,radius,from.distance_to(to))

func _stamp(lo: Vector2, hi: Vector2, origin: Vector2, side: Vector2, axis: Vector2,
		load: float, radius: float, length: float) -> void:
	var begin := Vector2i((lo/STEP).floor())
	var end := Vector2i((hi/STEP).ceil())
	for tz in range(begin.y>>5,((end.y-1)>>5)+1):
		for tx in range(begin.x>>5,((end.x-1)>>5)+1):
			var image: Image
			for iz in range(maxi(begin.y,tz*CELLS),mini(end.y,(tz+1)*CELLS)):
				for ix in range(maxi(begin.x,tx*CELLS),mini(end.x,(tx+1)*CELLS)):
					var p := (Vector2(ix,iz)+Vector2(.5,.5))*STEP-origin
					var u := p.dot(side)
					var v := p.dot(axis)
					var d: float
					var tread := 1.
					if radius>0.:
						d = Vector2(u,v-clampf(v,0.,length)).length()-radius
					else:
						# Rounded heel, narrower instep, offset toe and V-shaped lugs.
						var heel := Vector2(u,(v+.087)*.83).length()-.048
						var toe := Vector2(u+.006,(v-.053)*.64).length()-.060
						d = minf(minf(heel,toe),maxf(absf(u-.008)-.033,absf(v)-.074))
						if absf(u)<.04 and fposmod(v+absf(u)*.63,.045)<.019: tread = .67
					if d>.038: continue
					if not image: image = _tile(Vector2i(tx,tz))
					var x := ix-tx*CELLS
					var z := iz-tz*CELLS
					var old := image.get_pixel(x,z)
					var depth := (1.-smoothstep(-.018,.006,d))*tread*load
					var rim := (1.-smoothstep(0.,.024,absf(d-.013)))*load
					image.set_pixel(x,z,Color(maxf(old.r,depth),maxf(old.g,rim),0.))
