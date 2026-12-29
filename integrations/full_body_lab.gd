extends Node

const Bank = preload("res://mechanics/character/full_body/bank.gd")
const Traversal = preload("res://mechanics/character/full_body/traversal.gd")
@export_file("*.res") var traversal_path: String
var traversal: Traversal
var _traversal_preview: Dictionary
var _display_trajectory: Dictionary
var seat
const Controller = preload("res://mechanics/character/full_body/controller.gd")
@export var motion_settings := Controller.Search.Settings.new()
const CLEARANCE_TURN_RATE := PI / 3.
const CLEARANCE_TURN_HOLD := .18
const VisualProfile = preload("res://mechanics/character/full_body/visual_profile.gd")
@export var visual_profile: VisualProfile
@export var skin: PackedScene
# Only load the motion archive when the lab is attached.
@export_file("*.res") var bank_path: String
@export_file("*.res") var lean_profile_path: String
## Optional for boots that extend below the source clip's ball/heel markers.
@export var ground_contact_soles := false
var bank: Bank
@onready var lab = get_parent()
const Rig = preload("res://mechanics/character/full_body/foot_rig.gd")
var feet: Rig
var controller: Controller
var actor: Node3D
var rig: Skeleton3D
var _aim_heading := NAN
var active := false
var _debug := false
var pose_action: Callable
var move_action: Callable
const ActiveRagdoll = preload("res://mechanics/character/full_body/active_ragdoll.gd")
var doll: ActiveRagdoll
var paired := false

func in_physics_action() -> bool:
	return paired or (doll != null and doll.active)

func camera_framing() -> float:
	if not in_physics_action() or not rig: return 0.
	var hip := rig.global_transform*rig.get_bone_global_pose(rig.find_bone("pelvis"))
	var height: float = hip.origin.y-lab.walker.global_position.y
	return maxf(.52 if paired else 0.,1.-smoothstep(.24,1.,height))

func knock_down() -> void:
	if not active or in_physics_action() or not doll: return
	if (seat and seat.phase!=0) or (traversal and traversal.active) or lab.walker.crouch_slide.active: return
	if not doll.can_recover():
		lab.get_node("Caption").say("Install the 5.9 recovery clips first",2.)
		return
	if lab.gear.loadout.current or lab.gear.loadout.requested:
		lab.get_node("Caption").say("Holster with H before falling",1.3)
		return
	doll.fall(lab.walker.velocity-lab.model.global_basis.z*1.5)

@export var motor := preload("res://mechanics/character/full_body/motor.gd").new()
const Mover = preload("res://mechanics/character/full_body/mover.gd")
const CmcTrajectory = preload("res://mechanics/character/full_body/cmc_trajectory.gd")
var _cmc
var goal := Vector3.ZERO
var low := false
var normal_run := true
var strafing := true
var aim_requested := false
var world_input := Vector2.ZERO
var _face_camera := false
var _forward_limit := 0.
var air_phase := -1.
var _descent := 0.
var zero_gravity := false
var _prior_view_yaw := NAN
var _view_rate := 0.
var _last_clearance_yaw := INF
var _turn_clearance_time := 0.

func _ready() -> void:
	ground_contact_soles = ground_contact_soles or "--ground-soles" in OS.get_cmdline_user_args()
	call_deferred("_attach")

func start_with_mover() -> void:
	if motor is Mover: return
	_cmc = motor
	motor = Mover.new()
	strafing = false
	lab.walker.crouch_slide.dynamics = motor

func _attach() -> void:
	var w = lab.walker
	if ResourceLoader.exists(bank_path):
		bank = load(bank_path) as Bank
	if not bank:
		push_error("GASP motion archive unavailable at " + bank_path)
		lab.get_node("Caption").say("GASP · Animation bank unavailable",6.)
		return
	actor = skin.instantiate()
	lab.model.add_child(actor)
	actor.rotation.y = PI
	actor.hide()
	rig = actor.find_child("Skeleton3D",true,false)
	w.traveller.pose_driver = _animate
	w.movement_driver = _move
	lab.prediction_source = _prediction
	lab.trajectory_display_source = func() -> Dictionary: return _display_trajectory
	actor.show()
	active = true
	lab.gear.bind_native(rig,actor.transform*rig.transform)
	w.walk_speed = motor.walk
	w.crouch_speed = motor.crouch
	var drop: float = w.standing_height-w.capsule.height
	w.standing_height = 1.72
	w.standing_center = .87
	w.capsule.radius = .30
	w.crouch_drop = .52
	w.floor_snap_length = .035
	w.capsule.height = w.standing_height-minf(drop,w.crouch_drop)
	w.body.position.y = w.standing_center-.5*minf(drop,w.crouch_drop)
	w.traveller.reset_interpolation()
	rig.reset_bone_poses()
	controller = Controller.new(bank,rig,motor,motion_settings)
	controller.trajectory_floor = _query_trajectory_floor
	if not lean_profile_path.is_empty() and ResourceLoader.exists(lean_profile_path):
		var profile := load(lean_profile_path) as Controller.LeanProfile
		if profile:
			controller.lean_layer = Controller.LeanProfile.Driver.new(profile,rig)
	if not traversal_path.is_empty():
		var actions := load(traversal_path) as Bank
		if actions and actions.bones == bank.bones:
			traversal = Traversal.new(actions)
		else:
			push_error("Missing or incompatible traversal data")
	doll = ActiveRagdoll.new(w,lab.model,controller)
	feet = Rig.new(rig,w)
	feet.ground_contact_soles = ground_contact_soles

func switch_motor() -> String:
	var w = lab.walker
	if not active or in_physics_action() or not w.is_on_floor() or w.crouch_slide.active or (traversal and traversal.active) or (seat and seat.phase != 0):
		return "Stand on the ground to switch controllers"
	if motor is Mover:
		motor = _cmc
		strafing = true
	else:
		_cmc = motor
		motor = Mover.new()
		strafing = false
	w.crouch_slide.dynamics = motor as Mover
	w.walk_speed = motor.walk
	w.crouch_speed = motor.crouch
	controller.motor = motor
	controller.player.select_graph(motor is Mover)
	controller.resume_motion(w.global_position,w.velocity.slide(Vector3.UP))
	return "Mover" if motor is Mover else "CMC"

func reset_motor() -> void:
	_prior_view_yaw = NAN
	if motor is Mover: motor.reset_motion()

func _face_aim(delta: float) -> void:
	var w = lab.walker
	var heading: float = lab.model.global_rotation.y
	var focus: float = w.focus_weight if w.is_on_floor() and lab.gear.loadout.held else 0.
	if is_nan(_aim_heading):
		if focus == 0.: return
		_aim_heading = heading
	var goal_yaw := lerp_angle(heading,w.traveller.orbit.yaw,focus)
	_aim_heading = rotate_toward(_aim_heading,goal_yaw,delta*10.)
	lab.model.global_rotation.y = _aim_heading
	if focus == 0. and absf(angle_difference(heading,_aim_heading)) < .001:
		_aim_heading = NAN

func _move(dt: float, direction: Vector3, command, jump: bool) -> bool:
	if not active: return false
	var w = lab.walker
	if doll.active:
		var intent := ""
		if command.crouch: intent = "crouch"
		elif not direction.is_zero_approx(): intent = "run" if command.sprint or normal_run else "walk"
		doll.move(dt,intent)
		reset_motor()
		air_phase = -1.
		goal = Vector3.ZERO
		return true
	paired = move_action.is_valid() and move_action.call(dt)
	if paired:
		reset_motor()
		air_phase = -1.
		return true
	if seat and seat.phase!=0 and seat.advance(dt,w,controller,not direction.is_zero_approx(),command.sprint):
		reset_motor()
		air_phase = -1.
		return true
	var mover := motor as Mover
	var flat: Vector3 = w.velocity.slide(Vector3.UP)
	var grounded: bool = w.is_on_floor()
	var slide = w.crouch_slide
	low = (command.crouch and command.active) or (w.capsule.height<w.standing_height-.005 and w.test_move(w.global_transform,Vector3.UP*(w.standing_height-w.capsule.height)))
	if not world_input.is_zero_approx() and command.active:
		direction = Vector3(world_input.x,0.,world_input.y).normalized()
	var facing := Vector3.FORWARD.rotated(Vector3.UP,w.traveller.orbit.yaw)
	_face_camera = (strafing or aim_requested) and w.traveller.view==1
	var sprint: bool = command.sprint and not (mover and aim_requested) and motor.can_sprint(direction,facing,_face_camera)
	_forward_limit = motor.crouch if low else (motor.sprint if sprint else (motor.run if normal_run else motor.walk))
	if mover and sprint and not low: _face_camera = false
	var speed := motor.speed_limit(_forward_limit,flat,facing,_face_camera)
	# As in SandboxCharacter_CMC, both the camera and keys supply world input.
	goal = direction*speed
	if traversal and traversal.move(dt,w,controller,direction,jump or (command.active and command.jump_held and w.allow_jump),low):
		var real_velocity: Vector3 = w.get_real_velocity()
		if mover:
			mover.reset_motion(w.velocity.slide(Vector3.UP),true)
			mover.trajectory.update(dt,w.global_position,w.global_rotation.y,real_velocity,0.,Callable())
		else:
			controller.search._cmc.advance_history(dt,w.global_position,real_velocity,w.global_rotation.y)
		_descent = 0.
		w.sprint_blend = smoothstep(motor.walk,motor.sprint,w.velocity.slide(Vector3.UP).length())
		w.traveller.orbit.cancel_turn()
		air_phase = 1.99 if traversal.finished and traversal.probe.kind=="Vault" else -1.
		_aim_heading = NAN
		return true
	var jump_velocity := float(w.velocity.y)
	var motion_input := direction
	if mover and slide.active:
		# The camera computes the heading. Keep partial stick deflection for
		# both the live slide's target speed and its predicted trajectory.
		motion_input *= minf(command.axis.length(),1.)
	if slide.active:
		flat = mover.move_slide(flat,motion_input,dt,slide.age,w.get_floor_normal()) if mover else slide.move(flat,direction,dt)
	elif grounded:
		# CharacterMover accepts a grounded jump while crouching or sliding.
		if jump and (mover or not low):
			jump_velocity = motor.jump_speed
			grounded = false
		# The jump impulse enters Falling before the movement mode generates the step.
		flat = motor.advance(flat,direction,_forward_limit,dt,mover != null and not grounded,speed)
	elif mover:
		flat = mover.advance(flat,direction,_forward_limit,dt,true,speed)
	# CMC preserves takeoff momentum. Mover has its own air control.
	var view_yaw: float = w.traveller.orbit.yaw
	_view_rate = 0. if is_nan(_prior_view_yaw) else angle_difference(_prior_view_yaw,view_yaw)/dt
	_prior_view_yaw = view_yaw
	if mover:
		var target: float = w.global_rotation.y
		if _face_camera: target = w.traveller.orbit.yaw
		elif not direction.is_zero_approx(): target = atan2(-direction.x,-direction.z)
		w.traveller.orbit.cancel_turn()
		w.global_rotation.y = mover.advance_facing(w.global_rotation.y,target,flat.length(),dt,not direction.is_zero_approx(),not grounded,slide.active,_view_rate)
	elif _face_camera and grounded:
		w.traveller.orbit.cancel_turn()
		w.global_rotation.y = w.traveller.orbit.yaw
	elif not direction.is_zero_approx():
		w.traveller.orbit.cancel_turn()
		var desired := atan2(-direction.x,-direction.z)
		if grounded:
			w.global_rotation.y = desired
	elif w.traveller.view != 0 and grounded:
		w._face_travel(direction,dt)
	var fall := 0.
	if not grounded:
		if mover:
			# UE's falling mode sweeps with the proposed end-of-step velocity.
			jump_velocity = mover.advance_vertical(jump_velocity, dt, zero_gravity)
		elif not zero_gravity:
			fall = motor.gravity * dt
	w.velocity = flat+Vector3.UP*(jump_velocity-.5*fall)
	_descent = maxf(0.,-w.velocity.y)
	w.move_and_slide()
	if w.is_on_floor():
		if air_phase>=1. and air_phase<2.:
			air_phase = 2.
		elif air_phase>=2.:
			air_phase += dt/.3
			if air_phase>=3.: air_phase = -1.
		w.velocity.y = 0.
	else:
		w.velocity.y -= .5*fall
		air_phase = clampf(1.5-.5*w.velocity.y/motor.jump_speed,1.,1.999)
	if mover:
		var velocity: Vector3 = w.velocity
		if w.is_on_wall() and w.is_on_floor():
			velocity = w.get_real_velocity().slide(Vector3.UP)
		mover.update_trajectory(dt,w.global_position,w.global_rotation.y,velocity,motion_input,
				_forward_limit,not w.is_on_floor(),slide.age if slide.active else -1.,
				w.get_floor_normal(),zero_gravity)
	w.sprint_blend = smoothstep(motor.walk,motor.sprint,flat.length())
	return true

func _query_trajectory_floor(start: Vector3, end: Vector3) -> float:
	var w = lab.walker
	# Convert the walker origin to the capsule sole before tracing in Godot.
	# The trajectory library applies the 0.01 cm floor offset after a hit.
	var sole := Vector3.UP * float(w.body.position.y - .5 * w.capsule.height)
	var ray := PhysicsRayQueryParameters3D.create(start + sole, end + sole, w.collision_mask, [w.get_rid()])
	var hit: Dictionary = w.get_world_3d().direct_space_state.intersect_ray(ray)
	return hit.position.y - sole.y if not hit.is_empty() else -INF

func _animate(delta: float) -> Skeleton3D:
	if not _traversal_preview.is_empty():
		_traversal_preview = {}
	if not _display_trajectory.is_empty():
		_display_trajectory = {}
	if not active: return null
	var w = lab.walker
	var slide = w.crouch_slide
	if doll.active:
		doll.pose()
		lab.gear.carry_native(delta)
		return rig
	if paired:
		lab.model.global_transform = Transform3D(Basis(Vector3.UP,controller.yaw),controller.origin)
		lab.gear.carry_native(delta)
		return rig
	if (traversal and traversal.active) or (seat and seat.phase!=0):
		lab.model.global_transform = Transform3D(Basis(Vector3.UP,controller.yaw),controller.origin)
		feet.resolve(w.global_position,controller.player.pose,false,false,delta)
		lab.gear.carry_native(delta)
		if _debug:
			lab.get_node("Caption").say(controller.player.current.key,.25)
		_update_trajectory_display()
		return rig
	var wall: bool = w.is_on_wall() and w.is_on_floor()
	var airborne: bool = not w.is_on_floor()
	var travel: Vector3 = w.velocity.slide(Vector3.UP)
	if wall:
		travel = w.get_real_velocity().slide(Vector3.UP)
	var intent := travel if airborne else goal
	controller.strafe_limit = _forward_limit if _face_camera else 0.
	controller.requested_gait_speed = _forward_limit
	controller.update(delta,w.global_position,w.global_rotation.y,travel,intent,
			low,air_phase,slide.age,slide.remaining if slide.active else 0.,
			w.traveller.orbit.turn_remaining() if w.traveller.view != 0 else 0.,wall,_descent,w.velocity.y,_view_rate)
	lab.model.global_transform = Transform3D(Basis(Vector3.UP,controller.yaw),controller.origin)
	_face_aim(delta)
	# A foot can still be releasing the old support when the new heading
	# has settled. Keep swing clearance available through that handoff.
	if is_finite(_last_clearance_yaw) and absf(angle_difference(_last_clearance_yaw, controller.yaw)) > CLEARANCE_TURN_RATE * delta:
		_turn_clearance_time = CLEARANCE_TURN_HOLD
	else:
		_turn_clearance_time = maxf(0., _turn_clearance_time - delta)
	_last_clearance_yaw = controller.yaw
	feet.release_control = controller.settings.release_control
	feet.avoid_shoe_overlap = controller.state == "Pivot" or _turn_clearance_time > 0.
	# Mover's Procedural_Feet applies placement during ground movement,
	# while AllowFootPinning only permits locks in its Walking mode.
	# CMC retains its IsMoving gate and authored slide poses.
	var mover_feet := motor is Mover
	feet.allow_pinning = not slide.active if mover_feet else (not goal.is_zero_approx() and not travel.is_zero_approx())
	feet.landing_transfer = controller.landing_transfer and (not goal.is_zero_approx() or travel.length_squared() > .01)
	var supported: bool = w.is_on_floor() and (mover_feet or controller.state not in ["Slide","SlideIn","Recover"])
	feet.resolve(w.global_position,controller.player.pose,supported,controller.state=="Stop",
			delta,controller.lean,controller.player.layers.size()>1,w.focus_weight*smoothstep(0.,1.5,travel.length()))
	if airborne and _descent > 0.:
		feet.clear_descending_feet(w.global_position)
	var view := Vector2.INF
	if airborne and w.traveller.view != 0:
		var orbit = w.traveller.orbit
		view = Vector2(orbit.yaw,orbit.pitch) + w.traveller.glance
	controller.air_look.apply(delta,airborne,controller.yaw,view)
	lab.gear.solve_native(delta)
	if traversal and lab._preview and not low and w.allow_jump and w.external_input and w.external_input.active:
		var mover := motor as Mover
		var history := mover.trajectory_snapshot() if mover else controller.search.trajectory_snapshot()
		_traversal_preview = traversal.preview(delta, w, controller, history,
			Mover.Trajectory.HISTORY_COUNT if mover else CmcTrajectory.HISTORY_COUNT, mover == null)
	_update_trajectory_display()
	if pose_action.is_valid(): pose_action.call(delta,lab.model.global_transform)
	if _debug:
		var clip := controller.player.current
		var query := controller.search
		var score := "%.3f" % query.best_cost if is_finite(query.best_cost) else "-"
		lab.get_node("Caption").say("%s   ·   %s   ·   %d / %d\nLast query   %s cost   ·   %d poses   ·   %d skipped   ·   %d layers" % [controller.group,clip.source_key,clip.frame,clip.end,score,query.candidates,query.pruned,controller.player.layers.size()],.25,true)
	return rig

func _update_trajectory_display() -> void:
	if not lab._preview:
		return
	var snapshot := _prediction()
	if snapshot.is_empty():
		return
	const PROJECT := &"project_trajectory_to_floor"
	if not ClassDB.class_exists(CmcTrajectory.KERNEL) or not ClassDB.class_has_method(CmcTrajectory.KERNEL, PROJECT):
		_display_trajectory = snapshot
		return

	var w = lab.walker
	var space: PhysicsDirectSpaceState3D = w.get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.new()
	ray.collision_mask = w.collision_mask
	ray.exclude = [w.get_rid()]
	var floor_normal_limit: float = cos(w.floor_max_angle)
	var clearance: float = w.floor_snap_length + w.safe_margin
	var last_height: Array[float] = [w.global_position.y]
	var query := func(start: Vector3, end: Vector3) -> float:
		# Use the reached height to avoid projecting up to a ceiling when
		# the trajectory is already underneath it.
		start.y = minf(start.y, maxf(last_height[0], end.y) + clearance)
		ray.from = start
		ray.to = end
		var hit := space.intersect_ray(ray)
		if hit.is_empty() or hit.normal.y < floor_normal_limit:
			last_height[0] = end.y
			return -INF
		last_height[0] = hit.position.y
		return last_height[0]
	var points: PackedVector3Array = ClassDB.class_call_static(CmcTrajectory.KERNEL, PROJECT,
		snapshot.points, snapshot.times, query)
	if points.size() == snapshot.points.size():
		snapshot = snapshot.duplicate()
		snapshot.points = points
	_display_trajectory = snapshot

func _prediction() -> Dictionary:
	if not active or in_physics_action() or not controller or controller.state=="":
		return {}
	if lab._preview and not _traversal_preview.is_empty():
		return _traversal_preview
	var mover := motor as Mover
	var snapshot := mover.trajectory_snapshot() if mover else controller.search.trajectory_snapshot()
	if traversal and traversal.active:
		return traversal.prediction(snapshot,
			Mover.Trajectory.HISTORY_COUNT if mover else CmcTrajectory.HISTORY_COUNT, mover == null)
	return snapshot

func _input(event: InputEvent) -> void:
	if not actor or not event is InputEventKey or not event.pressed or event.echo: return
	match event.physical_keycode:
		KEY_F7: _debug = not _debug
		KEY_F8:
			normal_run = not normal_run
			lab.get_node("Caption").say("W  ·  Run" if normal_run else "W  ·  Walk",1.5)
