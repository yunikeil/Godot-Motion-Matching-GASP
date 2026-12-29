"""Capture trajectory transforms in a disposable GASP UE 5.9 project.

Run with UnrealEditor-Cmd -ExecutePythonScript=ABSOLUTE_SCRIPT -RenderOffscreen
-NoMouse -NoSound -unattended -UseFixedTimeStep -FPS=60. Set
GASP_DEBUG_DRAW_MODE to Mover or CMC, and GASP_TRAJECTORY_OUTPUT to the folder
for the diagnostic JSON and raw trace. The game mode change is session-local.
"""
from pathlib import Path
import os
import traceback
import json
import re
import unreal as ue

out = Path(os.environ["GASP_TRAJECTORY_OUTPUT"])
out.mkdir(parents=True, exist_ok=True)
mode = os.environ.get("GASP_DEBUG_DRAW_MODE", "Mover")
levels = ue.get_editor_subsystem(ue.LevelEditorSubsystem)
editor = ue.get_editor_subsystem(ue.UnrealEditorSubsystem)
levels.load_level("/Game/Levels/DefaultLevel")
game_mode = ue.load_class(None, "/Game/Blueprints/GM_Sandbox.GM_Sandbox_C")
path = f"/Game/Blueprints/SandboxCharacter_{mode}.SandboxCharacter_{mode}_C"
ue.get_default_object(game_mode).set_editor_property("DefaultPawnClass", ue.load_class(None, path))
frame = 0
output = []
captures = []
launch_frame = None
steps = []
number = r"([-+0-9.eE]+)"
sample_pattern = re.compile(
    rf"Facing=\(X={number},Y={number},Z={number},W={number}\),"
    rf"Position=\(X={number},Y={number},Z={number}\)(?:,TimeInSeconds={number})?"
)


def parse_sample_text(text):
    samples = []
    for match in sample_pattern.finditer(text):
        values = [float(value or 0) for value in match.groups()]
        samples.append({"quaternion": values[:4], "position": values[4:7], "time": values[7]})
    if not samples or len(samples) != text.count("Facing="):
        raise ValueError("Incomplete trajectory sample export")
    return samples

def stop():
    ue.unregister_slate_post_tick_callback(handle)
    (out / f"{mode.lower()}-ue59-trajectory-samples.txt").write_text("\n".join(output))
    (out / f"{mode.lower()}-ue59-trajectory.json").write_text(json.dumps({"launch_frame": launch_frame, "steps": steps, "captures": captures}), encoding="utf-8")
    levels.editor_request_end_play()
    ue.EditorPythonScripting.set_keep_python_script_alive(False)

def tick(_elapsed):
    global frame, launch_frame
    try:
        world = editor.get_game_world()
        if not world:
            return
        actor = ue.GameplayStatics.get_player_pawn(world, 0)
        if not actor:
            return
        frame += 1
        if frame == 110:
            actor.set_actor_location_and_rotation(ue.Vector(-3600, 0, 89), ue.Rotator(yaw=0), False, True)
            actor.get_controller().set_control_rotation(ue.Rotator(yaw=0))
        if frame == 135:
            ue.SystemLibrary.execute_console_command(world, "Input.+key W")
        if frame == 195:
            ue.SystemLibrary.execute_console_command(world, "Input.+key SpaceBar")
        if frame == 199:
            ue.SystemLibrary.execute_console_command(world, "Input.-key SpaceBar")
        position = actor.get_actor_location()
        velocity = actor.get_velocity()
        if frame > 195 and launch_frame is None and velocity.z > 0:
            launch_frame = frame
        age = None if launch_frame is None else frame - launch_frame
        clock = ue.GameplayStatics.get_time_seconds(world)
        if frame >= 192:
            steps.append({
                "frame": frame, "seconds": clock, "age": age, "jump_held": 195 <= frame < 199,
                "velocity_cm_s": [velocity.x, velocity.y, velocity.z], "height_cm": position.z,
            })
        if frame == 192 or age in (5, 13):
            mesh = actor.get_editor_property("SkeletalMesh") if mode == "Mover" else actor.mesh
            anim = mesh.get_anim_instance()
            output.append(f"{frame} age {age} actor {actor.get_actor_rotation()} mesh {mesh.get_world_rotation()} vel {velocity}")
            text = anim.get_editor_property("Trajectory").export_text()
            output.append(text)
            captures.append({"frame": frame, "age": age, "seconds": clock, "samples": parse_sample_text(text)})
        if age == 13 or frame == 230:
            stop()
    except Exception:
        output.append(traceback.format_exc())
        stop()

handle = ue.register_slate_post_tick_callback(tick)
ue.EditorPythonScripting.set_keep_python_script_alive(True)
levels.editor_request_begin_play()
