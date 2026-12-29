extends Node3D
const Field = preload("res://mechanics/ground/contact_field.gd")
const Surface = preload("res://mechanics/ground/surface.gdshader")
const Coating = preload("res://mechanics/ground/coating.gdshader")
const Contacts = preload("res://mechanics/ground/sole_contacts.gd")

var _grid: MeshInstance3D
var _original: bool
var _field: Field
var _mud := false
var _materials: Array[ShaderMaterial] = []
var _layers: Array[MeshInstance3D] = []
var _offsets := PackedVector2Array()
var _rings := PackedVector4Array()
var _next_ring := 0
var _powder: GPUParticles3D
var _coat: ShaderMaterial
var _previous := {}
var _anchors := PackedVector4Array()
var _bones := PackedInt32Array()
var _rig: Skeleton3D

func start(grid: MeshInstance3D, field: Field, mud: bool, skins: Array[MeshInstance3D]) -> void:
	_grid = grid
	_original = grid.visible
	grid.hide()
	_field = field
	_mud = mud
	_rings.resize(8)
	_anchors.resize(12)
	var noise := FastNoiseLite.new()
	noise.frequency = .028
	noise.fractal_octaves = 5
	var texture := NoiseTexture2D.new()
	texture.seamless = true
	texture.noise = noise
	for band in 3:
		var mat := ShaderMaterial.new()
		mat.shader = Surface
		mat.set_shader_parameter("band",band)
		mat.set_shader_parameter("mud",mud)
		mat.set_shader_parameter("grain",texture)
		mat.set_shader_parameter("fine_map",field.fine.texture)
		mat.set_shader_parameter("medium_map",field.coarse.texture)
		_materials.append(mat)
	# Real annuli avoid fragment-discard cracks under multisample AA.
	_patch(0,Vector2.ZERO,Vector2.ONE*6.25,320,320)
	for sign in [-1.,1.]:
		_patch(1,Vector2(0.,6.5625*sign),Vector2(20.,6.875),256,88)
		_patch(1,Vector2(6.5625*sign,0.),Vector2(6.875,6.25),88,80)
		_patch(2,Vector2(0.,105.*sign),Vector2(400.,190.),1,1)
		_patch(2,Vector2(105.*sign,0.),Vector2(190.,20.),1,1)
	_coat = ShaderMaterial.new()
	_coat.shader = Coating
	_coat.set_shader_parameter("mud",mud)
	_coat.set_shader_parameter("grain",texture)
	for skin in skins:
		_previous[skin] = skin.material_overlay
		skin.material_overlay = _coat
	if not mud: _snow()
	_recenter()

func _patch(band: int, offset: Vector2, span: Vector2, nx: int, nz: int) -> void:
	var layer := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = span
	plane.subdivide_width = nx-1
	plane.subdivide_depth = nz-1
	layer.mesh = plane
	layer.extra_cull_margin = .12
	layer.material_override = _materials[band]
	add_child(layer)
	_layers.append(layer)
	_offsets.append(offset)

func _snow() -> void:
	_powder = GPUParticles3D.new()
	_powder.amount = 512
	_powder.lifetime = .65
	_powder.emitting = false
	_powder.visibility_aabb = AABB(Vector3(-16.,-1.,-16.),Vector3(32.,5.,32.))
	var motion := ParticleProcessMaterial.new()
	motion.gravity = Vector3(1.3,-2.,.37)
	motion.scale_min = .4
	motion.scale_max = 1.6
	var fade := GradientTexture1D.new()
	fade.gradient = Gradient.new()
	fade.gradient.colors = PackedColorArray([Color(1.,1.,1.,.75),Color(1.,1.,1.,0.)])
	motion.color_ramp = fade
	_powder.process_material = motion
	var flake := QuadMesh.new()
	flake.size = Vector2(.052,.042)
	var mat := StandardMaterial3D.new()
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var soft := GradientTexture2D.new()
	soft.fill = GradientTexture2D.FILL_RADIAL
	soft.fill_from = Vector2(.5,.5)
	soft.fill_to = Vector2(1.,.5)
	soft.width = 32
	soft.height = 32
	soft.gradient = fade.gradient
	mat.albedo_texture = soft
	mat.vertex_color_use_as_albedo = true
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flake.material = mat
	_powder.draw_pass_1 = flake
	add_child(_powder)

func impact(point: Vector2, axis: Vector2, load: float) -> void:
	if _mud:
		_rings[_next_ring] = Vector4(point.x,point.y,0.,load)
		_next_ring = (_next_ring+1)%_rings.size()
	elif point.distance_squared_to(_field.center)<81.:
		var origin := Vector3(point.x,.022,point.y)
		for i in 16:
			var side := sin(i*2.4)
			var delta := Vector3(axis.y*side,0.,-axis.x*side)
			var velocity := delta*.29-Vector3(axis.x,0.,axis.y)*.25+Vector3.UP*(.40+.41*absf(side))
			_powder.emit_particle(Transform3D(Basis.IDENTITY,origin+delta*.069),velocity,
					Color.WHITE,Color.WHITE,GPUParticles3D.EMIT_FLAG_POSITION|GPUParticles3D.EMIT_FLAG_VELOCITY)

func _recenter() -> void:
	var point := _field.center
	for mat in _materials: mat.set_shader_parameter("center",point)
	for i in _layers.size():
		var p := point+_offsets[i]
		_layers[i].global_position = Vector3(p.x,_grid.global_position.y,p.y)
	if _powder: _powder.global_position = _layers[0].global_position

func update_view(dt: float, rig: Skeleton3D) -> void:
	if Vector2(_layers[0].global_position.x,_layers[0].global_position.z)!=_field.center: _recenter()
	if _mud:
		for i in _rings.size():
			_rings[i].z += dt
			_rings[i].w = maxf(0.,_rings[i].w-dt*1.35)
		for i in 2: _materials[i].set_shader_parameter("rings",_rings)
	if _bones.is_empty():
		for i in _anchors.size(): _bones.append(rig.find_bone(Contacts.BONES[i]))
		_rig = rig
	for i in _bones.size():
		var p := rig.global_transform*rig.get_bone_global_pose(_bones[i]).origin
		var loaded: bool = p.y<Contacts.RADII[i]+.045
		var rate := 1.4 if loaded else (.06 if _mud else .14)
		_anchors[i].w = move_toward(_anchors[i].w,1. if loaded else 0.,rate*dt)

# Read interpolated bone centers after pose playback, avoiding a frame of
# lag on a fast foot. Contact accumulation stays on the lower-rate clock.
func _process(_delta: float) -> void:
	if not _rig: return
	for i in _bones.size():
		var p := _rig.global_transform*_rig.get_bone_global_pose(_bones[i]).origin
		_anchors[i] = Vector4(p.x,p.y,p.z,_anchors[i].w)
	_coat.set_shader_parameter("anchors",_anchors)

func restore() -> void:
	_grid.visible = _original
	for skin in _previous:
		if is_instance_valid(skin): skin.material_overlay = _previous[skin]
