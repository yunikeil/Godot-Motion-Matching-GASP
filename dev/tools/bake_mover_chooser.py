"""Read the Mover PoseMatch chooser rows and their authored BlendStack inputs."""
import re

OUTPUT = re.compile(r'StartTime_\d+_\w+=([0-9.]+),BlendTime_\d+_\w+=([0-9.]+),'
                    r'BlendCurve_\d+_\w+=(\w+),BlendProfile_\d+_\w+="([^"]*)"')


def family(asset):
    key = re.sub("^M_(Relaxed|Neutral)_", "", asset)
    key = re.sub(r"_Turn_(\d{3})_([LR])_", r"_Turn_\2_\1_", key)
    key = re.sub(r"_Reface_Start_(\d{3})_([LR])", r"_Reface_Start_F_\2_\1", key)
    return re.sub(r"_[LR]foot$", "", key)


def bake(audit):
    path = audit / "CHT_MoverCharacterAnimations_PoseMatch.t3d"
    data = path.read_text(encoding="utf-8-sig")
    out = {}
    for part in data.split('Begin Object Name="')[1:]:
        table, section = part.split('"', 1)
        lines = section.partition('End Object')[0].splitlines()
        results = re.findall(r"ResultsStructs\((\d+)\)=.*\.(\w+)'", "\n".join(lines))
        if not results:
            continue
        profiles = next((OUTPUT.findall(line.split("RowValues=")[-1]) for line in lines
                         if "OutputStructColumn" in line), [])
        dbs = {}
        for line in lines:
            if "PoseSearchColumn" in line:
                dbs.update(re.findall(r"AnimAsset=.*?\.(\w+)'[^']*'CHT_[^:]+:(PSD [^']+)'", line))
        for index, asset in results:
            # Slide Loops only supplies the sequence, no output struct.
            if not profiles and table == "Slide Loops":
                continue
            start, fade, curve, profile = profiles[int(index)]
            # The level sample of the two 1D forward slope blend spaces.
            name = asset.replace("BS_Relaxed_", "M_Relaxed_").removesuffix("_Slopes")
            entry = dict(source=name, frame=float(start)*30, fade=float(fade),
                         curve=curve, profile=profile, database=dbs.get(asset, ""), table=table)
            out.setdefault(family(name), {}).setdefault(name, entry)
    if not out["Run_Start_F"]["M_Relaxed_Run_Start_F_Rfoot"]["database"]:
        raise ValueError("Missing Mover transition database")
    return out
