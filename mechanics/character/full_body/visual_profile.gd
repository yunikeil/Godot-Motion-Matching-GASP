extends Resource
## Optional fourth visual for the GASP player. The driver retains gameplay,
## the capsule, attachments, ground contacts and motion matching.
@export var scene: PackedScene
@export var label := "Custom"
@export_range(-180.,180.,1.) var yaw_degrees := 180.
@export var offset := Vector3.ZERO
## Keys are source UEFN names. Values are target skeleton bone names.
@export var names: Dictionary[StringName,StringName] = {}

const IKSettings = preload("res://mechanics/character/full_body/body_ik_settings.gd")
## Clear this resource to transfer only the FK pose.
@export var body_ik: IKSettings = IKSettings.new()
