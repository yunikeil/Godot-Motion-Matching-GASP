extends RefCounted

const Bank = preload("bank.gd")
const Search = preload("search.gd")
const Playback = preload("playback.gd")
const LeanProfile = preload("lean_profile.gd")
const AirLook = preload("air_look.gd")
var air_look: AirLook
const SLIDE_ENTRY_FADE := .105
const SLIDE_SEATED_FRAME := 30.
const SLIDE_RECOVERY_WINDOW := .235
const MOVER_END_WINDOW := .75
# BP_NotifyState_EarlyTransition on M_Relaxed_Slide_FootOut_Out_Moving_Run.
const MOVER_RUN_SLIDE_EXIT_NOTIFY := .8524688
const LAUNCH_FADE := .15
const LAND_FADE := .20
const LAND_TRANSFER_FADE := .15
const TURN_TRIGGER := 50. * PI / 180.
const STOP_SETTLE := .20
const SHORT_PUSH := .23
var bank: Bank
var motor: Resource
var settings: Search.Settings
var search: Search
var player: Playback
const Graph = preload("anim_graph.gd")
const MoverChooser = preload("mover_chooser.gd")
var chooser: MoverChooser
const MoverMotor = preload("mover.gd")
var graph_root := Graph.Root.new()
var sparse := false
var state := ""
var group := ""
var yaw := 0.
var lean := 0.
var lean_layer: LeanProfile.Driver
var _previous_velocity := Vector3.ZERO
var _last_travel := Vector3.ZERO
var _forecast: MoverMotor
var _candidate_group := ""
var origin := Vector3.ZERO
var _point := Vector3.ZERO
var _last_speed := 0.
var _last_input := Vector3.ZERO
var _constrained := false
var _cooldown := 0.
var _requery := 0.
var _hold := 0.
var strafe_limit := 0.
var requested_gait_speed := -1.
var _sector := ""
var _pan_rate := 0.
var _strafe_take_sector := ""
var _gait := ""
var _low := false
var _impact_speed := 0.
var _off_edge := false
var _jump_style := ""
var landing_transfer := false
var trajectory_floor: Callable
var _target := 0.
var _turn_goal := 0.
var _mover_chooser_clip := false
const Steering = preload("steering.gd")
var steering := Steering.new()

func _init(data: Bank, rig: Skeleton3D, dynamics: Resource, options: Search.Settings = null):
	settings = options if options else Search.Settings.new()
	motor = dynamics
	bank = data
	search = Search.new(data,motor,settings)
	player = Playback.new(data,rig,settings)
	player.select_graph(motor is MoverMotor)
	air_look = AirLook.new(rig)

func _play(mode: String, key: String, first := 0., fade := .15, loop := false, choice := {}) -> void:
	var transfer := landing_transfer and mode in ["Start", "Pivot", "Stop", "Loop"]
	state = mode
	_mover_chooser_clip = false
	# Get_MMBlendTime and the sample's FastFeet+Root weight profile.
	# Slides use the separate explicit montage timings.
	var profiled := mode not in ["Slide","SlideIn","Recover"]
	if profiled:
		if transfer:
			fade = LAND_TRANSFER_FADE
		elif mode == "Turn":
			fade = .16
		elif mode != "Idle":
			# Get_MMBlendTime uses the short blend only while rising
			# above 100 cm/s. A falling pose reselection keeps the
			# normal blend duration, even when it restarts the same take.
			fade = float(player.graph.get("blend",Search.GROUND_BLEND))
			if mode=="Launch" and search.vertical_velocity>1.:
				fade = LAUNCH_FADE
			elif mode=="Land":
				fade = LAND_FADE
	if motor is MoverMotor and player.graph.has("chooser"):
		if not chooser: chooser = MoverChooser.new()
		var selected: Dictionary = choice if choice else chooser.select(key,player,search)
		if selected:
			var row: Dictionary = selected.row
			player.play(selected.name,selected.frame,row.fade,loop,row.profile!="",selected.bank)
			player.current.key = selected.name.trim_prefix("M_Relaxed_") if mode in ["Launch","Land"] else key
			player.current.quadratic = row.curve=="QuadraticInOut"
			_mover_chooser_clip = true
			return
	player.play(key,first,fade,loop,profiled)

func _select(mode: String, label: String, prefix: String, first := 0, last := 2147483647, fade := .15) -> void:
	group = label
	var keys := PackedStringArray()
	var choices := search.database(label)
	for key in choices:
		if key.begins_with(prefix) and (mode!="Loop" or key==prefix):
			keys.append(key)
	if keys.is_empty():
		keys = choices
	if mode=="Start" and not landing_transfer:
		search.choose(keys)
	else:
		search.choose(keys,first,last)
	if landing_transfer and mode == "Start" and "_Reface_" in search.result and search.result.ends_with("_180"):
		# Touchdown already supplied the initial weight shift. Enter when
		# root rotation starts, which differs between left and right takes.
		var rows: PackedVector3Array = bank.features[search.result]
		var end := bank.count(search.result) - 1
		var arc := absf(rows[end*Bank.WIDTH].x - rows[0].x)
		while search.frame < end and absf(rows[search.frame*Bank.WIDTH].x-rows[0].x) < .1*arc:
			search.frame += 1
	_play(mode,search.result,search.frame,fade,mode=="Loop")

func _strafe_variants(sector: String) -> Array[String]:
	match sector:
		"LL": return ["LL","LR"]
		"RL": return ["RL","RR"]
		_: return [sector]

func _strafe_choose(pace: String, action: String, sector: String) -> bool:
	var label := ("Crouch_Walk" if pace=="Crouch" else "Stand_"+pace)+"_"+action+"s"
	var available := search.database(label,maxf(_last_speed,search.speeds[0].length()))
	var keys := PackedStringArray()
	for variant in _strafe_variants(sector):
		for foot in ["Lfoot","Rfoot"]:
			var key := "%s_%s_%s_%s" % [pace,action,variant,foot]
			if key in available: keys.append(key)
	if keys.is_empty(): return false
	search.choose(keys)
	return not search.result.is_empty()

# Eight authored approach directions from the CMC strafe database. Keep
# heading independent from velocity, including when braking to a stop.
func _strafe(speed: float, goal: Vector3, low: bool) -> bool:
	if strafe_limit<=0. or state in ["Slide","SlideIn","Recover","RecoverGrounded"]:
		_sector = ""
		_strafe_take_sector = ""
		return false
	var pace := "Crouch" if low else ("Sprint" if is_equal_approx(strafe_limit,motor.sprint) else ("Run" if strafe_limit>motor.walk else "Walk"))
	var label := "Crouch_Walk" if low else "Stand_"+pace
	var clip := player.current
	if goal.is_zero_approx():
		if _sector.is_empty(): return false
		if state=="Stop" and clip.age<_hold and absf(angle_difference(yaw,_target))<TURN_TRIGGER: return true
		if state != "Stop" and not low and motor is MoverMotor and speed > .42 and _mover_stop(speed):
			return true
		if state!="Stop" and maxf(speed,_last_speed)>.1 and _strafe_choose(_gait,"Stop",_sector):
			group = ("Crouch_Walk" if _gait=="Crouch" else "Stand_"+_gait)+"_Stops"
			_play("Stop",search.result,search.frame)
			_hold = speed/motor.braking + STOP_SETTLE
			return true
		_sector = ""
		return false
	var local := goal.rotated(Vector3.UP,-_target)
	var index := posmod(roundi(atan2(local.x,-local.z)*4./PI),8)
	var sector: String = ["F","FR","RL","BR","B","BL","LL","FL"][index]
	# W stays in the forward sector throughout a camera reversal. Match the
	# change of course in world space before considering a local strafe loop.
	if sector == "F" and not _constrained:
		var turning := absf(angle_difference(yaw,_target)) > 1.07
		if state == "Pivot" or (turning and (_sector == "F" or state in ["Idle","Turn","Stance"])):
			_sector = "F"
			return false
	var starting := state in ["","Idle","Stance","Turn"] or (state=="Stop" and speed<.65) or (pace=="Sprint" and _gait!=pace)
	var changed := _gait!=pace or _sector!=sector
	_low = low
	_gait = pace
	_sector = sector
	if starting and _strafe_choose(pace,"Start",sector):
		_strafe_take_sector = search.result.get_slice("_",2)
		group = label+"_Starts"
		_play("Start",search.result,search.frame)
		return true
	# Leave a complete ground blend before the recorded approach runs out.
	if not changed and (state=="Loop" or (state=="Start" and clip.frame<clip.end-Search.GROUND_BLEND*Bank.FPS)):
		if state=="Start" and not motor is MoverMotor and not search.starting:
			_candidate_group = label+"_Loops"
		return true
	var variants: Array[String]
	if changed or _strafe_take_sector.is_empty():
		variants = _strafe_variants(sector)
	else:
		variants.append(_strafe_take_sector)
	var loops := PackedStringArray()
	var available := search.database(label+"_Loops")
	for variant in variants:
		var key := pace+"_Loop_"+variant
		if key in available: loops.append(key)
	if loops.is_empty(): return false
	group = label+"_Loops"
	search.choose(loops)
	_strafe_take_sector = search.result.get_slice("_",2)
	_play("Loop",search.result,search.frame,.15,true)
	return true

func _idle(low: bool, fade := Search.GROUND_BLEND) -> void:
	group = "Crouch_Idles" if low else "Stand_Idles"
	var key := "Crouch_Idle_Loop" if low else "Stand_Idle_Loop"
	var frame := 0
	if key in search.database(group) and not search.pose.is_empty():
		search.choose([key])
		frame = search.frame
	_play("Idle",key,frame,fade,true)
	if motor is MoverMotor and fade < Search.GROUND_BLEND:
		# The chooser supplies the normal idle blend. A released tap already
		# requested a short blend so the outgoing start does not keep stepping.
		player.current.fade = minf(player.current.fade, fade)

func _mover_facing_delta(pivot := false) -> float:
	var visible := 0.
	var predicted_turn := 0.
	var heading := 0.
	for time in [0., .25, .75, 1.5]:
		var facing: Vector3 = motor.trajectory.sample(time).basis * Vector3.RIGHT
		var next := atan2(-facing.x, -facing.z)
		if time == 0.:
			visible = angle_difference(yaw, next)
		else:
			predicted_turn += angle_difference(heading, next)
		heading = next
	var facing_delta := visible + predicted_turn
	# The simulated capsule has committed to a side when the visual root
	# and destination are almost antiparallel. Preserve that trajectory arc.
	if pivot and absf(predicted_turn) >= deg_to_rad(135.) and absf(facing_delta) >= deg_to_rad(135.):
		facing_delta = absf(facing_delta) * signf(predicted_turn)
	return facing_delta

func _mover_stop(speed: float) -> bool:
	if not chooser or not motor.trajectory.available():
		return false
	var selection := chooser.select_stop(speed, _sector, _mover_facing_delta(), player, search)
	if selection.is_empty():
		return false
	var key: String = selection.name.trim_prefix("M_Relaxed_")
	group = "Stand_" + key.get_slice("_", 0) + "_Stops"
	_play("Stop", key, 0., Search.GROUND_BLEND, false, selection)
	_hold = maxf(player.current.fade, (player.current.end - 6 - player.current.frame) / Bank.FPS)
	_low = false
	return true

func _ground(speed: float, goal: Vector3, low: bool, recovery_support := -1) -> void:
	var moving := goal.length_squared()>.01
	var error := angle_difference(yaw,_target)
	var gait_speed := requested_gait_speed if motor is MoverMotor and requested_gait_speed > 0. else goal.length()
	var pace := "Crouch" if low else ("Sprint" if gait_speed>motor.run+.1 else ("Run" if gait_speed>motor.walk+.1 else "Walk"))
	var label := "Crouch_Walk" if low else "Stand_"+pace
	var clip := player.current
	var age := clip.age if clip else 0.
	var changed := low != _low
	_low = low
	if not moving:
		if state=="Land" and age<.72 and _jump_style=="Stand": return
		if state=="Stop" and changed and age<.30:
			_low = not low
			return
		if state=="Stop" and age < _hold and not changed and (speed>.1 or absf(error)<TURN_TRIGGER): return
		if state=="Turn" and age < _hold and not changed:
			return
		if state=="Stance" and clip.frame < clip.end-6 and not changed:
			if age < Search.GROUND_BLEND or absf(error)<TURN_TRIGGER: return
		if state not in ["Stop","Turn","Stance","Idle",""] and maxf(speed,_last_speed)>.42:
			if not low and motor is MoverMotor and _mover_stop(speed):
				return
			var gait := "Crouch_Walk" if low or _gait=="Crouch" else ("Stand_Sprint" if _last_speed>5.5 else ("Stand_Run" if _last_speed>3.7 else "Stand_Walk"))
			group = gait + "_Stops"
			var stop := ("Crouch" if gait == "Crouch_Walk" else gait.trim_prefix("Stand_")) + "_Stop_F_"
			if search.choose_stop(search.database(group,maxf(speed,_last_speed)), stop):
				_play("Stop", search.result, search.frame, Search.GROUND_BLEND)
			else:
				_select("Stop", group, stop)
			_low = gait=="Crouch_Walk"
			_hold = (player.current.end-6-player.current.frame)/Bank.FPS
			return
		if changed and state!="":
			_play("Stance","Transition_Stand_to_Crouch" if low else "Transition_Crouch_to_Stand")
			return
		if absf(error)>=TURN_TRIGGER and _cooldown<=0.:
			var turn := "Crouch_TurnInPlace" if low else "Stand_TurnInPlace"
			# Use the recorded side even around the +/-180 degree seam.
			var side := "_L" if error>0. else "_R"
			var expected := minf(PI,absf(error)+clampf(signf(error)*_pan_rate*.18,0.,PI*.33))
			var best := INF
			var key := ""
			for candidate in search.database(turn):
				if not candidate.ends_with(side): continue
				var rows: PackedVector3Array = bank.features[candidate]
				var arc := rows[(bank.count(candidate)-1)*Bank.WIDTH].x-rows[0].x
				var gap := absf(absf(arc)-expected)
				if gap < best:
					best = gap
					key = candidate
			group = turn
			_play("Turn",key)
			_hold = clampf(expected/3.3+.21,.55,1.12)
			_turn_goal = _target
			_cooldown = _hold+.03
			return
		if state!="Idle" or changed or not clip.key.begins_with("Crouch" if low else "Stand"):
			_idle(low)
		return

	# A landing is a continuation only while the recorded stride agrees
	# with the new command. A stationary landing has no outgoing step.
	var landing_start := landing_transfer and state == "Stop" and speed <= 1.1
	if state == "Land":
		var stationary := clip.key.begins_with("Jump_F_Land_Stand_")
		var redirect := absf(error) > 1.07 or _previous_velocity.dot(goal) < 0.
		var continuing := clip.key.begins_with("Jump_F_Land_" + pace + "_")
		if continuing and not redirect and not changed and age < .52:
			return
		landing_start = speed <= 1.1 or (stationary and speed < motor.walk) or (not redirect and speed < goal.length() * .65)
	# Get_TrajectoryTurnAngle compares desired acceleration to velocity.
	# Let the database compare both feet, both sides and every turn size.
	var local_goal := goal.rotated(Vector3.UP,-yaw)
	var course := search.speeds[0].signed_angle_to(local_goal,Vector3.UP)
	var pivoting := absf(course) >= deg_to_rad(30. if strafe_limit>0. else 45.)
	if state=="Pivot" and _gait==pace and not changed and clip.frame < clip.end-1:
		if not motor is MoverMotor and not landing_transfer:
			# Outside IsPivoting the playing asset still has a continuing
			# cost, but alternatives must come from the loop database.
			if not pivoting: _candidate_group = label+"_Loops"
			return
		if absf(angle_difference(_turn_goal,_target))<.8: return
	if pivoting and speed>.001 and state not in ["Idle","Turn","Stance"]:
		var db := label + "_Pivots"
		if motor is MoverMotor and chooser and motor.trajectory.available():
			var selection := chooser.select_pivot(pace, _mover_facing_delta(true), player, search)
			if selection:
				group = db
				var source: String = selection.name.trim_prefix("M_Relaxed_")
				var key := source
				var angle := source.get_slice("_", 2)
				if angle.is_valid_int():
					key = "%s_Turn_%s_%s_%s" % [pace, source.get_slice("_", 3), angle, source.get_slice("_", 4)]
				_play("Pivot", key, 0., Search.GROUND_BLEND, false, selection)
				_turn_goal = _target
				_gait = pace
				return
		var keys := search.database(db)
		if not keys.is_empty():
			search.choose(keys)
			if not search.result.is_empty():
				group = db
				_play("Pivot",search.result,search.frame,Search.GROUND_BLEND)
				_turn_goal = _target
				_gait = pace
				return
	if landing_start or state in ["","Idle","Turn","Stance"] or (state=="Stop" and speed<.65):
		_gait = pace
		var start := pace+"_Start_F_"
		if absf(error)>.95 and pace!="Crouch":
			start = pace+"_Reface_Start_F_"+("L_" if error>0. else "R_")
			_turn_goal = _target
		if not low and start==pace+"_Start_F_" and search.pose.size()>0:
			# From an asymmetric stance, release the foot behind the pelvis.
			var separation := search.pose[7].z-search.pose[5].z
			if absf(separation)>.14:
				start += "Rfoot" if separation>0. else "Lfoot"
		# Match the beginning of the push to the speed at contact. Starting
		# halfway through a turn from rest sweeps the raised foot across the floor.
		var last := 1
		if landing_start:
			var advanced := maxf(0.,_previous_velocity.dot(goal.normalized()))
			last = clampi(ceili(advanced * Bank.FPS / motor.acceleration_limit(speed,goal.length())),1,8)
		_select("Start",label+"_Starts",start,0,last,.2)
		return
	if state in ["Loop","Start","Accelerate","Decelerate","Pivot"] and _gait!=pace and not changed and _gait not in ["","Crouch"] and not low:
		var destination := label + "_Loops"
		var transitions := PackedStringArray()
		var prefix := "Transition_" + _gait + "_" if motor is MoverMotor else "Transition_"
		for key in search.database(destination):
			if key.begins_with(prefix) and "_to_" + pace + "_" in key:
				transitions.append(key)
		if not transitions.is_empty():
			group = destination
			search.choose(transitions)
			_play("Accelerate" if goal.length() > speed else "Decelerate", search.result, search.frame, .2)
			_gait = pace
			return
	# State_Controller transition 18 reads GetCurrentAssetTimeRemaining.
	var exit_frames := MOVER_END_WINDOW*Bank.FPS if motor is MoverMotor else 5.
	if state in ["Start","Accelerate","Decelerate"] and _gait==pace and clip.frame<clip.end-exit_frames:
		if state=="Start" and not motor is MoverMotor and not search.starting:
			_candidate_group = label+"_Loops"
		return
	_gait = pace
	var loop_group := label + "_Loops"
	var entering := state != "Loop" or group != loop_group
	var prefix := pace + "_Loop_"
	var straight_clip := prefix + "F"
	var course_angle := Vector3.FORWARD.signed_angle_to(search.speeds[0], Vector3.UP)
	# The nearest authored steering loops deviate by 20 degrees. Once
	# both measured and requested travel return to the straight sector,
	# a diagonal cycle is no longer valid for this query.
	var straight := absf(error) < deg_to_rad(10.) and absf(course_angle) < deg_to_rad(10.)
	var straighten := straight and clip != null and clip.key != straight_clip
	if entering or (age > .30 and _requery <= 0. and (straighten or clip.frame < clip.end - 21)):
		var loops := PackedStringArray()
		for key in search.database(loop_group):
			if key.begins_with(prefix) and (not straight or key == straight_clip):
				loops.append(key)
		_requery = .20 if sparse else .10
		if entering or straighten:
			group = loop_group
			search.choose(loops,0,2147483647,17,recovery_support,false,state in ["Recover","RecoverGrounded"])
			_play("Loop", search.result, search.frame, .2, true)
		elif not motor is MoverMotor and search.improve(clip.key, int(clip.frame), loops):
			_play("Loop", search.result, search.frame, .2, true)

func _jump_gait(speed: float) -> String:
	return "Stand" if speed<.6 else ("Sprint" if speed>5.5 else ("Run" if speed>3.7 else "Walk"))

func _cmc_air(phase: float, speed: float, descending: float) -> float:
	if phase < 2.:
		if state != "Launch":
			_jump_style = _jump_gait(speed)
			_off_edge = phase >= 1.5
			group = search.choose_cmc_jump(speed)
			_play("Launch",search.result,search.frame,LAUNCH_FADE,search.result=="Jump_Loop_Fall")
		_impact_speed = descending
	elif state != "Land":
		var gait := _jump_gait(speed)
		var intensity := "Heavy" if maxf(_impact_speed,descending)>=7. else "Light"
		group = "Stand_"+("Idle" if gait=="Stand" else gait)+"_Lands_"+intensity
		search.choose(search.database(group,speed))
		_play("Land",search.result,search.frame,LAND_FADE)
	return -1.

func _mover_jump_direction(speed: float) -> String:
	if speed<=.1 or strafe_limit<=0.:
		return "F"
	var travel := Vector3.FORWARD.signed_angle_to(search.speeds[0],Vector3.UP)
	var sector := posmod(roundi(travel/(PI*.5)),4)
	return ["F","LL","B","RL"][sector]

func _mover_air(phase: float, speed: float, descending: float) -> float:
	var gait := "Stand" if speed<=.1 else ("Walk" if speed<=2. else ("Run" if speed<=4. else "Sprint"))
	var direction := _mover_jump_direction(speed)
	if phase < 2.:
		if state != "Launch":
			if speed <= 1.: gait = "Stand"
			_impact_speed = 0.
			_jump_style = gait
			_off_edge = search.vertical_velocity <= .1
			group = "Jumps"
			var key := "Jump_Loop_Fall"
			if gait != "Stand" or not _off_edge:
				if direction == "F":
					var mode := "Off_" if _off_edge else "Start_"
					var take := "Run" if _off_edge and gait=="Sprint" else gait
					key = "Jump_F_"+mode+take+"_Lfoot"
				else:
					var authored := "LR" if direction=="LL" else direction
					var side := "Rfoot" if authored in ["B","RL"] and _off_edge else "Lfoot"
					key = "Jump_"+authored+("_Off_" if _off_edge else "_Start_")+side
			_play("Launch",key,0.,LAUNCH_FADE,key=="Jump_Loop_Fall")
		elif not player.current.cyclic and player.current.age > 0. \
				and player.current.end - player.current.frame <= .75 * Bank.FPS:
			_play("Launch","Jump_Loop_Fall",0.,LAUNCH_FADE,true)
		if descending > 0.: _impact_speed = descending
	elif state != "Land":
		var intensity := "Heavy" if _impact_speed >= 5. else "Light"
		if direction != "F" and gait=="Sprint": gait = "Run"
		group = "Stand_"+("Idle" if gait=="Stand" else gait)+"_Lands_"+intensity
		var key := "Jump_"+direction+"_Land_"+gait+"_"+intensity
		if direction=="F" or gait=="Stand": key += "_Lfoot"
		_play("Land",key,0.,LAND_FADE)
	return -1.

func _air(phase: float, speed: float, descending: float) -> float:
	return _mover_air(phase,speed,descending) if motor is MoverMotor and player.graph.has("chooser") else _cmc_air(phase,speed,descending)

func _mover_slide(active: bool, low: bool, goal: Vector3, started := false) -> void:
	group = "Slide_FootOut"
	if not active:
		var exit := "Idle_" + ("Crouch" if low else "Stand")
		if not goal.is_zero_approx():
			exit = "Moving_" + ("Crouch" if low else ("Run" if goal.length() > motor.walk + .1 else "Walk"))
		_low = low
		_play("Recover", group + "_Out_" + exit)
		_turn_goal = _target
	elif started or state not in ["SlideIn", "Slide"]:
		_play("SlideIn", group + "_Into_Rfoot")
	elif state == "SlideIn" and player.current.end - player.current.frame <= MOVER_END_WINDOW * Bank.FPS:
		# The chooser's Slide Loops table has a sequence but no output struct.
		var key := group + "_Loop"
		var source := "M_Relaxed_" + key
		if chooser.library.features.has(source):
			state = "Slide"
			player.play(source, 0., 0., true, false, chooser.library)
			player.current.key = key

func _mover_recover(speed: float, goal: Vector3, low: bool) -> void:
	var clip := player.current
	var moving := not goal.is_zero_approx()
	var moving_exit := "_Out_Moving_" in clip.key
	var reorient := moving and absf(angle_difference(_turn_goal, _target)) >= TURN_TRIGGER
	var setup_changed := low != _low or moving != moving_exit or reorient
	var clip_finishing := clip.end - clip.frame <= MOVER_END_WINDOW * Bank.FPS
	var gait_speed := requested_gait_speed if requested_gait_speed > 0. else goal.length()
	var notify_retransition: bool = clip.key == "Slide_FootOut_Out_Moving_Run" and moving \
			and not is_equal_approx(gait_speed, motor.run) and clip.frame >= MOVER_RUN_SLIDE_EXIT_NOTIFY * Bank.FPS
	if setup_changed or clip_finishing or notify_retransition:
		_ground(speed, goal, low)
	else:
		state = "RecoverGrounded"

func _slide(dt: float, remaining: float, low: bool, moving: bool, started := false) -> void:
	group = "Slide_FootOut"
	# Both entry clips reach the seated pose for the loop at native speed.
	if not started and remaining > 0. and state == "SlideIn" and player.current.frame < SLIDE_SEATED_FRAME:
		return
	if remaining < SLIDE_RECOVERY_WINDOW:
		if state not in ["Recover", "RecoverGrounded"]:
			var exit := ("Moving_" if moving else "Idle_")+("Crouch" if low else ("Walk" if moving else "Stand"))
			_low = low
			_play("Recover",group+"_Out_"+exit,0.,.09)
		return
	if started or state not in ["SlideIn","Slide","Recover","RecoverGrounded"]:
		# A slide entry plays at the authored rate. If the motion is
		# long enough to reach the seated pose, rank only takes that
		# can reach it before the physical recovery window starts.
		var available := maxf(0.,remaining-SLIDE_RECOVERY_WINDOW-dt)
		var first := ceili(SLIDE_SEATED_FRAME-available*Bank.FPS)
		search.choose_slide([group+"_Into_Lfoot",group+"_Into_Rfoot"],player.layers,SLIDE_ENTRY_FADE,first)
		_play("SlideIn",search.result,search.frame,SLIDE_ENTRY_FADE)
		search.adjust_slide_entry_fade(player,remaining,dt)
		return
	if state != "Slide":
		_play("Slide",group+"_Loop",0.,.12,true)

# Return to Pose Search from an externally driven action. Keep its outgoing
# pose for blending and the root history when traversal drove each sample.
func resume_motion(point: Vector3, velocity: Vector3, keep_history := false) -> void:
	_reset_stride()
	_point = point
	graph_root.reset(point,yaw)
	origin = point
	_target = yaw
	_turn_goal = yaw
	_previous_velocity = velocity
	_last_travel = velocity
	_last_speed = velocity.length()
	_gait = ""
	_cooldown = 0.
	_requery = 0.
	_hold = 0.
	steering.reset()
	air_look.reset()
	if lean_layer: lean_layer.reset()
	lean = 0.
	var previous_trajectory := search._cmc
	search = Search.new(bank,motor,settings)
	if keep_history:
		search._cmc = previous_trajectory
	search.pose = player.pose.duplicate()
	landing_transfer = false
	_low = false
	_jump_style = ""
	_impact_speed = 0.
	_off_edge = false
	state = "Traversal" if _last_speed >= motor.run-.01 else "Idle"

func _reset_stride() -> void:
	_last_input = Vector3.ZERO
	_constrained = false

# Only a physical obstruction constrains movement. A rotating camera
# can reduce capsule speed while the trajectory is still a sprint.
func _match_travel(velocity: Vector3, goal: Vector3, wall: bool) -> bool:
	_last_input = goal
	return wall and not goal.is_zero_approx() and velocity.length() < goal.length()

func _travel_loop(speed: float, low: bool) -> void:
	var pace := "Walk"
	if low:
		pace = "Crouch"
	elif speed > (motor.run+motor.sprint)*.5:
		pace = "Sprint"
	elif speed > (motor.walk+motor.run)*.5:
		pace = "Run"
	_low = low
	_hold = 0.
	_gait = pace
	var key := pace+"_Loop_F"
	if state=="Loop" and player.current.key==key: return
	group = "Crouch_Walk_Loops" if low else "Stand_"+pace+"_Loops"
	search.choose([key])
	_play("Loop",key,search.frame,.15,true)

# Sample the same angular spring at 0 and +0.1s, without advancing the
# live mover. Get_StrafeWarpDirection uses this interval in degrees/s.
func _warp_direction(facing: float, speed: float, airborne: bool, slide: bool) -> Vector3:
	if not motor is MoverMotor: return _last_travel
	if not _forecast: _forecast = MoverMotor.new()
	_forecast.run = motor.run
	_forecast.sprint = motor.sprint
	_forecast._yaw_rate = motor._yaw_rate
	var future := facing
	for step in 6:
		future = _forecast.advance_facing(future,_target,speed,1./60.,not _last_input.is_zero_approx(),airborne,slide,_pan_rate)
	var rate := rad_to_deg(angle_difference(facing,future))/.1
	if chooser: chooser.angular_speed = rate
	return Playback.strafe_warp_direction(_last_travel,search.near_velocity,rate)

func update(dt: float, point: Vector3, facing: float, velocity: Vector3, goal: Vector3,
		low: bool, jump_phase: float, slide_age: float, remaining: float, idle_turn := 0., wall := false, descending := 0., vertical := NAN, view_rate := 0.) -> void:
	var speed := velocity.length()
	if state=="" or _point.distance_squared_to(point)>1.:
		_reset_stride()
		air_look.reset()
		yaw = facing
		graph_root.reset(point,facing)
		lean = 0.
		if lean_layer:
			lean_layer.reset()
		_previous_velocity = velocity
		_last_travel = velocity
		origin = point
		_last_speed = speed
		search = Search.new(bank,motor,settings)
		player.layers.clear()
		player.reset_events()
		steering.reset()
		player.current = null
		state = ""
		_cooldown = 0.
		_requery = 0.
		_gait = ""
		_sector = ""
		_strafe_take_sector = ""
		landing_transfer = false
		_low = low
	_point = point
	if jump_phase>=0. or remaining>0. or state in ["Slide","SlideIn","Recover","RecoverGrounded"]:
		_reset_stride()
	else:
		_constrained = _match_travel(velocity,goal,wall)
		if _constrained:
			goal = velocity if speed>.16 else Vector3.ZERO
	var previous_target := _target
	_target = facing if strafe_limit>0. else (atan2(-goal.x,-goal.z) if goal.length_squared()>.01 else facing+idle_turn)
	var command_angle := angle_difference(previous_target,_target)
	var command_step := absf(command_angle)
	_pan_rate = command_angle/dt if command_step < 12.*dt and dt > 0. else 0.
	_cooldown -= dt
	_requery -= dt
	var strafe_ground := strafe_limit>0. and jump_phase<0. and remaining<=0. and state not in ["Slide","SlideIn","Recover","RecoverGrounded"]
	search.sparse = sparse
	# PoseHistoryCollector is downstream of FootPlacement and LegIK.
	# Capture the completed previous pose before evaluating new clips.
	if search.pose.size() >= 10 and player._feet.size()==2:
		search.pose[5] = player._game_point(player._feet[0])
		search.pose[7] = player._game_point(player._feet[1])
		if player._pelvis >= 0: search.pose[9] = player._game_point(player._pelvis)
	if player._pelvis >= 0:
		var pelvis := player.rig.get_bone_global_pose(player.slots[player._pelvis])
		search.pelvis_across = (pelvis.basis*Vector3.RIGHT).rotated(Vector3.UP,PI)
		search.pelvis_axis = (pelvis.basis*Vector3.DOWN).rotated(Vector3.UP,PI)
	search.vertical_velocity = vertical if not is_nan(vertical) else ((1.5-jump_phase)*2.*motor.jump_speed if jump_phase>=1. and jump_phase<2. else 0.)
	search.trajectory_floor = trajectory_floor
	search.predict(dt,point,yaw,velocity,goal,_target,strafe_limit if strafe_ground else 0.,jump_phase>=0. and jump_phase<2.,view_rate,facing)
	_candidate_group = ""
	var serial := search.search_serial
	var position := -1.
	if jump_phase >= 0.:
		landing_transfer = jump_phase >= 2.
	elif landing_transfer and (state not in ["Land","Start","Pivot","Stop"] or player.current.age > Search.GROUND_BLEND):
		landing_transfer = false
	if remaining > 0.:
		if motor is MoverMotor and player.graph.has("chooser"):
			_mover_slide(true, low, goal, slide_age <= dt)
		else:
			_slide(dt, remaining, low, not goal.is_zero_approx(), slide_age <= dt)
	# The motor reports the recovery window for another .3 seconds on the
	# ground. Consume touchdown once, never restart Land after a new command.
	elif jump_phase >= 0. and jump_phase < 2.:
		position = _air(jump_phase,speed,descending)
	elif jump_phase >= 2. and state == "Launch" and (motor is MoverMotor or maxf(_impact_speed,descending)>=7. or not (goal.is_zero_approx() and speed>.65)):
		position = _air(jump_phase,speed,descending)
	elif state in ["Slide", "SlideIn"]:
		if motor is MoverMotor and player.graph.has("chooser"):
			_mover_slide(false, low, goal)
		else:
			_slide(dt, 0., low, not goal.is_zero_approx())
	elif state in ["Recover", "RecoverGrounded"] and motor is MoverMotor and player.graph.has("chooser"):
		_mover_recover(speed, goal, low)
	elif state in ["Recover", "RecoverGrounded"]:
		var support := -1 if goal.is_zero_approx() else search.recovery_transfer_side(player.current)
		if player.current.frame < minf(16., player.current.end) and support < 0:
			# Keep the recorded step until ground placement can transfer support.
			state = "RecoverGrounded"
		else:
			_ground(speed,goal,low,support)
	elif state == "Start" and goal.is_zero_approx() and player.current.age < SHORT_PUSH and _last_speed < motor.walk:
		# A released tap ends before the first full push. Blend back from
		# the actual weight shift instead of sampling a running stop.
		_sector = ""
		_hold = 0.
		_cooldown = 0.
		_low = low
		_idle(low,.16)
	elif _strafe(speed,goal,low):
		pass
	elif _constrained and not goal.is_zero_approx():
		_travel_loop(speed,low)
	else:
		_ground(speed,goal,low)
	# The CMC motion matching node evaluates continuing and alternative
	# poses every update. Mover's state-driven BlendStack searches on entry.
	if not motor is MoverMotor and serial == search.search_serial and position < 0. \
			and (state in ["Start","Loop","Stop","Accelerate","Decelerate","Pivot"] or state in ["Launch","Land"]) \
			and search.update_match(player.current.key,player.current.frame,group,_candidate_group,player.current.rate):
		var next := "Loop" if state != "Launch" and "_Loop_" in search.result else state
		if _candidate_group:
			group = _candidate_group
			next = "Accelerate" if search.result.begins_with("Transition_") else "Loop"
		_play(next,search.result,search.frame,.2,next=="Loop" or search.result=="Jump_Loop_Fall")
	var clip := player.current
	if _constrained and state=="Loop":
		clip.rate = clampf(speed/maxf(clip.feature(0).y,.1),.16,1.5)
	elif not motor is MoverMotor and state in ["Launch","Land"]:
		clip.rate = search.cmc_jump_rate(clip.key,clip.frame)
	elif state == "Land" and not clip.key.begins_with("Jump_F_Land_Stand_"):
		clip.rate = Search.trajectory_play_rate(clip.rows,clip.frame,search.rate_speed_sum)
	elif position<0. and state in ["Start","Loop","Stop","Accelerate","Decelerate","Pivot"]:
		clip.rate = Search.trajectory_play_rate(clip.rows, clip.frame, search.rate_speed_sum)
	# The sample graph retains world-space travel even as the mesh rotates at rest.
	if velocity.length_squared() > .05*.05: _last_travel = velocity
	# IsMoving uses current velocity and input in CMC. Mover reads the
	# predicted velocity near one second, including the braking trajectory.
	var moving := velocity.abs().max_axis_index()
	var is_moving := absf(velocity[moving])>.001 and not goal.is_zero_approx()
	if motor is MoverMotor:
		var future := search.speeds[2]
		is_moving = absf(future[future.abs().max_axis_index()])>.1
	var airborne := jump_phase>=0. and jump_phase<2.
	steering.begin(player,search.query,motor is MoverMotor,is_moving,airborne,remaining>0.)
	player.steer_sample = steering.adjust
	var direction := _warp_direction(facing,speed,airborne,remaining>0.)
	if motor is MoverMotor and chooser:
		chooser.update_turn(dt,facing)
		if _mover_chooser_clip and not _constrained:
			clip.rate = chooser.play_rate(clip,speed)
	player.evaluate(dt,position,direction.rotated(Vector3.UP,-yaw),speed)
	player.steer_sample = Callable()
	if not motor is MoverMotor: search.track(clip.key,clip.frame,group)
	search.pose = player.pose.duplicate()
	_last_speed = speed
	if lean_layer:
		# Apply this after Pose Search and before foot placement. The
		# additive pose moves the IK targets as well as the visible legs.
		var acceleration := (velocity-_previous_velocity) / maxf(.00001,dt)
		var limit: float = motor.acceleration_limit(_previous_velocity.length(),goal.length()) \
				if goal.dot(velocity)>0. else motor.braking
		var amount := acceleration.limit_length(limit).dot(Vector3.RIGHT.rotated(Vector3.UP,facing)) / maxf(.001,limit)
		var gain := lerpf(.5,1.,clampf((speed-1.65)/2.1,0.,1.))
		lean_layer.update(dt,amount*gain)
	else:
		var bank_angle := 0.
		if state in ["Start","Loop","Accelerate","Decelerate"]:
			var turn_rate := _previous_velocity.signed_angle_to(velocity,Vector3.UP)/maxf(dt,.00001)
			bank_angle = clampf(atan2(speed*turn_rate,motor.gravity)*.19,-.21,.21)*smoothstep(2.,5.,speed)
		lean = lerpf(lean,bank_angle,1.-exp(-dt*10.))
	_previous_velocity = velocity
	# Get_OffsetRootRotationMode accumulates the blended root rotation.
	# External slots (traversal, seating, paired motion) bypass this graph
	# and initialize their new reference frame through resume_motion().
	var radius := settings.graph.translation_radius
	if radius < 0.: radius = player.graph.get("radius",0.)
	var linear := Graph.Root.Mode.INTERPOLATE if is_moving and not airborne else Graph.Root.Mode.RELEASE
	var linear_half := settings.graph.translation_half_life
	if linear_half == .20: linear_half = .30 if is_moving else .10
	graph_root.update(dt,point,facing,player.displacement.rotated(Vector3.UP,yaw),
			player.rotation_delta,linear,Graph.Root.Mode.ACCUMULATE,radius,linear_half,settings.graph.rotation_half_life)
	origin = graph_root.point
	yaw = graph_root.yaw
