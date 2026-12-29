extends Resource

const Chain = preload("res://mechanics/character/full_body/ik_chain.gd")

@export_range(1,32,1) var iterations := 12
@export_range(0.,.02,.0001) var tolerance := .0008
## Maximum displacement from the pelvis goal, in target skeleton units.
@export_range(0.,.5,.005) var pelvis_travel := .14
## Maximum local angle changes from animation, keyed by source name.
## Optional joints absent on the follower are skipped. Zero locks a joint.
@export var joint_limits: Dictionary[StringName,float] = {
	&"pelvis": 8., &"spine_01": 5., &"spine_03": 5., &"spine_05": 5.,
	&"clavicle_l": 12., &"clavicle_r": 12.
}
@export var chains: Array[Chain] = []

func _init() -> void:
	for side in ["_l","_r"]:
		var leg := Chain.new()
		leg.upper = "thigh"+side
		leg.middle = "calf"+side
		leg.end = "foot"+side
		leg.pull = 3.
		chains.append(leg)
		var arm := Chain.new()
		arm.upper = "upperarm"+side
		arm.middle = "lowerarm"+side
		arm.end = "hand"+side
		arm.maximum_bend = 150.
		arm.fallback_pole = Vector3.FORWARD
		chains.append(arm)
