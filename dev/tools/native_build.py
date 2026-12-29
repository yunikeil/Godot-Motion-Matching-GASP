"""Build the optional Windows x64 search kernel with a local Zig C++ compiler."""
from pathlib import Path
import argparse
import json
import os
import shutil
import subprocess

from native_trajectory_cmc import generate as generate_cmc
from native_trajectory_montage import generate as generate_montage
from native_trajectory_history import generate as generate_history
from native_trajectory_debug_draw import generate as generate_debug_draw

root = Path(__file__).resolve().parents[2]
src = root / "native/pose_search"
out = src / "bin"
cache = root / ".godot/pose_build"
steam = Path(os.environ.get("ProgramFiles(x86)", "")) / "Steam/steamapps/common/Godot Engine"
ue_default = Path(os.environ.get("ProgramFiles", "")) / "Epic Games/UE_5.9"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--godot", default=os.environ.get("GODOT", steam / "godot.windows.opt.tools.64.exe"))
parser.add_argument("--zig", default=shutil.which("zig") or cache / "toolchain/ziglang/zig.exe")
parser.add_argument("--unreal", type=Path, default=ue_default, help="Local UE 5.9 installation root")
parser.add_argument("--search-only", action="store_true", help="Build search without any Unreal trajectory kernels")
parser.add_argument("--stage", action="store_true", help="Compile without replacing the live extension")
args = parser.parse_args()
out.mkdir(parents=True, exist_ok=True)
cache.mkdir(parents=True, exist_ok=True)
subprocess.run([args.godot, "--headless", "--dump-gdextension-interface", "--", "--no-mouse-capture"],
               cwd=cache, check=True, creationflags=subprocess.CREATE_NO_WINDOW)

includes = ["-I", cache]
if not args.search_only:
    version_file = args.unreal / "Engine/Build/Build.version"
    if not version_file.is_file():
        parser.error(f"Cannot find Unreal 5.9 at {args.unreal}. Use --unreal or --search-only.")
    version = json.loads(version_file.read_text(encoding="utf-8-sig"))
    if (version["MajorVersion"], version["MinorVersion"]) != (5, 9):
        parser.error("The trajectory kernels require Unreal 5.9 source. Use --unreal or --search-only.")
    generated = cache / "ue59_trajectory"
    generated.mkdir(exist_ok=True)
    generate_cmc(args.unreal, generated)
    generate_montage(args.unreal, generated)
    generate_history(args.unreal, generated)
    generate_debug_draw(args.unreal, generated)
    includes = ["-DGASP_UE_TRAJECTORY=1", "-I", generated, *includes]

built = cache / "pose_search.dll"
subprocess.run([args.zig, "c++", "-shared", "-std=c++17", "-O3", "-s", "-ffp-contract=off",
                "-fno-exceptions", "-fno-rtti", *includes,
                src / "search.cpp", "-o", built], cwd=cache, check=True)
if args.stage:
    print("Staged", built)
else:
    target = out / "pose_search_trajectory.dll"
    if not target.is_file() or target.read_bytes() != built.read_bytes():
        pending = target.with_suffix(".pending")
        shutil.copyfile(built, pending)
        try:
            pending.replace(target)
        except PermissionError:
            pending.unlink(missing_ok=True)
            parser.exit(1, "Close GASP-Godot in Godot and in the editor, then rerun the build.\n")
    shutil.copyfile(src / "pose_search.gdextension.in", out / "pose_search.gdextension")
    print("Built", target, "Run Godot --headless --import to register it.")
