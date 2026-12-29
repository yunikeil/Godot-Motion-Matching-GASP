# Unreal 5.9 trajectory and CMC pose search

The extension runs the per-clip nearest-pose scan and the locally compiled
Unreal trajectory kernels in a Windows x64 Godot 4.8 build. The controller builds queries
and applies results on the simulation thread. The extension reads packed
arrays and calls the supplied Godot providers during a prediction. It retains
no actor references between calls.

## Build and verify

Run `Install.cmd` from the project root to build the extension from your local
Unreal Engine 5.9 install. Close the game and editor for this project before
rebuilding an updated DLL. Reopen Godot after the build completes.

For a manual build, run these commands from the project root. Set `GODOT` to
your editor executable if it is outside the Steam folder. Use `--unreal` to
point to a different Unreal 5.9 installation directory and `--zig` to choose
an existing Zig executable.

```powershell
py -3 -m pip install --target .godot/pose_build/toolchain ziglang==0.14.1
py -3 dev/tools/native_build.py
$editor = "${env:ProgramFiles(x86)}\Steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe"
if ($env:GODOT) { $editor = $env:GODOT }
& $editor --headless --path . --import -- --no-mouse-capture
& $editor --headless --path . --script res://dev/tests/gasp_cmc_trajectory_check.gd -- --no-mouse-capture
& $editor --headless --path . --script res://dev/tests/gasp_montage_native_check.gd -- --no-mouse-capture
& $editor --headless --path . --script res://dev/tests/gasp_pose_schema_check.gd -- --no-mouse-capture --require-native
```

The build requests the GDExtension interface for your Godot editor and
extracts the selected functions from the installed Unreal 5.9 C++ files.
Unreal source, the generated headers and the compiled extension stay in
ignored directories. The CMC adapter supplies the Godot motion state, converts
metres and axes to Unreal's centimetre convention, and executes the ray
queries against the Godot physics world. The compiled trajectory functions
produce the sample transforms, update history, and apply the collision
response and time-to-land calculation.

Traversal uses UE 5.9's montage prediction loop. Godot supplies the sampled
montage root transforms, stage-specific warp targets and visual-root offset.
The extension compiles UE Skew Warp translation and its Slerp rotation path
with the sample's linear easing. The montage loop uses the CMC simulation step
only when the caller enables it. Mover predicts the montage without that step.

Without Unreal 5.9, `--search-only` builds the optional nearest-pose kernel
for diagnostics. Trajectory samples require the full build. The project
reports when trajectory support is unavailable. The search scan itself can
use the GDScript implementation for comparison through `use_native`.

The test exercises 70 chooser rows across
51 databases, then compares the winning clip, frame and score with an
exhaustive GDScript scan for 96 queries on warmed feature arrays.
With `--require-native`, any rejected native query fails the check.
Its timings include query setup and dispatch. They do not measure scene FPS.

## Data flow

* `native_source.py` exports the Dense and Sparse Pose Search databases
  and normalization sets from the local UE 5.9 sample. `gasp_inventory.py`
  supplies its CMC chooser tables, animation graph defaults and schemas.
* `native_schema.py` resolves enabled rows, boolean, range and enum
  conditions, feature metadata, biases, asset exclusions and history.
  It reads the engine association from the sample project in the installer's
  UE workspace. The local `pose_schema.res` stores this version.
* `native_schema_pack.gd` measures mean deviations on the resampled Godot
  tracks, pooling compatible channels in the same normalization group.
  Each database includes itself and the distinct members of its normalization
  set. Ten databases fall outside their own shared sets, yielding 16 profiles
  for the four CMC schemas. Generated sample data, editor headers and binaries
  stay outside version control.
* The controller requests a movement branch. The chooser can admit several
  databases at once. The request disambiguates them. Some sparse rows
  intentionally reference dense databases. The sparse crouch pivot row
  requires `IsPivoting=false`. When the controller needs a crouched pivot
  with `IsPivoting=true`, the dense table supplies a valid row.
  Optional reselection respects
  actor-local history and asset-level locks. The current clip may continue.
* Standard queries score the mapped Default, Stop, Idle or Jump feature
  vectors. Feet use a shared normalization group for ground schemas. Jump
  trajectories compare the last 0.20 seconds with a ballistic forecast at
  0.20 and 0.50 seconds. Event alignment, pivot support, slide transfers,
  contact costs and constrained movement still use local gameplay rules.
  This is a Godot adaptation of the CMC branch. Clip choices can differ
  from Unreal, especially for left and right foot variants.

## Index contract

Each row holds 20 Vector3 slots documented in
[pose_schema.gd](../../mechanics/character/full_body/pose_schema.gd).
The two planar trajectory samples lead each ground row. Their bounding
boxes cover blocks of 12 frames. Squared distance to a box is a conservative
lower bound on that channel. Pruning accounts for the asset bias and waits
for the requested support foot when one is required. Jump samples have
different horizons and bypass these ground boxes. Strict comparisons
preserve input order on ties. The kernel returns the frame, evaluated
count, skipped count and support flag. GDScript reads back the winning
score with the same weights and history before visiting the next clip.
