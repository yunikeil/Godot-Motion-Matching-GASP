"""Record actual UE 5.9 GASP traversal trajectories from a disposable project.

Run with UnrealEditor-Cmd -ExecutePythonScript=ABSOLUTE_SCRIPT -RenderOffscreen
-NoMouse -NoSound -unattended -UseFixedTimeStep -FPS=60. Set
GASP_DEBUG_DRAW_MODE to Mover or CMC, and GASP_TRAJECTORY_OUTPUT to the output folder.
Set GASP_TRAVERSAL_ROUTE to Hurdle, Climb or Vault. Start a fresh session for each route.
"""
import json
import os
from pathlib import Path
import re
import traceback

import unreal as ue

mode = os.environ.get("GASP_DEBUG_DRAW_MODE", "Mover")
route_filter = os.environ["GASP_TRAVERSAL_ROUTE"]
out = Path(os.environ["GASP_TRAJECTORY_OUTPUT"])
out.mkdir(parents=True, exist_ok=True)
levels = ue.get_editor_subsystem(ue.LevelEditorSubsystem)
editor = ue.get_editor_subsystem(ue.UnrealEditorSubsystem)
levels.load_level("/Game/Levels/DefaultLevel")
start, = (actor.get_actor_location() for actor in
          ue.get_editor_subsystem(ue.EditorActorSubsystem).get_all_level_actors()
          if actor.get_class().get_name() == "PlayerStart")
game_mode = ue.load_class(None, "/Game/Blueprints/GM_Sandbox.GM_Sandbox_C")
path = f"/Game/Blueprints/SandboxCharacter_{mode}.SandboxCharacter_{mode}_C"
ue.get_default_object(game_mode).set_editor_property("DefaultPawnClass", ue.load_class(None, path))

# Coordinates from the exported DefaultLevel, relative to PlayerStart.
routes = [
    ("Hurdle", -24, 0, -32, 2.1, .86),
    ("Climb", -16, 0, -32, 2.1, .86),
    ("Vault", -16, 2.5, -47.8, 2.1, .86),
]
routes = [route for route in routes if route[0] == route_filter]
if not routes:
    raise ValueError(f"Unknown GASP_TRAVERSAL_ROUTE: {route_filter}")
number = r"([-+0-9.eE]+)"
pattern = re.compile(
    rf"Facing=\(X={number},Y={number},Z={number},W={number}\),"
    rf"Position=\(X={number},Y={number},Z={number}\)(?:,TimeInSeconds={number})?"
)
report = {}
frame = 0
trigger = None
settling = 0
montage_seen = False


def vector(v):
    return [v.x, v.y, v.z]


def samples(text):
    rows = []
    for match in pattern.finditer(text):
        values = [float(value or 0) for value in match.groups()]
        rows.append({"quaternion": values[:4], "position": values[4:7], "time": values[7]})
    if not rows or len(rows) != text.count("Facing="):
        raise ValueError(f"Incomplete trajectory sample export: {text[:500]}")
    return rows


def command(world, value):
    ue.SystemLibrary.execute_console_command(world, value)


def stop(world, error=None):
    if error:
        report["error"] = error
    name = f"{mode.lower()}-ue59-traversal-{route_filter.lower()}.json"
    (out / name).write_text(json.dumps(report), encoding="utf-8")
    ue.log(f"GASP traversal capture finished: {name}")
    ue.unregister_slate_post_tick_callback(handle)
    command(world, "Input.-key W")
    command(world, "Input.-key SpaceBar")
    levels.editor_request_end_play()
    ue.EditorPythonScripting.set_keep_python_script_alive(False)
    ue.SystemLibrary.quit_editor()


def tick(_elapsed):
    global frame, trigger, settling, montage_seen
    world = editor.get_game_world()
    if not world:
        return
    try:
        actor = ue.GameplayStatics.get_player_pawn(world, 0)
        if not actor:
            return
        frame += 1
        if frame < 110:
            return
        name, x, height, z, distance, near = routes[0]
        if name not in report:
            command(world, "a.PoseSearchTrajectory.UseWarpedMontage 1")
            actor.set_actor_location_and_rotation(
                ue.Vector(start.x - 100 * (z + distance), start.y + 100 * x, height * 100 + 89),
                ue.Rotator(yaw=0), False, True)
            actor.get_controller().set_control_rotation(ue.Rotator(yaw=0))
            report[name] = []
            trigger = None
            settling = 0
            montage_seen = False
        settling += 1
        if settling == 25:
            command(world, "Input.+key W")
        p = actor.get_actor_location()
        if trigger is None and (p.x >= start.x - 100 * (z + near) or settling == 110):
            trigger = frame
            command(world, "Input.+key SpaceBar")
        if trigger is None:
            return
        age = frame - trigger
        if age == 4:
            command(world, "Input.-key SpaceBar")
        mesh = actor.get_editor_property("SkeletalMesh") if mode == "Mover" else actor.mesh
        anim = mesh.get_anim_instance()
        asset = anim.get_current_active_montage()
        montage = asset.get_name() if asset else None
        montage_seen = montage_seen or bool(montage)
        trajectory = anim.get_editor_property("Trajectory").export_text()
        report[name].append({
            "age": age, "position_cm": vector(p), "mesh_cm": vector(mesh.get_world_location()),
            "velocity_cm_s": vector(actor.get_velocity()), "montage": montage,
            "montage_seconds": anim.montage_get_position(asset) if asset else None,
            "samples": samples(trajectory),
        })
        if age >= 135 or (age > 28 and montage_seen and not montage):
            stop(world, None if montage_seen else f"No traversal montage observed on {name}")
    except Exception:
        stop(world, traceback.format_exc())


handle = ue.register_slate_post_tick_callback(tick)
ue.EditorPythonScripting.set_keep_python_script_alive(True)
levels.editor_request_begin_play()
