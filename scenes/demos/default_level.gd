extends Node3D

const NativeGear = preload("res://integrations/uefn_equipment.gd")
@export var npc_level := false
@export var ragdoll_level := false
@export var start_mover := false
var physics_course
var shortcuts := preload("res://ui/shortcuts.gd").new()
var _jump_pad := false
var crowd
var surfaces := preload("res://integrations/surface_lab.gd").new()
var camera_presets := preload("res://integrations/gasp_camera.gd").new()
var visuals := preload("res://integrations/gasp_visuals.gd").new()
const Foley = preload("res://integrations/gasp_foley.gd")
var foley := Foley.new()
@export_range(-40., 0., .5, "suffix:dB") var foley_volume_db := Foley.DEFAULT_VOLUME_DB:
	set(value):
		foley_volume_db = value
		foley.volume_db = value
var _impact := MeshInstance3D.new()

const GEAR_MODELS = [preload("res://scenes/demos/carbine.tres"),preload("res://scenes/demos/sidearm.tres")]
var _cursor_released := false
var _allow_capture := false
var input_sample := preload("res://mechanics/controls/intent.gd").new()
var _crouch_toggled := false
var gear := NativeGear.new()
var reticle := preload("res://scenes/demos/aim_reticle.gd").new()
@onready var walker = $Walker
@onready var model: Node3D = $Walker/Traveller/Model

func _enter_tree() -> void:
	process_physics_priority = -100
	$Walker.bind_input(input_sample)

func _ready() -> void:
	if start_mover:
		$FullBody.start_with_mover()
	_allow_capture = walker.mouse_capture_allowed()
	gear.attach(walker,model)
	for spec in GEAR_MODELS:
		gear.equip(spec)
	var hud := CanvasLayer.new()
	add_child(hud)
	hud.add_child(reticle)
	reticle.hide()
	walker.traveller.follow_actor()
	_sync_cursor()
	add_child(shortcuts)
	add_child(camera_presets)
	camera_presets.attach(walker.traveller)
	camera_presets.action_framing = $FullBody.camera_framing
	add_child(visuals)
	visuals.attach.call_deferred($FullBody)
	add_child(foley)
	foley.attach($FullBody)
	add_child(surfaces)
	if npc_level:
		$Course.free()
		crowd = preload("res://scenes/demos/npc_level.gd").new()
		add_child(crowd)
		walker.collision_mask |= 2
		if ragdoll_level:
			physics_course = load("res://scenes/demos/ragdoll_course.gd").new()
			add_child(physics_course)
			physics_course.setup(self)
			crowd.setup(self,physics_course.people)
		else:
			crowd.setup(self)
		surfaces.attach(self)
	else:
		$Course.enable_station()
	camera_presets.select_style(camera_presets.Style.MEDIUM)
	shortcuts.character(npc_level)
	gear.fired.connect(_on_shot)
	var mark := SphereMesh.new()
	mark.radius = .042
	mark.height = .084
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color("ffac51")
	mark.material = material
	_impact.mesh = mark
	_impact.hide()
	add_child(_impact)

func _on_shot(origin: Vector3, impact: Vector3) -> void:
	_impact.visible = origin.distance_to(impact) < 119.99
	_impact.global_position = impact
	if _impact.visible:
		_impact.scale = Vector3.ONE
		create_tween().tween_property(_impact,"scale",Vector3.ONE*.15,.15)

func _toggle_crouch() -> void:
	if $FullBody.paired and not $FullBody.doll.active: return
	_crouch_toggled = not _crouch_toggled

func _physics_process(dt: float) -> void:
	input_sample.read_keyboard(true,true)
	input_sample.crouch = _crouch_toggled
	if _cursor_released: gear.loadout.set_aim(false)
	gear.update(dt,not _cursor_released and not input_sample.jump and walker.is_on_floor())
	if walker.focus_weight > 0.: input_sample.sprint = false
	var body = $FullBody
	body.world_input = Vector2.ZERO
	if input_sample.active:
		body.world_input = Input.get_vector("ui_left","ui_right","ui_up","ui_down")
		if Input.get_connected_joypads().size()>0:
			var id := Input.get_connected_joypads()[0]
			var stick := Vector2(Input.get_joy_axis(id,JOY_AXIS_LEFT_X),Input.get_joy_axis(id,JOY_AXIS_LEFT_Y))
			if stick.length()>.2:
				input_sample.axis = stick
				body.world_input = Vector2.ZERO
			input_sample.sprint = input_sample.sprint or Input.is_joy_button_pressed(id,JOY_BUTTON_LEFT_SHOULDER)
			input_sample.jump = input_sample.jump or _jump_pad
			input_sample.jump_held = input_sample.jump_held or Input.is_joy_button_pressed(id,JOY_BUTTON_A)
			var look := Vector2(Input.get_joy_axis(id,JOY_AXIS_RIGHT_X),Input.get_joy_axis(id,JOY_AXIS_RIGHT_Y))
			if look.length()>.2:
				walker.traveller.orbit.yaw -= look.x*dt*PI
				walker.traveller.orbit.pitch = clampf(walker.traveller.orbit.pitch-look.y*dt*PI,-1.3,1.3)
	_jump_pad = false
	camera_presets.aim_requested = body.aim_requested
	camera_presets.strafing = body.strafing or body.aim_requested

func teleport_to_target():
	if $FullBody.in_physics_action() or $FullBody.traversal.active or (crowd and crowd.player_action.phase!=0): return
	var eye := get_viewport().get_camera_3d()
	if not eye: return
	var cast := PhysicsShapeQueryParameters3D.new()
	var shape := SphereShape3D.new()
	shape.radius = .32
	cast.shape = shape
	cast.transform = Transform3D(Basis.IDENTITY,eye.global_position)
	cast.motion = -eye.global_basis.z*100.
	cast.exclude = [walker.get_rid()]
	var space: PhysicsDirectSpaceState3D = walker.get_world_3d().direct_space_state
	var span := space.cast_motion(cast)
	if span[0]>=1.: return
	cast.transform.origin += cast.motion*span[1]
	cast.motion = Vector3.ZERO
	var hit := space.get_rest_info(cast)
	if hit.is_empty(): return
	var point: Vector3 = hit.point+hit.normal*.50
	# UE teleports the capsule centre. Reject a destination with no headroom.
	cast.shape = walker.capsule
	cast.transform.origin = point+Vector3.UP*.87
	if not space.intersect_shape(cast,1).is_empty(): return
	walker.global_position = point
	walker.velocity = Vector3.ZERO
	walker.reset_momentum()
	$FullBody.reset_motor()
	walker.traveller.reset_interpolation()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventJoypadButton and event.pressed:
		match event.button_index:
			JOY_BUTTON_A: _jump_pad = true
			JOY_BUTTON_B: _toggle_crouch()
			JOY_BUTTON_Y:
				if crowd and not $FullBody.in_physics_action(): crowd.interact()
			JOY_BUTTON_RIGHT_SHOULDER: $FullBody.normal_run = not $FullBody.normal_run
			JOY_BUTTON_RIGHT_STICK: $FullBody.strafing = not $FullBody.strafing
			JOY_BUTTON_DPAD_RIGHT: $Caption.say(visuals.cycle(),1.5,true)
	if event is InputEventKey and event.pressed and not event.echo:
		if $FullBody.in_physics_action() and event.physical_keycode in [KEY_1,KEY_2,KEY_H]: return
		match event.physical_keycode:
			KEY_N: $Caption.say($FullBody.switch_motor(),1.5,true); return
			KEY_F4:
				get_tree().change_scene_to_file("res://scenes/demos/animation_library.tscn")
				return
			KEY_F1:
				if npc_level: get_tree().change_scene_to_file("res://scenes/demos/default_level.tscn")
				return
			KEY_J: teleport_to_target(); return
			KEY_F6:
				if crowd:
					$Caption.say(surfaces.cycle(),1.4,true)
					shortcuts.surface_contrast(surfaces.mode==surfaces.Mode.SNOW)
				return
			KEY_F10:
				get_tree().change_scene_to_file("res://scenes/demos/default_level.tscn" if ragdoll_level else "res://scenes/demos/ragdoll_level.tscn")
				return
			KEY_F9:
				get_tree().change_scene_to_file("res://scenes/demos/default_level.tscn" if npc_level else "res://scenes/demos/npc_level.tscn")
				return
			KEY_K:
				$FullBody.knock_down()
				return
			KEY_G:
				if crowd and not $FullBody.in_physics_action(): crowd.request_takedown()
				return
			KEY_F:
				if crowd and not $FullBody.in_physics_action(): crowd.request_shove()
				return
			KEY_E:
				if crowd and not $FullBody.in_physics_action(): crowd.interact()
				return
			KEY_R:
				if $FullBody.doll: $FullBody.doll.cancel()
				if crowd and crowd.has_method("cancel_pair"): crowd.cancel_pair()
				$FullBody.paired = false
				$FullBody.reset_motor()
				if crowd: crowd.player_action.cancel(walker)
				_crouch_toggled = false
				gear.loadout.reset()
				walker.focus_weight = 0.
				walker.position = Vector3(0,.01,0)
				walker.velocity = Vector3.ZERO
				walker.rotation.y = 0.
				walker.reset_momentum()
				walker.traveller.orbit.reset(0.,-.18)
			KEY_F5: $Caption.say(camera_presets.cycle(),1.5,true); return
			KEY_M: $Caption.say(visuals.cycle(),1.5,true); return
			KEY_CTRL:
				$FullBody.normal_run = not $FullBody.normal_run
			KEY_V:
				camera_presets.switch_shoulder()
				walker.traveller.orbit.switch_shoulder()
			KEY_C: _toggle_crouch()
			KEY_P: _toggle_prediction()
			KEY_1: gear.loadout.select(&"carbine")
			KEY_2: gear.loadout.select(&"sidearm")
			KEY_H:
				gear.loadout.set_aim(false)
				gear.loadout.select(&"")
			KEY_ESCAPE:
				_cursor_released = true
				$FullBody.aim_requested = false
				_sync_cursor()
	if event is InputEventMouse and _cursor_released:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_cursor_released = false
			_sync_cursor()
		return
	if event is InputEventMouseMotion:
		walker.traveller.orbit.mouse_look(event,walker.sensitivity*lerpf(1.,.68,walker.focus_weight))
	if event is InputEventMouseButton:
		if $FullBody.in_physics_action(): return
		match event.button_index:
			MOUSE_BUTTON_MIDDLE:
				if event.pressed: $FullBody.strafing = not $FullBody.strafing
			MOUSE_BUTTON_RIGHT:
				$FullBody.aim_requested = event.pressed
				gear.loadout.set_aim(event.pressed)
			MOUSE_BUTTON_LEFT:
				if input_sample.active and event.pressed: gear.trigger()

func _process(_dt: float) -> void:
	reticle.show_aim(walker.focus_weight if gear.loadout.ready else 0.,gear.blocked)
	if _preview: _prediction()

func _sync_cursor() -> void:
	if _allow_capture:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if _cursor_released else Input.MOUSE_MODE_CAPTURED

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_EXIT_TREE:
		_cursor_released = true
		if _allow_capture and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

# Pose Search's foreground trajectory debug draw (UE 5.9 TrajectoryTypes.cpp).
const TRAJECTORY_EQUATOR := [Vector3.FORWARD, Vector3.RIGHT, Vector3.BACK, Vector3.LEFT]
const TRAJECTORY_NATIVE_CLASS := &"GaspPoseIndex"
const TRAJECTORY_NATIVE_METHOD := &"trajectory_debug_draw"
var _preview: MeshInstance3D
var prediction_source: Callable
var trajectory_display_source: Callable
var _trajectory_build_warned := false

func _toggle_prediction() -> void:
	if _preview:
		_preview.hide()
		_preview.queue_free()
		_preview = null
		return
	if not ClassDB.class_exists(TRAJECTORY_NATIVE_CLASS) or not ClassDB.class_has_method(
		TRAJECTORY_NATIVE_CLASS, TRAJECTORY_NATIVE_METHOD, true):
		if not _trajectory_build_warned:
			push_warning("Trajectory debug draw requires the local UE 5.9 trajectory extension.")
			_trajectory_build_warned = true
		return
	_preview = MeshInstance3D.new()
	_preview.mesh = ImmediateMesh.new()
	_preview.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var ink := StandardMaterial3D.new()
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.vertex_color_use_as_albedo = true
	ink.vertex_color_is_srgb = true
	ink.no_depth_test = true
	ink.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ink.render_priority = Material.RENDER_PRIORITY_MAX
	_preview.material_override = ink
	add_child(_preview)
	_preview.top_level = true
	_preview.global_transform = Transform3D.IDENTITY

func _prediction() -> void:
	var source := trajectory_display_source if trajectory_display_source.is_valid() else prediction_source
	var snapshot: Dictionary = source.call() if source.is_valid() else {}
	var points: PackedVector3Array = snapshot.get("points", PackedVector3Array())
	_preview.visible = not points.is_empty()
	if _preview.visible:
		_draw_path(points, snapshot.facings, snapshot.times)

func _draw_path(points: PackedVector3Array, facings: PackedVector3Array, times: PackedFloat32Array) -> void:
	var path := _preview.mesh as ImmediateMesh
	path.clear_surfaces()
	path.surface_begin(Mesh.PRIMITIVE_LINES)
	var commands: PackedVector3Array = ClassDB.class_call_static(
		TRAJECTORY_NATIVE_CLASS, TRAJECTORY_NATIVE_METHOD, points, facings, times)
	_draw_trajectory_commands(path, commands)
	path.surface_end()

func _draw_trajectory_commands(path: ImmediateMesh, commands: PackedVector3Array) -> void:
	for index in range(0, commands.size(), 3):
		var origin := commands[index]
		var destination := commands[index + 1]
		var rgb := commands[index + 2]
		if rgb.x < 0:
			assert(destination.y == 4., "Expected Unreal's four-segment sample sphere.")
			_draw_trajectory_sample(path, origin, destination.x, Color8(int(rgb.x + 256.), int(rgb.y), int(rgb.z)))
		else:
			_draw_trajectory_line(path, origin, destination, Color8(int(rgb.x), int(rgb.y), int(rgb.z)))

func _draw_trajectory_sample(path: ImmediateMesh, center: Vector3, radius: float, color: Color) -> void:
	# A four-segment wire sphere has one equator and four edges from each pole.
	var top := center + Vector3.UP * radius
	var bottom := center + Vector3.DOWN * radius
	for index in TRAJECTORY_EQUATOR.size():
		var current: Vector3 = center + TRAJECTORY_EQUATOR[index] * radius
		var next: Vector3 = center + TRAJECTORY_EQUATOR[(index + 1) % 4] * radius
		_draw_trajectory_line(path, current, next, color)
		_draw_trajectory_line(path, current, top, color)
		_draw_trajectory_line(path, current, bottom, color)

func _draw_trajectory_line(path: ImmediateMesh, from: Vector3, to: Vector3, color: Color) -> void:
	path.surface_set_color(color)
	path.surface_add_vertex(from)
	path.surface_add_vertex(to)
