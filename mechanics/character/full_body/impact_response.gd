extends RefCounted

## Responses are optional, authored clips keyed by the affected zone.
const Action = preload("shove.gd")
var action: Action
var zone := ""
var point := Vector3.ZERO

func _init(data: Action.Bank):
	action = Action.new(data)

func hit(actor: CharacterBody3D, controller, location: Vector3, region: String) -> bool:
	zone = region
	point = location
	var key := "hit_"+zone
	if not action.available(key) or action.active: return false
	var record: Dictionary = action.bank.groups[key].front()
	action.begin({"key":key,"record":record,"time":0.},[actor],[controller])
	return true
