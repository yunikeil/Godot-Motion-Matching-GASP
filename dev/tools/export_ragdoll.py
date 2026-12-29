"""Collect the placed obstacle components in the local UE 5.9 RagdollLevel."""
import json
from pathlib import Path
import unreal as ue


def xyz(v):
    return [round(x, 5) for x in (v.x, v.y, v.z)]


def rotation(obj):
    a = obj.quaternion()
    return [a.x, a.y, a.z, a.w]


def motion(obj, kind):
    prop = obj.get_editor_property
    if kind.startswith("BP_PhysicsObstacle_"):
        table = "TurnTable" in kind
        mode = prop("Mover").get_editor_property("movement_modes")["FollowPath"]
        duration = mode.get_editor_property("one_way_playback_duration")
        points = mode.get_editor_property("path_patterns")[0].get_editor_property("path_points")
        # TurnTable follows two relative half turns with reverse playback.
        # The shuttle translates between two points relative to its origin.
        angles = [point.get_editor_property("rotation") for point in points]
        yaw = sum(angle.yaw for angle in angles)
        controller = prop("ChaosPathedMovementController").get_editor_property("initial_properties")
        if controller.get_editor_property("wants_reverse_playback"):
            yaw = -yaw
        return dict(duration=duration if table else 2*duration, auto=True, loop=True,
                    delta=xyz(points[-1].get_editor_property("location")),
                    angles=[0, yaw, 0], shuttle=not table)
    curve = prop("InterpBehavior")
    angle = prop("Rotation")
    data = dict(duration=prop("Duration"), delay=prop("StartDelay"), loop=prop("Loop"),
                auto=prop("AutoStart"), delta=xyz(prop("Location")),
                angles=[angle.pitch, angle.yaw, angle.roll],
                samples=[round(curve.get_float_value(t/100), 5) for t in range(101)])
    if not data["auto"]:
        box = prop("Trigger")
        data["trigger"] = dict(p=xyz(box.get_world_location()), q=rotation(box.get_world_rotation()),
                               extent=xyz(box.get_scaled_box_extent()))
    return data


levels = ue.get_editor_subsystem(ue.LevelEditorSubsystem)
if not levels.load_level("/Game/Levels/RagdollLevel"):
    raise RuntimeError("Unable to load RagdollLevel")
rows = []
for obj in ue.get_editor_subsystem(ue.EditorActorSubsystem).get_all_level_actors():
    kind = obj.get_class().get_name()
    row = dict(kind=kind, label=obj.get_actor_label(), p=xyz(obj.get_actor_location()),
               q=rotation(obj.get_actor_rotation()), s=xyz(obj.get_actor_scale3d()), parts=[])
    for comp in obj.get_components_by_class(ue.StaticMeshComponent):
        if comp.get_name().startswith("CameraProxyMeshComponent"):
            continue
        mesh = comp.get_editor_property("static_mesh")
        if not mesh:
            continue
        lo, hi = comp.get_local_bounds()
        row["parts"].append(dict(name=comp.get_name(), mesh=mesh.get_name(),
            p=xyz(comp.get_world_location()), q=rotation(comp.get_world_rotation()),
            s=xyz(comp.get_world_scale()), lo=xyz(lo), hi=xyz(hi),
            collision=str(comp.get_collision_enabled()), visible=comp.is_visible()))
    if kind.startswith(("BP_PhysicsObstacle_", "BP_SimpleObstacle_")):
        row["motion"] = motion(obj, kind)
    if kind == "Teleporter_Sender_C":
        destination = obj.get_editor_property("Destination")
        if destination:
            row["destination"] = destination.get_actor_label()
    rows.append(row)
out = Path(__file__).resolve().parents[2] / "scenes/demos/ragdoll_layout.json"
out.write_text(json.dumps(rows, indent=1), encoding="utf-8")
