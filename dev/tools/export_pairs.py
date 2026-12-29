"""Run with UnrealEditor-Cmd in an isolated 5.9 sample workspace."""
from pathlib import Path
import os
import json
import unreal as ue

out = Path(os.environ["PAIR_EXPORT"])
for name in ("anims","data","raw"):
    (out / name).mkdir(parents=True,exist_ok=True)
root = "/Game/Characters/UEFN_Mannequin/Animations"
reg = ue.AssetRegistryHelpers.get_asset_registry()
reg.scan_paths_synchronous([root],True)
opts = ue.FbxExportOption()
for prop in ("ascii","export_preview_mesh","map_skeletal_motion_to_root","export_morph_targets","level_of_detail"):
    opts.set_editor_property(prop,False)
inventory = {}
for entry in reg.get_assets_by_path(root,recursive=True):
    path = str(entry.package_name)
    key = str(entry.asset_name)
    kind = str(entry.asset_class_path.asset_name)
    if not any(sub in path for sub in ("/Interactions/Shoves/","/Interactions/Tackle/","/Interactions/Takedowns/","/Ragdoll/")):
        continue
    sequence = kind == "AnimSequence"
    dest = out / (("anims/"+key+".fbx") if sequence else ("raw/"+key+".t3d"))
    task = ue.AssetExportTask()
    obj = entry.get_asset()
    task.object = obj
    task.filename = str(dest)
    task.automated = True
    task.prompt = False
    task.replace_identical = True
    if sequence:
        task.options = opts
        task.exporter = ue.AnimSequenceExporterFBX()
    else:
        task.exporter = ue.ObjectExporterT3D()
    if not ue.Exporter.run_asset_export_task(task):
        raise RuntimeError((path,task.errors))
    meta = {"path":path,"type":kind}
    if kind in ("AnimMontage","AnimSequence"):
        meta["length"] = obj.get_play_length()
        meta["rate"] = obj.get_editor_property("rate_scale")
    inventory[key]=meta
(out/"data/inventory.json").write_text(json.dumps(inventory,indent=2),encoding="utf-8")
ue.log("Completed paired asset export "+str(len(inventory)))
