"""Export bench, skins, and foley sources from the local UE 5.9 sample."""
from pathlib import Path
import json
import unreal as ue

out = Path(__file__).resolve().parents[2] / ".godot/gasp_audit"
inventory = json.loads((out / "inventory.json").read_text())
if not ue.get_editor_subsystem(ue.LevelEditorSubsystem).load_level("/Game/Levels/NPCLevel"):
    raise RuntimeError("Unable to load GASP NPCLevel")
with (out / "components.txt").open("w") as log:
    for actor in ue.get_editor_subsystem(ue.EditorActorSubsystem).get_all_level_actors():
        if "SandboxCharacter_CMC" in actor.get_class().get_name():
            for component in actor.get_components_by_class(ue.SceneComponent):
                print(component.get_name(), component.get_editor_property("relative_location"),
                      component.get_world_location(), component.get_attach_parent(), file=log)
            break
options = ue.FbxExportOption()
for prop in ("level_of_detail","export_morph_targets","collision"):
    options.set_editor_property(prop,False)
meshes = {"bench": "StaticMesh", "SKM_Manny_Simple": "SkeletalMesh", "SKM_Quinn_Simple": "SkeletalMesh"}
exported = set()
for path, kind in inventory:
    name = path.split("/")[-1]
    if meshes.get(name) == kind:
        ext = ".fbx"
    elif kind == "SoundWave" and name.startswith("Foley_fs_1p_sneaker_concrete_"):
        ext = ".wav"
    elif name == "CR_Biped_FootPlacement" and kind=="ControlRigBlueprint":
        ext = ".t3d"
    else:
        continue
    if name in exported:
        raise RuntimeError("Duplicate GASP export name: " + name)
    task = ue.AssetExportTask()
    task.object = ue.load_asset(path)
    task.filename = str(out / (name+ext))
    task.automated = True
    task.prompt = False
    task.replace_identical = True
    if ext == ".fbx":
        task.options = options
    if ext == ".t3d":
        task.exporter = ue.ObjectExporterT3D()
    if not task.object or not ue.Exporter.run_asset_export_task(task):
        if ext == ".t3d":
            ue.log_warning("Failed to export optional reference " + path)
            continue
        raise RuntimeError(f"Failed to export {path}: {task.errors}")
    exported.add(name)
missing = meshes.keys() - exported
if missing:
    raise RuntimeError(f"Missing GASP meshes: {sorted(missing)}")
