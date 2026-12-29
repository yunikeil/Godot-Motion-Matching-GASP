"""Capture the Mover pawn for run, walk and sprint in a disposable UE 5.9 project at 60 Hz."""
import unreal as ue
import os
import re
import csv
from pathlib import Path
import traceback

out = Path(__file__).resolve().parents[2] / ".godot/gasp_audit"
out.mkdir(parents=True, exist_ok=True)
levels = ue.get_editor_subsystem(ue.LevelEditorSubsystem)
editor = ue.get_editor_subsystem(ue.UnrealEditorSubsystem)
levels.load_level("/Game/Levels/DefaultLevel")
stream = (out / "mover.csv").open("w", newline="")
writer = csv.writer(stream)
telemetry = None
if os.environ.get("GASP_RECORD_CLOCK") == "1":
    import ctypes
    qpc = ctypes.windll.kernel32.QueryPerformanceCounter
    count = ctypes.c_int64()
    telemetry = (out / "mover_pose.csv").open("w", newline="")
    trace = csv.writer(telemetry)
    cadence = (out / "mover_pose.clock").open("w", encoding="ascii")
    joints = ("ball_l", "ball_r", "pelvis", "head", "thigh_l", "thigh_r", "calf_l", "calf_r",
              "foot_l", "foot_r", "ik_foot_l", "ik_foot_r", "clavicle_l", "clavicle_r", "root")

frame = 0
ticks = 0


def stop():
    ue.unregister_slate_post_tick_callback(handle)
    stream.close()
    if telemetry:
        telemetry.close()
        cadence.close()
    levels.editor_request_end_play()
    ue.EditorPythonScripting.set_keep_python_script_alive(False)


def tick(dt):
    global frame, ticks
    try:
        world = editor.get_game_world()
        if not world:
            return
        ticks += 1
        if ticks > 5000:
            raise TimeoutError("PIE could not collect the complete route")
        actor = ue.GameplayStatics.get_player_pawn(world, 0)
        if not actor:
            return
        mesh = actor.get_editor_property("SkeletalMesh")
        anim = mesh.get_anim_instance()
        seq = anim.get_editor_property("CurrentSelectedAnim")
        frame += 1
        if frame < 130:
            return
        n = frame - 130
        if n>610:
            stop()
            return
        if n==0:
            actor.set_actor_location_and_rotation(ue.Vector(-3600, 0, 89), ue.Rotator(yaw=0), False, True)
            actor.get_controller().set_control_rotation(ue.Rotator(yaw=0))
        if n in [30,200,370]:
            ue.SystemLibrary.execute_console_command(world, "Input.+key W")
        if n in [140,310,540]:
            ue.SystemLibrary.execute_console_command(world, "Input.-key W")
        if n in [170,178,340,348]:
            ue.SystemLibrary.execute_console_command(world, "Input."+("+" if n%170==0 else "-")+"key LeftControl")
        if n==350:
            ue.SystemLibrary.execute_console_command(world,"Input.+key LeftShift")
        if n==550:
            ue.SystemLibrary.execute_console_command(world,"Input.-key LeftShift")
        if telemetry:
            inputs = anim.get_editor_property("BlendStackInputs").export_text()
            setup = anim.get_editor_property("LocomotionSetup")
            selected = re.search(r"Anim_\d+_[A-F0-9]+=([^,]*)", inputs)
            name = selected[1].split(".")[-1].strip("'\"") if selected else ""
            if not qpc(ctypes.byref(count)):
                raise RuntimeError("Cannot read QPC")
            cadence.write(f"{n+1},{count.value}\n")
            db = anim.get_editor_property("CurrentSelectedDatabase")
            loc = actor.get_actor_location()
            values = [n+1, ue.GameplayStatics.get_time_seconds(world), loc.x, loc.y, loc.z,
                      *([0]*10), seq.get_name() if seq else name, db.get_name() if db else "",
                      setup, inputs, anim.get_editor_property("Search Cost"), str(anim.get_class().get_name())]
            for joint in joints:
                v = mesh.get_socket_location(joint)
                values.extend([v.x, v.y, v.z])
            trace.writerow(values)
        vel = actor.get_velocity()
        i = actor.get_class().get_name()
        writer.writerow([i,n,round(vel.x,3),round(vel.y,3),round(actor.get_actor_rotation().yaw,2),
                         actor.get_actor_location().x, seq.get_name() if seq else "", actor.get_actor_location().z])
    except Exception:
        (out / "mover-error.txt").write_text(traceback.format_exc())
        stop()


handle = ue.register_slate_post_tick_callback(tick)
ue.EditorPythonScripting.set_keep_python_script_alive(True)
levels.editor_request_begin_play()
