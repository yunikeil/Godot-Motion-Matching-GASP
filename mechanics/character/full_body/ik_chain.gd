extends Resource
## Three anatomical landmarks, named on the driver. Unmapped helper bones
## between them retain their local poses.
@export var upper: StringName
@export var middle: StringName
@export var end: StringName
## Blend the requested position and orientation against the FK pose.
@export_range(0.,1.,.01) var position_weight := 1.
@export_range(0.,1.,.01) var rotation_weight := 1.
## Relative influence on shared bones when goals conflict.
@export_range(0.,10.,.05) var pull := 1.
## Offset from the driver endpoint in the retargeted end bone's local axes.
@export var offset := Vector3.ZERO
## Flexion in degrees. Zero means the two segments form a straight line.
@export_range(0.,175.,.5) var minimum_bend := 1.
@export_range(0.,175.,.5) var maximum_bend := 155.
## Maximum upper segment swing away from the transferred animation.
@export_range(0.,180.,.5) var swing_limit := 90.
## Used for straight limbs with no defined bend plane, in target skeleton space.
@export var fallback_pole := Vector3.BACK
