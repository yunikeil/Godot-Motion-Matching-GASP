extends Node3D
## Visual adaptation of the lab's flat floor. No collider, speed or input changes.
const Field = preload("res://mechanics/ground/contact_field.gd")
const Ground = preload("res://mechanics/ground/ground_view.gd")
const Contacts = preload("res://mechanics/ground/sole_contacts.gd")
enum Mode { DEFAULT, SNOW, MUD }

var mode := Mode.DEFAULT
var field: Field
var _history := {}
var _tracks := {}
var _lab
var _body
var _view: Ground
var _elapsed := 0.
var boot_count := 0
var crowd_count := 0
var swept_count := 0

func _ready() -> void:
	set_physics_process(false)

func attach(lab) -> void:
	_lab = lab
	_body = lab.get_node("FullBody")
	process_physics_priority = 80
	set_physics_process(false)

func cycle() -> String:
	if not _lab or not _lab.crowd: return "Surface samples are available in NPCLevel"
	if _view:
		_view.restore()
		_view.free()
		_view = null
	mode = (mode+1)%3 as Mode
	field = null
	_tracks.clear()
	set_physics_process(mode!=Mode.DEFAULT)
	if mode!=Mode.DEFAULT:
		if not _history.has(mode): _history[mode] = Field.new()
		field = _history[mode]
		_view = Ground.new()
		add_child(_view)
		var point: Vector3 = _lab.walker.global_position
		field.refresh(Vector2(point.x,point.z))
		_view.start(_lab.get_node("Floor/Grid"),field,mode==Mode.MUD,_lab.visuals.skin_meshes())
		_view.process_priority = _lab.walker.traveller.process_priority+3
	return ["Default","Snow","Mud"][mode]

func _physics_process(dt: float) -> void:
	if not _body or not _body.active or not field: return
	var walker: CharacterBody3D = _lab.walker
	_sample(walker,_body.controller,true)
	for i in _lab.crowd.people.size():
		_sample(_lab.crowd.people[i],_lab.crowd.actors[i].motion,false)
	_elapsed += dt
	if _elapsed>=1./30.:
		var point := walker.global_position
		field.refresh(Vector2(point.x,point.z))
		_view.update_view(_elapsed,_body.rig)
		_elapsed = 0.

func _sample(actor: CharacterBody3D, controller, player: bool) -> void:
	var rig: Skeleton3D = controller.player.rig
	if not _tracks.has(rig):
		var contacts := Contacts.new(rig)
		contacts.boot.connect(_boot.bind(player))
		contacts.sweep.connect(_sweep)
		_tracks[rig] = contacts
	var pose: PackedVector3Array = controller.player.pose
	if pose.size()<=11: return
	_tracks[rig].sample(actor.is_on_floor(),player and _lab.walker.crouch_slide.active,pose[11])

func _boot(point: Vector2, axis: Vector2, left: bool, load: float, player: bool) -> void:
	field.boot(point,axis,left,load)
	if player: boot_count += 1
	else: crowd_count += 1
	_view.impact(point,axis,load)

func _sweep(a: Vector2,b: Vector2,radius: float,load: float) -> void:
	field.sweep(a,b,radius,load)
	swept_count += 1
