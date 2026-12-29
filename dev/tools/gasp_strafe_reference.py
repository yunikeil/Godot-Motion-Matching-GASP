"""Capture the eight strafe directions in a disposable UE 5.9 project at 60 Hz."""
import unreal as ue
import math
import csv
from pathlib import Path
import traceback

out = Path(__file__).resolve().parents[2] / ".godot/gasp_audit"
levels = ue.get_editor_subsystem(ue.LevelEditorSubsystem)
editor = ue.get_editor_subsystem(ue.UnrealEditorSubsystem)
levels.load_level("/Game/Levels/DefaultLevel")
stream = (out / "strafe.csv").open("w", newline="")
writer = csv.writer(stream)
frame = 0
ticks = 0


def stop():
    ue.unregister_slate_post_tick_callback(handle)
    stream.close()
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
        if ticks < 55:
            return
        actor = ue.GameplayStatics.get_player_character(world, 0)
        if not actor:
            return
        anim = actor.mesh.get_anim_instance()
        seq = anim.get_editor_property("CurrentSelectedAnim")
        if not seq:
            return
        frame += 1
        if frame < 90:
            return
        i, n = divmod(frame - 90, 158)
        if i >= 24:
            stop()
            return
        if n == 0:
            actor.character_movement.stop_movement_immediately()
            actor.set_actor_location_and_rotation(ue.Vector(-2500, 0, 89), ue.Rotator(yaw=0), False, True)
            actor.get_controller().set_control_rotation(ue.Rotator(yaw=0))
        # UE 5.9 keeps the crouch toggle across teleports. Press once at
        # the start of the crouch group to measure all eight directions.
        if (i, n) in [(8, 3), (16, 3), (16, 9)]:
            key = "LeftControl" if i <= 16 and n == 3 else "C"
            ue.SystemLibrary.execute_console_command(world, "Input.+key " + key)
        if n in [5,11]:
            ue.SystemLibrary.execute_console_command(world, "Input.-key LeftControl")
            ue.SystemLibrary.execute_console_command(world, "Input.-key C")
        angle = math.radians(i%8*45)
        if 28 <= n < 114:
            actor.add_movement_input(ue.Vector(math.cos(angle), math.sin(angle), 0), 1., True)
        vel = actor.get_velocity()
        writer.writerow([i,n,round(vel.x,3),round(vel.y,3),round(actor.get_actor_rotation().yaw,2),
                         actor.character_movement.max_walk_speed, seq.get_name(), actor.get_editor_property("CharacterInputState").export_text()])
    except Exception:
        (out / "strafe-error.txt").write_text(traceback.format_exc())
        stop()


handle = ue.register_slate_post_tick_callback(tick)
ue.EditorPythonScripting.set_keep_python_script_alive(True)
# Change the PIE default pawn on this disposable editor process only.
game_mode = ue.load_class(None, "/Game/Blueprints/GM_Sandbox.GM_Sandbox_C")
character = ue.load_class(None, "/Game/Blueprints/SandboxCharacter_CMC.SandboxCharacter_CMC_C")
ue.get_default_object(game_mode).set_editor_property("DefaultPawnClass",character)
levels.editor_request_begin_play()
