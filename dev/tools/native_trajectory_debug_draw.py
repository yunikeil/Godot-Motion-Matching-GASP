"""Generate the private UE 5.9 trajectory debug draw translation unit."""
from pathlib import Path


def generate(ue: Path, cache: Path) -> None:
    engine = ue / "Engine/Source/Runtime"
    trajectory = (engine / "Engine/Private/Animation/TrajectoryTypes.cpp").read_text(
        encoding="utf-8-sig"
    )
    declaration = "void UTransformTrajectoryBlueprintLibrary::DebugDrawTrajectory("
    start = trajectory.index(
        declaration + "const FTransformTrajectory& Trajectory, FAnimInstanceProxy&"
    )
    end = trajectory.index(declaration, start + len(declaration))
    colors = (engine / "Core/Private/Math/Color.cpp").read_text(encoding="utf-8-sig")
    values = []
    for color in ("Red", "Orange", "Blue", "Turquoise", "Black"):
        start_color = colors.index(f"const FColor FColor::{color}(")
        end_color = colors.index(";", start_color)
        values.append(colors[start_color : end_color + 1])
    (cache / "trajectory_debug_draw_source.h").write_text(
        "#pragma once\n" + "\n".join(values) + "\n" + trajectory[start:end],
        encoding="utf-8",
    )
