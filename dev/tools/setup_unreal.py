"""Unreal 5.9 editor entry point for the local installer."""
from pathlib import Path
import runpy
import traceback

import unreal


def export():
    tools = Path(__file__).resolve().parent
    work = tools.parents[1] / ".godot"
    version = unreal.SystemLibrary.get_engine_version()
    if not version.startswith("5.9."):
        raise ValueError(f"Expected Unreal Editor 5.9, found {version}")
    (work / "ue_version.txt").write_text(version)
    for name in ("archive_gasp", "export_pairs", "native_source", "export_gasp_scuffs",
                 "gasp_inventory", "gasp_sources", "gasp_course",
                 "export_traversal", "export_landscape", "export_ragdoll"):
        unreal.log(f"GASP setup: {name}")
        (work / "step.txt").write_text(name, encoding="utf-8")
        runpy.run_path(str(tools / (name + ".py")), run_name="__main__")
        unreal.SystemLibrary.collect_garbage()
    (work / "export.ok").touch()


try:
    export()
except Exception:
    unreal.log_error(traceback.format_exc())
    raise
