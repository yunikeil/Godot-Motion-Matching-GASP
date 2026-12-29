extends Resource
## Editable cost model for ordinary pose queries. Distances use metres.
## Keep all costs nonnegative so the trajectory bounds remain conservative.
@export_group("Pose search")
@export_range(0., 4., .01) var trajectory_weight := 1.
@export_range(0., 4., .01) var velocity_weight := 1.
@export_range(0., 4., .01) var body_weight := 1.
@export_range(0., 4., .01) var contact_weight := 1.
@export_range(0., 1., .01) var history_seconds := .30
@export_range(0., 1., .01) var repeat_penalty := .45
@export_range(0., 1., .01) var continuation_bias := .28
@export_range(.01, 1., .01) var change_ratio := .67
@export var use_bounds := true
@export var use_native := true
@export var use_ue_schema := true
@export var import_history := true
@export_group("Blend stack")
@export var graph := preload("anim_graph.gd").new()
## Per-bone speed multipliers. Unspecified bones use the sample profile.
@export var bone_speeds: Dictionary[StringName, float] = {}
@export_range(0., 1., .01) var spine_share := .50
@export_range(1., 30., .5) var warp_response := 8.
@export var release_control := true
@export_group("Crowd")
@export_range(0., 80., 1.) var sparse_distance := 9.
@export_range(0., 5., .25) var distance_margin := 1.5
@export_range(1, 4) var sparse_stride := 3
