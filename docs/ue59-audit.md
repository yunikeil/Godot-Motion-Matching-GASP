# Game Animation Sample 5.9 in Godot 4.8

This revision uses one local 5.9 project for gameplay data, character banks, interaction pairs, sound, terrain and tests. The [historical report](verification.md) covers the original 5.7 measurements. Use the [Windows setup guide](setup.md) to build the 5.9 port from the v0.2.0 source release.

## What to try

- Start in DefaultLevel with **CMC**. Press **N** on the ground to switch to Mover. The comparison routes explicitly select their recorded controller.
- Hold W and Shift, tap C to slide, then tap C again to exit early. Reverse the camera, keep sprint held and jump. The [gameplay test](../dev/tests/gasp_mover_gameplay_check.gd) checks the selected gait and the return to sprint speed separately. Mover preserves running speed with W held through the jump.
- Press **F10** for RagdollLevel. There are eight senders, five destinations, two characters, eighteen obstacles with sampled curves and two path-driven platforms. The narrow bridge runs under four pendulums. Jump in the transparent zone to test zero gravity. **K** triggers a fall. **F1** returns to the course.
- Press **F9** and run at the first NPC with empty hands. **F** selects a tackle while running or a shove at low speed. **G** requests a takedown. **F6** changes the surface.
- Press **P** to see trajectory history and prediction in 3D, including predicted height in the air. **F7** shows the name of the source animation. Mover selects and plays Relaxed locomotion in the live controller.
- Press **F4** to review individual takes. The filters include Tackle, Takedown, Ragdoll, Relaxed and LookAtPOI.

## What changed in the data

[Inventory](inventory.csv) covers 3,802 packages in the selected sample folders and levels. The UEFN catalog grew from 1,374 to 1,879 distinct names, with 507 additions and two removals. Among the additions are 216 Relaxed crouch clips, 98 walks, 97 runs, 48 participant recordings and 11 LookAtPOI clips. The 129 other AnimSequence packages use other rigs or pose resources and are outside the UEFN catalog.

The [decoder test](../dev/tests/gasp_library_check.gd) reads 813 unique neutral entries, 44 traversal, 74 interactions and 948 additional viewer entries. The counts assign each name once. Some clips also feed the separately packed pair and recovery data. [Installation](setup.md) stages 23 local files and retains the previous set before switching.

## Ten implementation checks

| # | System | Evidence and limits |
|---|---|---|
| 1 | Pose Search | [Chooser and score checks](../dev/tests/gasp_pose_schema_check.gd) exercise all 70 Dense and Sparse rule rows, 51 selected databases, four schemas and 16 weight profiles. This covers the main locomotion sets. The 155 database packages also include other styles and special actions. Selection still differs by foot or turn variant. |
| 2 | Orientation warping, steering and root offsets | [Controller](../mechanics/character/full_body/controller.gd) consumes separate graph timings. CMC turn-in-place uses the exported 1,000,000 s target time and regular steering uses 0.4 s. Mover uses 0.2 s for both. The adapter passes the camera yaw rate into sharp turns. The Godot orientation and root correction paths remain adaptations of the animation graph. |
| 3 | Blend stack | [Graph tests](../dev/tests/gasp_graph_check.gd) cover per-bone profiles, interruption, root offsets, notification filters, layer replacement and a stored tail pose. Each playing layer retains its own clock. |
| 4 | Full body IK and retargeting | The [different-proportions test](../dev/tests/gasp_body_ik_check.gd) measured 0.74 mm maximum endpoint error on its test targets. It measures the follower rig. It cannot establish that the source foot follows the same path as Unreal. |
| 5 | Active ragdoll and recovery | [Physical simulation](../mechanics/character/full_body/active_ragdoll.gd) constrains 13 Jolt bodies and uses recorded drive targets and recovery clips. [Course test](../dev/tests/gasp_ragdoll_course_check.gd) covers the eight teleports, bridge support, a pendulum strike, and entering and leaving zero gravity. Shape approximations and contact impulses can differ from Chaos. |
| 6 | Hit response | [Impact tests](../dev/tests/gasp_impact_check.gd) check animated hit regions, transfer to physical bodies, recovery and restoration of collision. Contact and subsequent dynamics run in Godot. |
| 7 | Paired interactions | [All-pairs run](../dev/tests/gasp_pairs_check.gd) exercised 4 shoves, 8 shoulder tackles and 12 takedowns. Both roles use recordings, with physical simulation after the montage handoff. No new procedural character actions were generated. |
| 8 | C++ search | In 96 queries the bounded native path returned the same clip, frame and cost as exhaustive GDScript. The test skipped 50,863 candidates and scored 132,088. These numbers compare two local implementations. The [extension](../native/pose_search/README.md) also supplies the locally compiled trajectory functions. The scoring benchmark compares optional search implementations. |
| 9 | NPC animation LOD | [Distance-band test](../dev/tests/gasp_npc_check.gd) crosses both thresholds, then checks the midpoint in each direction. Distant agents search a sparse roster at longer intervals. Motion, impacts and interaction clocks stay at physics rate. |
| 10 | Snow and mud | [Ground test](../dev/tests/gasp_surface_check.gd) covers boot impressions, swept body contacts, tile persistence and upload limits. The field is a visual effect with fixed ground collision. |

## Movement baselines

The [Mover trace](../dev/tests/fixtures/mover_59.txt) has 611 samples from the 5.9 pawn. Replaying Unreal's recorded step yielded 0.0023 mm peak position error. Using a fixed 60 Hz Godot step yielded 5.45 mm peak and 2.21 mm RMS. These are straight-line capsule measurements. The integration test also exercises a camera reversal, releasing crouch during a slide and keeping sprint across a jump. Mover now retains the stronger post-landing braking window for 0.20 seconds, uses 1.65 m/s in crouch and limits carried angular speed on turns of at least 135 degrees.

The Mover chooser index test covers six databases, 356 clips and 8,494 searchable pose entries. The Godot index is reconstructed from exported animation samples and chooser settings. In the straight-line Mover pose trace, the run start and stop selected different lead feet and the sprint loop began one tick later. At the run start, the predicted distances at 0.25, 0.50 and 1.00 seconds differed by under 1.3 mm. The capsule and trajectory measurements leave pose selection and animation timing open.

The [trajectory test](../dev/tests/gasp_mover_trajectory_check.gd) compares predicted displacement with UE 5.9 PIE samples. The 1.5 s steady-run prediction differed by 0.01741 mm horizontally. With W held, the running-jump prediction differed by 0.00119 mm horizontally at 1.5 s and 0.0000303 mm vertically at 0.1 s. The test also covers visual-root facing, history cadence and resampling with uneven simulation timestamps.

The PIE probe read the active Mover pawn's `CommonLegacyMovementSettings` via `find_shared_settings_bp` and the instantiated Falling mode from its `movement_modes` map. The shared directional speed and acceleration are 3 m/s and 5 m/s². Falling scales input by 50%, with zero ordinary deceleration and lateral friction. Above the 15 m/s horizontal terminal threshold, aligned input enables the 8 m/s² deceleration override. Vertical speed is clamped at 20 m/s. The 5 m/s jump impulse changes to Falling before move generation. The first rising update in the capture used 4.8334 m/s over 17 ms and rose 0.082168 m.

Windows setup compiles `InitTrajectorySamples` and `UpdateHistory_TransformHistoryInternal` from `PoseSearchTrajectoryLibrary.cpp`, the static `UMoverTrajectoryPredictor::Predict` from `MoverPoseSearchTrajectoryPredictor.cpp`, and the anim-proxy overload of `DebugDrawTrajectory` from `TrajectoryTypes.cpp`. CMC also compiles the character-movement prediction helpers and `HandleTransformTrajectoryWorldCollisionsWithGravity` from the PoseSearch library. Mover supplies timestamped transforms from the Godot walking, sliding and falling mode implementations. The Godot adapter supplies physics queries for CMC and renders the debug lines emitted by the UE drawing function.

The traversal preview uses the installed 5.9 Pose Search montage sampling loop and a shared Skew Warp adapter for playback and prediction. It reads authored warp windows and live ledge targets. The original CMC pawn used warped montage predictions with `a.PoseSearchTrajectory.UseWarpedMontage 1`. Its live traces contained 46 samples, while the original Mover pawn supplied 31 movement predictor samples even during a montage. Godot uses montage prediction during traversal in both modes. Clip choices in the original course and the Godot port can differ. The [capture tool](../dev/tools/gasp_traversal_trajectory_reference.py) records Unreal trajectories and the active montage. The [course check](../dev/tests/gasp_traversal_trajectory_check.gd) compares forecast samples with subsequent Godot character movement and checks the transition back to ordinary locomotion.

The 1,006-frame [CMC trace](../dev/tests/fixtures/cmc_59.txt) retained the earlier capsule trajectory. Compared to the earlier Unreal capture, the largest joint difference was about 6.1 mm. The 900-frame [orbit trace](../dev/tests/fixtures/orbit_59.txt) was unchanged. These comparisons do not support attributing a general foot-placement fix to the engine update.

In the historical UE 5.9 baseline, the Godot CMC route had maximum capsule errors of 0.018, 0.602 and 0.437 mm along X, Y and Z. Mean 3D errors were 72.5 and 57.4 mm at the left and right forefeet, 18.7 mm at the pelvis and 23.6 mm at the head. [Eight directions per gait](../dev/tests/fixtures/directions_59.json) gave 12/24 exact starts and 10/24 exact stops despite peak speed error below 0.000006 m/s. Compare the support foot, pose history, candidate costs and animation time before changing movement speed. The old capture toggled crouch on every teleport. The new converter rejects incomplete or mixed-gait groups.

The CMC chained-reversal check still reported 104 clip differences and up to about 176 degrees of animated root-yaw error against the recorded route. Repeated turns with and without a corner still showed backward travel and facing errors on exit. The stride probe showed excess animated travel in one circling direction, a heading error after grazing a wall, and slower heading recovery on the negative 135-degree turn.

The [current pose comparison workflow](pose-parity.md) measures clip selection, animation time, search cost and evaluated joint positions separately. Remaining differences include pose selection and timing, turning and landing poses, ground correction, Control Rig, Chaos contacts, StateTree behavior and alternative movement styles. The POI level, Unreal editor controls, networking and other character sets are outside the playable conversion. RagdollLevel uses imported component bounds and timings with Godot materials and collision primitives. Editor proxy meshes, text, level widgets and separate Unreal blocking volumes are omitted.

## Chained reversal search at frame 575

The [reversal chain fixture](../dev/tests/fixtures/reversal_chain_59.txt) comes from UE 5.9 PIE. The first different clip appears on frame 575, at the second reversal. The capsule position and speed still agree with the capture. UE selected `Run_Turn_R_180_Rfoot` at 0.6667 seconds (pose 8925, cost 0.39886). Godot selected `Run_Turn_R_180_Lfoot` at 0.8667 seconds. Both runtimes excluded fresh entries into the outgoing `Run_Turn_L_180_Rfoot` asset at that frame. UE's trace records pose 9355 with `DiscardedBy_AssetReselection`.

The live queries differ in root heading and local foot velocities. An isolated Godot replay of the converted UE query still ranked the Lfoot pose at 0.36184 and the Rfoot pose at 0.42217 using Godot's index. The test trace had no entry for the Lfoot pose in UE's recorded candidates at frame 575. Feeding the frame 576 UE query likewise selected UE's L-turn Rfoot pose in Godot. This isolates a disagreement in candidate selection or indexed feature values at 575, with downstream effects on the continuing pose. The trace and query replay do not isolate PCA pruning, feature normalization or index values as a single cause.

### Access to the UE index

The [installer's Unreal entry point](../dev/tools/setup_unreal.py) runs Python exporters and writes asset metadata. `UPoseSearchDatabase::GetNumAnimationAssets` and `GetAnimationAsset` are reflected, as shown in the installed `PoseSearchDatabase.h`. `GetSearchIndex` is a public native C++ method without a `UFUNCTION` declaration. It returns the native `UE::PoseSearch::FSearchIndex` struct. The editor's Python binding generator enumerates reflected functions. The existing installer and text exports expose source entries and settings. The native index is derived data, and `UPoseSearchDatabase::Serialize` serializes it when saving or loading cooked packages.

The installed `UnrealEditor-PoseSearch.dll` exports `UPoseSearchDatabase::GetSearchIndex`, `FAsyncPoseSearchDatabasesManagement::RequestAsyncBuildIndex`, and the index methods `GetPoseValuesSafe`, `PCAProject` and `GetPoseToPCAValuesVectorIndexes`. A separate Unreal C++ editor module or commandlet could request an index build with `NewRequest | WaitForCompletion`, check for `Success` and read the index. `FSearchIndex` holds the PCA weights, mean, projection matrix, projected vectors, pose mapping and KD tree. This path was verified against headers and exports. A native exporter and its build on the installed editor have yet to be verified.

`UPoseSearchDatabase::SearchPCAKDTree` is private. The installed source projects a query, requests up to the configured neighbor count from `FKDTree::FindNeighbors`, then resolves pose mappings and filters before full-dimensional scoring. The Run Pivots database uses the defaults of four components and 200 neighbors. The PIE Pose Search trace records tracked candidate poses, flags and costs for the observed query. The [trace reader](../dev/tools/pose_trace.py) currently emits the winner and query per frame. A raw pre-filter neighbor list or an exhaustive substitute requires separate validation against the native index and search path.

## Reference and reproduction

The installed editor reported **5.9.0, changelist 61469031**. Static inspection used REA `inspect_pe_resources` to identify the local binaries.

| Binary | SHA-256 | REA evidence |
| --- | --- | --- |
| `UnrealEditor-PoseSearch.dll` | `7c2c21fa7b2ceb6257af997d89d810cb7e7e9c5c50514042b85b47e1b2220457` | `ev_aa8cafcd8fe05c24d7b13c87f094cf4b4d1ff4fd995ffbb8386ba16c33e0e777` |
| `UnrealEditor-AnimationWarpingRuntime.dll` | `78336af88709cebe03c0b9b0aaaaab47c0baae7f672d3243a16740408d6d2967` | `ev_879883a743be5f9559c190ae14aa584614fc8a486c3443685b663dde1a78e333` |

Runtime evidence comes from Play In Editor captures. The Blueprint exports identify the active chooser and animation graph settings. In the installed source, `PoseSearchTrajectoryLibrary.cpp` describes CMC trajectory sampling and floor adjustment. `MoverPoseSearchTrajectoryPredictor.cpp` connects prediction to Mover, whose airborne forecast can extend below the floor. `PoseSearchTraceLogger` defines the recorded search state. `AnimNode_Steering.cpp` and `AnimNode_BlendStack.cpp` describe downstream animation evaluation. The [capture and comparison steps](pose-parity.md) link the trace to the evaluated joint positions.

Run [the test suite](testing.md) with the generated 5.9 data. The extended pair check is separate.

```powershell
python dev/tools/local_data.py
pwsh -File dev/tools/verify.ps1
godot --headless --fixed-fps 60 --script res://dev/tests/gasp_pairs_check.gd -- --no-mouse-capture --all-pairs
```

To refresh references, use disposable editor projects and the flags at the top of [gasp_reference.py](../dev/tools/gasp_reference.py). The [direction recorder](../dev/tools/gasp_strafe_reference.py) keeps crouch active for the whole final group. Convert its output with `python dev/tools/gasp_reference.py --directions strafe.csv dev/tests/fixtures/directions_59.json`. The [Mover recorder](../dev/tools/gasp_mover_reference.py) uses the default pawn. The [inventory tool](../dev/tools/audit_catalog.py) accepts `--audit` pointing to the generated audit directory.
