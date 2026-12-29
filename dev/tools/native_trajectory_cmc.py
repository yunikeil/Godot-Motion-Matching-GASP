"""Generate a local CMC prediction kernel from the installed Unreal 5.9 sources."""
from pathlib import Path
import re


def function(source: str, signature: str) -> str:
    """Find a specific function definition and its balanced body."""
    start = source.index(signature)
    body = source.index("{", start)
    # The selected functions have no braces in string literals or block comments.
    depth = 1
    end = body + 1
    while depth:
        if source.startswith("//", end):
            end = source.index("\n", end)
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


def generate(ue: Path, cache: Path) -> None:
    library = (ue / "Engine/Plugins/Animation/PoseSearch/Source/Runtime/Private"
               / "PoseSearchTrajectoryLibrary.cpp").read_text(encoding="utf-8-sig")
    component = (ue / "Engine/Source/Runtime/Engine/Private/Components"
                 / "CharacterMovementComponent.cpp").read_text(encoding="utf-8-sig")
    constants = []
    for name in ("MIN_TICK_TIME", "BRAKE_TO_STOP_VELOCITY"):
        match = re.search(rf"const float UCharacterMovementComponent::{name}\s*=\s*([^;]+);", component)
        if not match:
            raise ValueError(f"Unreal source has no {name} constant")
        constants.append(f"#define GASP_CMC_{name} {match[1]}")
    functions = [
        "FVector FPoseSearchTrajectoryData::StepCharacterMovementGroundPrediction(",
        "FVector UPoseSearchTrajectoryLibrary::RemapVectorMagnitudeWithCurve(",
        "void UPoseSearchTrajectoryLibrary::UpdatePrediction_SimulateCharacterMovementInit(",
        "void UPoseSearchTrajectoryLibrary::UpdatePrediction_SimulateCharacterMovementStep(",
        "void UPoseSearchTrajectoryLibrary::UpdatePrediction_SimulateCharacterMovement(",
        "void UPoseSearchTrajectoryLibrary::HandleTransformTrajectoryWorldCollisionsWithGravity(",
    ]
    (cache / "trajectory_cmc_constants.h").write_text("\n".join(constants) + "\n", encoding="utf-8")
    content = "\n".join(function(library, signature) for signature in functions)
    (cache / "trajectory_cmc_source.h").write_text(content + "\n", encoding="utf-8")
