# Changelog

## v0.2.0

- Moved to Unreal Engine 5.9's Game Animation Sample. The animation library now includes 1,879 clips.
- DefaultLevel starts with Character Movement Component (CMC). Press **N** on the ground to switch to Mover. Each controller uses its own trajectory prediction and pose search.
- The native extension runs pose search and trajectory prediction, including floor collisions for CMC and predicted root motion during vaults, climbs, and ledge catches. Press **P** to see trajectory history and prediction in 3D.
- The NPC level includes paired shoves, tackles, and takedowns. The physics course adds active ragdoll and recovery, pendulums, moving platforms, and zero gravity. Snow and mud show contact marks.
- The installer generates the sample data locally and compiles the extension from your installed Unreal Engine 5.9 source. See [Windows x64 setup](docs/setup.md) and the [UE 5.9 measurements and limitations](docs/ue59-audit.md).

For the earlier Windows and Linux executables built with the UE 5.7 sample, see [v0.1.0](https://github.com/yunikeil/Godot-Motion-Matching-GASP/releases/tag/v0.1.0).
