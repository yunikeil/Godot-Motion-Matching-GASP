"""Repair the paired-action bank of an existing UE 5.9 installation."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

import bake_pairs
from setup_gasp import ROOT, HIDDEN, executable, prepare_sample, matches_sample

TARGET = ROOT / "mechanics/character/full_body/pairs.res"
SAMPLE = (Path(os.environ.get("ProgramData", "C:/ProgramData")) /
          "Epic/EpicGamesLauncher/VaultCache/GameAnimationSample_5.9/data/GameAnimationSample.uproject")
EDITOR = (Path(os.environ.get("ProgramFiles", "C:/Program Files")) /
          "Epic Games/UE_5.9/Engine/Binaries/Win64/UnrealEditor-Cmd.exe")


def run_logged(args, work, name, **env):
    log = ROOT / ".godot/setup" / name
    log.parent.mkdir(parents=True, exist_ok=True)
    with log.open("wb") as stream:
        result = subprocess.run(args, cwd=work, env=dict(os.environ, **env),
                                creationflags=HIDDEN, stdout=stream, stderr=subprocess.STDOUT,
                                timeout=1200)
    lines = log.read_text(encoding="utf-8", errors="replace").splitlines()
    if result.returncode or any(line.startswith(("SCRIPT ERROR:", "ERROR:")) for line in lines):
        raise RuntimeError(f"Interaction export failed. See {log}")


def install_pairs(sample=None, editor=None, godot=None, extracted=None, force=False):
    if not matches_sample(ROOT):
        raise ValueError("Install the 5.9 sample with Install.cmd before repairing interactions.")
    if TARGET.is_file() and TARGET.stat().st_size and not force:
        print("Local 5.9 interaction bank already installed.")
        return
    for name in ("neutral.res", "performer.scn"):
        if not TARGET.with_name(name).is_file():
            raise ValueError("Install the base project with Install.cmd first.")
    steam = Path(os.environ.get("ProgramFiles(x86)", "C:/Program Files (x86)")) / "Steam"
    engine = executable(godot, [steam / "steamapps/common/Godot Engine/godot.windows.opt.tools.64.exe",
                                shutil.which("godot")], "Godot 4.8")
    (ROOT / ".godot").mkdir(exist_ok=True)
    # Keep the finished bank on the same filesystem for atomic replacement.
    with tempfile.TemporaryDirectory(dir=ROOT / ".godot", prefix="pair-bank-") as directory:
        work = Path(directory).resolve()
        if extracted:
            data = Path(extracted).resolve()
        else:
            source = Path(sample or SAMPLE).resolve()
            if source.is_dir():
                source /= "GameAnimationSample.uproject"
            binary = executable(editor, [EDITOR], "Unreal Editor 5.9")
            project = prepare_sample(source, work / "UE", "5.9")
            script = Path(__file__).with_name("export_pairs.py").resolve()
            data = work / "extracted"
            run_logged([binary, project, "-run=pythonscript", f"-script={script}",
                        "-unattended", "-NoSplash", "-NoMouse", "-NoSound", "-NoP4",
                        "-NoLiveCoding", "-nullrhi", "-stdout"], work, "pairs-export.log",
                       PAIR_EXPORT=str(data))
        bake_pairs.bake(data)
        out = work / "pairs.res"
        run_logged([engine, "--headless", "--path", ROOT, "--script", "res://dev/tools/pack_pairs.gd",
                    "--", "--no-mouse-capture", f"--source={data}", f"--output={out}"],
                   ROOT, "pairs-pack.log", APPDATA=str(work / "user"))
        if not out.is_file() or not out.stat().st_size:
            raise RuntimeError("No interaction resource produced.")
        out.replace(TARGET)
    print("Installed local UE 5.9 interactions and recoveries.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sample", default=os.environ.get("GASP_SAMPLE_59"))
    parser.add_argument("--editor", default=os.environ.get("GASP_EDITOR_59"))
    parser.add_argument("--godot", default=os.environ.get("GODOT"))
    parser.add_argument("--extracted", help="reuse an existing export instead of running UE")
    parser.add_argument("--force", action="store_true", help="rebuild and replace an existing bank")
    install_pairs(**vars(parser.parse_args()))
