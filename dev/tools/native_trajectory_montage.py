"""Extract the installed UE 5.9 montage trajectory loop for a local build."""
from pathlib import Path

from native_trajectory_cmc import function


def generate(ue: Path, cache: Path) -> None:
    library = (ue / "Engine/Plugins/Animation/PoseSearch/Source/Runtime/Private"
               / "PoseSearchTrajectoryLibrary.cpp").read_text(encoding="utf-8-sig")
    content = function(library, "void UPoseSearchTrajectoryLibrary::UpdatePrediction_SimulateMontage(")
    (cache / "trajectory_montage_source.h").write_text(content + "\n", encoding="utf-8")

    skew_warp = (ue / "Engine/Plugins/Animation/MotionWarping/Source/MotionWarping/Private"
                 / "RootMotionModifier_SkewWarp.cpp").read_text(encoding="utf-8-sig")
    content = function(skew_warp, "FVector URootMotionModifier_SkewWarp::WarpTranslation(")
    (cache / "trajectory_skew_warp_source.h").write_text(content + "\n", encoding="utf-8")

    rotation = (ue / "Engine/Plugins/Animation/MotionWarping/Source/MotionWarping/Private"
                / "RootMotionModifier.cpp").read_text(encoding="utf-8-sig")
    warp_rotation = function(rotation, "FQuat URootMotionModifier_Warp::WarpRotation(")
    alpha = function(rotation, "float URootMotionModifier_Warp::ComputeRotationWarpAlpha(")
    # This sample uses Slerp with Linear easing and per-notify time multipliers.
    compose_at = warp_rotation.index("auto ComposeWarpedRotation")
    compose_end = warp_rotation.index("switch (RotationMethod)", compose_at)
    slerp_at = warp_rotation.index("return ComposeWarpedRotation(", compose_end)
    slerp_end = warp_rotation.index(";", slerp_at) + 1
    alpha_at = alpha.index("const float TimeRemaining =")
    alpha_end = alpha.index("\n\t}", alpha_at)
    (cache / "trajectory_skew_rotation_source.h").write_text(
        "float ComputeRotationWarpAlpha(float DeltaSeconds, float EndTime, float PreviousPosition, "
        "float PlayRate, float WarpRotationTimeMultiplier) {\n"
        + alpha[alpha_at:alpha_end] + "\n}\n"
        "FQuat WarpRotationSlerp(const FTransform &RootMotionDelta, const FQuat &TotalRootMotionRotation, "
        "const FQuat &TargetRotation, float DeltaSeconds, float EndTime, float PreviousPosition, float PlayRate, float WarpRotationTimeMultiplier) {\n"
        + warp_rotation[compose_at:compose_end]
        + warp_rotation[slerp_at:slerp_end].replace("ComputeRotationWarpAlpha(DeltaSeconds)",
            "ComputeRotationWarpAlpha(DeltaSeconds, EndTime, PreviousPosition, PlayRate, WarpRotationTimeMultiplier)") + "\n}\n",
        encoding="utf-8")
