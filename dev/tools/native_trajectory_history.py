"""Extract the installed UE 5.9 transform-trajectory kernels into the build cache."""
from pathlib import Path


def _definition(source: str, signature: str) -> str:
    start = source.index(signature)
    body = source.index("{", start)
    depth = 1
    end = body + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


def generate(ue: Path, cache: Path) -> None:
    plugins = ue / "Engine/Plugins"
    history = (plugins / "Animation/PoseSearch/Source/Runtime/Private/PoseSearchTrajectoryLibrary.cpp").read_text(
        encoding="utf-8-sig"
    )
    predictor = (plugins / "Experimental/Mover/Source/Mover/Private/MoverPoseSearchTrajectoryPredictor.cpp").read_text(
        encoding="utf-8-sig"
    )
    kernels = (
        _definition(history, "void UPoseSearchTrajectoryLibrary::InitTrajectorySamples("),
        _definition(history, "void UPoseSearchTrajectoryLibrary::UpdateHistory_TransformHistoryInternal("),
        _definition(predictor, "void UMoverTrajectoryPredictor::Predict(UMoverComponent&"),
    )
    (cache / "trajectory_history_source.h").write_text("\n\n".join(kernels) + "\n", encoding="utf-8")
