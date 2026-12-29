extends Node3D
## Map UE centimetres (forward, right, up) into the local PlayerStart frame.
const DATA = preload("res://scenes/demos/ragdoll_layout.json")
const Tilt = preload("res://scenes/demos/ragdoll_obstacle.gd")
const ORANGE := Color("ea6235")
const BLUE := Color("3c6b9f")
const PAD := Color("52cec0")
var lab
var pads: Array[Vector3] = []
var goals: Array[Vector3] = []
var people := []
var devices := []
var _materials := {}
var _lock := 0.
var _zone := AABB()

static func point(p: Array) -> Vector3:
	return Vector3(p[1],p[2],-p[0]-800.)*.01

static func rotation_of(q: Array) -> Basis:
	return Basis(Quaternion(-q[1],-q[2],q[0],q[3]).normalized())

static func axes(p: Array) -> Vector3:
	return Vector3(p[1],p[2],p[0])

func material(tint: Color) -> StandardMaterial3D:
	if not _materials.has(tint):
		var mat := StandardMaterial3D.new()
		mat.albedo_color = tint
		mat.roughness = .78
		if tint.a < 1.:
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_materials[tint] = mat
	return _materials[tint]

func build_part(part: Dictionary, host: Node3D, moving: bool) -> PhysicsBody3D:
	var body: PhysicsBody3D = AnimatableBody3D.new() if moving else StaticBody3D.new()
	body.name = part.name
	var orientation := rotation_of(part.q)
	var size := (axes(part.hi)-axes(part.lo))*axes(part.s)*.01
	var center := (axes(part.hi)+axes(part.lo))*axes(part.s)*Vector3(.005,.005,-.005)
	body.transform = host.global_transform.affine_inverse()*Transform3D(orientation,point(part.p)+orientation*center)
	host.add_child(body)
	size = size.abs().max(Vector3.ONE*.005)
	var surface := MeshInstance3D.new()
	var shape := CollisionShape3D.new()
	if "Cylinder" in part.mesh:
		var mesh := CylinderMesh.new()
		mesh.height = size.y
		mesh.top_radius = size.x*.5
		mesh.bottom_radius = size.x*.5
		surface.mesh = mesh
		var solid := CylinderShape3D.new()
		solid.height = size.y
		solid.radius = size.x*.5
		shape.shape = solid
	elif "Sphere" in part.mesh:
		var sphere := SphereMesh.new()
		sphere.radius = size.x*.5
		sphere.height = size.y
		surface.mesh = sphere
	else:
		var mesh := BoxMesh.new()
		mesh.size = size
		surface.mesh = mesh
		var solid := BoxShape3D.new()
		solid.size = size
		shape.shape = solid
	body.add_child(surface)
	var tint: Color = ORANGE if moving else BLUE
	if part.name == "Middle": tint = Color(.39,.73,.87,.34)
	if part.name == "Plate": tint = PAD
	if part.name == "ZeroGZone": tint = Color(.28,.65,.95,.1)
	surface.material_override = material(tint)
	if shape.shape and "QUERY_AND_PHYSICS" in part.collision and part.name!="ZeroGZone":
		body.add_child(shape)
	else:
		shape.free()
		body.collision_layer = 0
		body.collision_mask = 0
	return body

func setup(scene) -> void:
	lab = scene
	var destinations := {}
	for row in DATA.data:
		if row.kind=="Teleporter_Destination_C": destinations[row.label] = point(row.p)
	for row in DATA.data:
		var kind: String = row.kind
		if kind=="SandboxCharacter_Mover_Ragdoll_C":
			var loc := point(row.p)
			people.append([loc.x,loc.z,rad_to_deg(rotation_of(row.q).get_euler().y),loc.y-.84])
		elif kind.begins_with("BP_") and "Obstacle" in kind:
			var obstacle := Tilt.new()
			add_child(obstacle)
			devices.append(obstacle)
			obstacle.setup(row,lab,build_part)
		elif kind=="Teleporter_Sender_C" and destinations.has(row.get("destination","")):
			pads.append(point(row.p))
			goals.append(destinations[row.destination])
			for part in row.parts:
				if part.name=="Plate": build_part(part,self,false)
		elif kind=="BP_ZeroGZone_C":
			for part in row.parts:
				build_part(part,self,false)
				if part.name=="ZeroGZone":
					var size := axes(part.s)
					_zone = AABB(point(part.p)-size*.5,size)
		elif kind in ["LevelBlock_C","StaticMeshActor","TransparentPlatform_C"] and row.label!="Floor":
			for part in row.parts:
				if part.visible: build_part(part,self,false)

func _physics_process(dt: float) -> void:
	if not lab: return
	var walker = lab.walker
	var actor = lab.get_node("FullBody")
	if not actor.active: return
	actor.zero_gravity = _zone.has_point(walker.global_position+Vector3.UP*.85)
	if actor.doll.active:
		for part in actor.doll.parts: part.gravity_scale = 0. if _zone.has_point(part.global_position) else 1.
	if lab.crowd:
		for npc in lab.crowd.actors:
			for part in npc.doll.parts: part.gravity_scale = 0. if _zone.has_point(part.global_position) else 1.
	_lock = maxf(0.,_lock-dt)
	if _lock>0. or actor.in_physics_action() or actor.traversal.active: return
	for i in pads.size():
		var offset: Vector3 = walker.global_position-pads[i]
		if absf(offset.y)>.12 or offset.length_squared()>.25: continue
		_lock = .5
		walker.reset_momentum()
		walker.velocity = Vector3.ZERO
		walker.global_position = goals[i]+Vector3.UP*.02
		# Teleporter_Sender reads the incoming actor rotation, preserving the view.
		walker.traveller.reset_interpolation(true)
		actor.reset_motor()
		return
