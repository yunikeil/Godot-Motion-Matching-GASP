"""Export original UEFN skin and Pose Search database membership via UE 5.9."""
from pathlib import Path
import json
import os
import unreal as ue

dest = Path(os.environ["NATIVE_MOTION"])
dest.mkdir(parents=True,exist_ok=True)
base = "/Game/Characters/UEFN_Mannequin"
skin = ue.load_asset(base + "/Meshes/SKM_UEFN_Mannequin")
options = ue.FbxExportOption()
options.set_editor_property("level_of_detail",False)
options.set_editor_property("export_morph_targets",False)
options.set_editor_property("collision",False)
task = ue.AssetExportTask()
task.object = skin
task.filename = str(dest / "skin.fbx")
task.automated = True
task.prompt = False
task.replace_identical = True
task.options = options
assert ue.Exporter.run_asset_export_task(task),task.errors

reg = ue.AssetRegistryHelpers.get_asset_registry()
reg.scan_paths_synchronous([base],True)
data = {}
for item in reg.get_assets_by_path(base+"/Animations",recursive=True):
    name = str(item.asset_name)
    if "Extreme_Sparse" in str(item.package_name):
        continue
    if name.startswith(("PSD_Dense_","PSD_Sparse_","PSN_Dense_","PSN_Sparse_")):
        task = ue.AssetExportTask()
        task.object = item.get_asset()
        task.filename = str(dest/(name+".t3d"))
        task.automated = True
        task.prompt = False
        task.replace_identical = True
        task.exporter = ue.ObjectExporterT3D()
        assert ue.Exporter.run_asset_export_task(task),task.errors
    if not name.startswith("PSD_Dense_"):
        continue
    database = item.get_asset()
    data[name]=[]
    for i in range(database.get_num_animation_assets()):
        seq = database.get_animation_asset(i)
        if seq:
            data[name].append(seq.get_name())
(dest/"dense.json").write_text(json.dumps(data,indent=2),encoding="utf-8")
ue.log("Database count "+str(len(data)))

for channel in ("D","N"):
    task = ue.AssetExportTask()
    task.object = ue.load_asset(base + "/Textures/T_UEFN_Mannequin_" + channel)
    task.filename = str(dest / (channel+".png"))
    task.automated = True
    task.prompt = False
    task.replace_identical = True
    assert ue.Exporter.run_asset_export_task(task),task.errors

# Preserve per-pose exclusions, looping flags and cost overrides from the
# animation sequences themselves. The FBX animation stream loses notifies.
metadata = {}
for item in reg.get_assets_by_path(base+"/Animations", recursive=True):
    name = str(item.asset_name)
    if not name.startswith(("M_Neutral_", "M_Relaxed_")) or str(item.asset_class_path.asset_name) != "AnimSequence":
        continue
    seq = item.get_asset()
    states = []
    for event in ue.AnimationLibrary.get_animation_notify_events(seq):
        state = event.get_editor_property("notify_state_class")
        if not state:
            continue
        kind = state.get_class().get_name().removeprefix("AnimNotifyState_")
        if "PoseSearch" not in kind:
            continue
        start = ue.AnimationLibrary.get_anim_notify_event_trigger_time(event)
        duration = ue.AnimationLibrary.get_anim_notify_event_duration(event)
        bias = state.get_editor_property("cost_addend") if kind in ("PoseSearchModifyCost", "PoseSearchOverrideContinuingPoseCostBias") else 0.
        states.append([kind, start, start + duration, bias])
    row = dict(loop=seq.get_editor_property("loop"), states=states)
    if name.startswith("M_Relaxed_"):
        times, values = ue.AnimationLibrary.get_float_keys(seq, "Phase")
        row["phase"] = [list(times), list(values)]
    metadata[name.removeprefix("M_Neutral_")] = row
(dest/"pose_metadata.json").write_text(json.dumps(metadata), encoding="utf-8")
ue.log(f"Metadata {len(metadata)}")
