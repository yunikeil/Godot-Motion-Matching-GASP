extends "res://dev/tests/gasp_test.gd"

const Steering = preload("res://mechanics/character/full_body/steering.gd")
const Graph = preload("res://mechanics/character/full_body/anim_graph.gd")
const Bank = preload("res://mechanics/character/full_body/bank.gd")
const Step := 1./60.

class Recording:
	var rows := PackedVector3Array()
	var before := 0.
	var frame := 0.
	var cyclic := false
	var yaw := 0.
	var end := 2

func test():
	var channel := Steering.Channel.new()
	channel.blend(true,.1,.1,Step)
	check(channel.alpha==1.,"First relevant sample")
	var spring := channel.correct(0.,0.,1.,Step,.4,.01,.5,1.5,true)
	check(absf(spring-.001871891)<1.e-7 and absf(channel.velocity-.18890258)<1.e-6,"UE 5.9 critical spring at 60 Hz")
	var seam := channel.correct(.1,deg_to_rad(170.),deg_to_rad(-170.),Step,.4,.01,.5,1.5,false)
	check(is_equal_approx(seam,.1*190./170.),"Steer through +/-180 on the authored side")
	channel.blend(false,.1,.1,.05)
	check(is_equal_approx(channel.alpha,.5),"Partial release")
	check(is_equal_approx(channel.correct(.1,1.,2.,Step,.4,.01,.5,1.5,false),.125),"Clamped ratio at half alpha")
	channel.blend(false,.1,.1,.05)
	check(channel.correct(.1,1.,2.,Step,.4,.01,.5,1.5,true)==.1,"Bypassed steering")

	var sample := Recording.new()
	sample.rows.resize(Bank.WIDTH*3)
	sample.rows[Bank.WIDTH] = Vector3(.1,0.,0.)
	sample.rows[Bank.WIDTH*2] = Vector3(.2,0.,0.)
	check(is_equal_approx(Steering.remaining_yaw(sample,4./Bank.FPS),.2),"End of non-looping clip")
	sample.cyclic = true
	check(is_equal_approx(Steering.remaining_yaw(sample,3.5/Bank.FPS),.35),"Root delta across wrap")
	sample.before = .5
	sample.frame = 1.
	check(is_equal_approx(Steering.remaining_yaw(sample,.5/Bank.FPS),.05),"Prediction starts at the sequence time seen in graph Update")
	check(is_equal_approx(Steering.curve([[.5,1.],[1.,0.]],.75),.5),"Asset steering alpha")
	var profiles := Graph.new()
	var cmc := profiles.parameters(false)
	var mover := profiles.parameters(true)
	check(cmc.setup==0 and cmc.angle_threshold==1. and cmc.steering_half==.4,"CMC Motion Matching path")
	check(mover.setup==1 and mover.turn_curve and mover.angle_threshold==-1. and mover.steering_blend==0.,"Mover BlendStack path")
	check(mover.steering_curves.has("M_Relaxed_Crouch_Turn_090_L_Rfoot"),"Relaxed steering curves")
	quit(1 if failed else 0)
