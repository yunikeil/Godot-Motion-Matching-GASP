"""Bake UE skeleton and animation graph settings from local editor exports."""
from pathlib import Path
import argparse
import json
import os
import re

ROOT = Path(__file__).resolve().parents[2]
AUDIT = ROOT / ".godot/gasp_audit"


def profiles(path):
    body = path.read_text(encoding="utf-8-sig")
    out = {}
    for name, block in re.findall(r'Begin Object Name="([^"]+)"[^\n]*\n(.*?)\n\s*End Object', body, re.S):
        if "ProfileEntries(" not in block:
            continue
        mode = re.search(r"\bMode=(\w+)", block)
        scales = {}
        for line in block.splitlines():
            if "ProfileEntries(" not in line:
                continue
            bone = re.search(r'BoneName="([^"]+)"', line)
            factor = re.search(r"BlendScale=([-\d.]+)", line)
            if bone:
                scales[bone[1]] = float(factor[1]) if factor else 0.
        out[name] = dict(mode=mode[1] if mode else "WeightFactor", scales=scales)
    return out


def number(node, key, fallback=None):
    value = re.search(rf"\b{key}=([-+\d.eE]+)", node)
    if value:
        return float(value[1])
    if fallback is not None:
        return fallback
    raise ValueError(f"No {key} in {node[:60]}")


def steering_curves(archive):
    # The Mover graph samples the current asset, before the stack blend.
    curves = {}
    if not archive.is_dir():
        raise ValueError("Set GASP_ARCHIVE to the exported 5.9 animation archive.")
    for path in archive.rglob("M_*.json"):
        if not path.stem.startswith(("M_Neutral_", "M_Relaxed_")):
            continue
        raw = json.loads(path.read_text(encoding="utf-8-sig"))["curves"]
        selected = {k.lower(): values for k, values in raw.items()
                    if k.lower() in ("steeringtargettime", "enable_turninplacesteering")}
        if selected:
            curves[path.stem.removeprefix("M_Neutral_")] = selected
    if not curves:
        raise ValueError("No steering curves in the supplied archive")
    return curves


def read_graph(mode, table):
    text = (AUDIT / f"default_SandboxCharacter_{mode}_ABP.t3d").read_text(encoding="utf-8-sig")
    def nodes(name):
        return re.findall(rf"^\s*AnimGraphNode_{name}(?:_\d+)?=(.*)$", text, re.M)

    mm = nodes("MotionMatching")[0]
    profile = re.search(r"BlendProfile=[^,]*:([^'\"]+)", mm)[1]
    if profile not in table:
        raise ValueError(f"Unknown blend profile {profile}")
    # The stock 5.9 blueprints ship both paths. Follow the selected player
    # rather than relying on node ordinals or their serialization order.
    setup = int(number(text, "LocomotionSetup"))
    if setup not in (0, 1):
        raise ValueError(f"Unknown locomotion setup {setup}")
    stack = nodes("BlendStack")[0] if setup else mm
    if setup:
        # Set via the chooser's BlendStackInputs, not the unbound CDO pin.
        profile = "FastFeet_FastRoot"
        if profile not in table:
            raise ValueError(f"Unknown BlendStack profile {profile}")
    links = {}
    for link in re.findall(r"^\s*AnimGraphNode_.*?=(.*)$", text, re.M):
        for src, dst in re.findall(r"\bLinkID=(\d+),SourceLinkID=(\d+)", link):
            links.setdefault(int(dst), set()).add(int(src))
    chain = set()
    todo = [int(i) for i in re.findall(r"\bLinkID=(\d+)", stack)]
    while todo:
        node = todo.pop()
        if node not in chain:
            chain.add(node)
            todo.extend(links.get(node, ()))
    steer = [node for node in nodes("Steering") if number(node, "SourceLinkID") in chain]
    if not steer:
        raise ValueError("Missing Steering path for " + mode)
    moving = next(s for s in steer if number(s, "DisableSteeringBelowSpeed") > 0)
    turn = next(s for s in steer if number(s, "DisableSteeringBelowSpeed") < 0)
    orientation = next(node for node in nodes("OrientationWarping")
                       if number(node, "SourceLinkID") in chain)
    root = nodes("OffsetRootBone")[0]
    return dict(profile=profile, setup=setup, blend=number(stack,"BlendTime"),
                depth=number(stack,"PlayerDepthBlendInTimeMultiplier"),
                maximum=int(number(stack,"MaxActiveBlends")),
                override=number(stack,"MaxBlendInTimeToOverrideAnimation"),
                recency=number(stack,"NotifyRecencyTimeOut"),
                filter="bShouldFilterNotifies=True" in stack,
                radius=number(text,"OffsetRootTranslationRadius")*.01,
                rotation_decay=number(root,"RotationHalfLife"),
                translation_decay=number(root,"TranslationHalflife"),
                min_speed=number(orientation,"MinRootMotionSpeedThreshold")*.01,
                reverse=number(orientation,"LocomotionAngleDeltaThreshold"),
                compensation=number(orientation,"CounterCompensateInterpSpeed"),
                compensation_max=number(orientation,"MaxRootMotionDeltaToCompensateDegrees"),
                max_warp=number(orientation,"MaxCorrectionDegrees"),
                spine=number(orientation,"DistributedBoneOrientationAlpha"),
                interp=number(orientation,"RotationInterpSpeed"),
                min_scale=number(moving,"MinScaleRatio"), max_scale=number(moving,"MaxScaleRatio"),
                speed_threshold=number(moving,"DisableSteeringBelowSpeed")*.01,
                angle_threshold=number(moving,"RootMotionThreshold"),
                turn_min_scale=number(turn,"MinScaleRatio"), turn_max_scale=number(turn,"MaxScaleRatio"),
                turn_speed_threshold=number(turn,"DisableSteeringBelowSpeed")*.01,
                additive_speed=number(moving,"DisableAdditiveBelowSpeed")*.01,
                turn_additive_speed=number(turn,"DisableAdditiveBelowSpeed")*.01,
                turn_angle_threshold=number(turn,"RootMotionThreshold"),
                steering_time=number(moving,"AnimatedTargetTime"),
                steering_half=number(moving,"ProceduralTargetTime"),
                turn_curve="AlphaInputType=Float" in turn,
                turn_half=number(turn,"ProceduralTargetTime"),
                turn_time=number(turn,"AnimatedTargetTime"),
                steering_blend=number(moving,"BlendInTime",.1),
                turn_blend=number(turn,"BlendInTime",.1),
                steering_release=number(moving,"BlendOutTime",.1),
                turn_release=number(turn,"BlendOutTime",.1))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--skeleton", type=Path, default=AUDIT / "SK_UEFN_Mannequin.t3d")
    parser.add_argument("--archive", type=Path, default=Path(os.environ.get("GASP_ARCHIVE", ROOT / "archive")))
    args = parser.parse_args()
    AUDIT = args.skeleton.parent
    table = profiles(args.skeleton)
    graphs = {name:read_graph(name,table) for name in ("CMC","Mover")}
    import bake_mover_chooser
    graphs["Mover"]["chooser"] = bake_mover_chooser.bake(AUDIT)
    graphs["Mover"]["steering_curves"] = steering_curves(args.archive)
    destination = ROOT / "mechanics/character/full_body/graph.json"
    destination.write_text(json.dumps(dict(profiles=table, graphs=graphs), indent=2),encoding="utf-8")
    print("Baked",len(table),"profiles and",list(graphs))
