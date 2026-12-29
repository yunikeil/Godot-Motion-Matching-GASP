# Motion matching and character interactions

## In the demo

- **F7** shows the source animation name, current frame, last search cost, candidate count, candidates skipped by bounds and active blend layers. Costs are meaningful within the same query type and weight settings. **P** shows the trajectory path and sample-facing arrows in 3D. Red and orange arrows indicate history. Blue and turquoise arrows indicate prediction. When the ordinary movement forecast approaches an obstacle, its blue samples show the approach up to the first point in range of a traversal action. The rest of the line previews the hurdle, mantle, climb or vault. Press **Space** once you are within reach. After you start the action, the line follows its animation and the red samples retain your actual path. The displayed forecast uses Unreal's Pose Search floor collision pass against the Godot level. The pass corrects vertical positions while preserving sample times and facing. Mover still supplies its original samples to motion matching.
- **F9** opens the crowd scene. Select **F6** for [snow and mud](interactive-ground.md).
- Holster weapons with **H**, run straight from spawn and press **F** within two metres of the first actor. At low speed **F** selects a shove. **G** is a takedown. **K** tests a fall. See [paired actions](paired-actions.md) for recording selection, joint drives, recovery and hit zones.
- **M** cycles the three bundled skins and any optional visual configured below.

## Search and transitions

The 5.9 exporter reads the Dense and Sparse chooser rules, database membership, normalization groups and four pose schemas. The motion controller resolves movement state, requests the matching database and compares the candidate features. A recorded clip supplies the pose. The Mover locomotion chooser selects and plays Relaxed source animations in the live controller. CMC retains its own database path. The direction checks compare chosen recordings and velocities separately because selecting a different lead foot can preserve the same speed.

Each actor has its own search history. Far NPCs switch to the sparse roster across a distance band. Input, collision, paired actions and recovery still advance on the physics tick. The [Windows C++ extension](../native/pose_search/README.md) provides the trajectory kernels and can accelerate search scoring. Disable native search and bounds together to check scoring against the exhaustive GDScript implementation.

The Mover PoseSearchColumn query uses its own transform trajectory. It retains 15 history samples with a 33 ms recording threshold and resamples the 60 Hz simulation into 15 future samples at 100 ms intervals. At 60 Hz, new history records are spaced by three ticks. Query time zero refers to the previous tick, and the current transform is timestamped at the current tick duration. Mover resamples the Godot port's active walking, sliding or falling mode through the horizon. Locally compiled Unreal functions maintain the transform history, resample Mover's simulated transforms and draw the preview used by both controllers. Mover's raw airborne prediction can continue below the floor. The overlay runs the floor collision pass after sampling, without integrating gravity a second time.

The [animation graph settings](../mechanics/character/full_body/anim_graph.gd) come from the CMC and Mover animation blueprints and mannequin skeleton. They determine the turn prediction window, direction compensation, transition duration, depth limit, override window and repeat filtering. CMC weights the root and legs. Mover uses the instant-root time profile. Each layer retains its own clock and heading. The bottom pose can be frozen when the live layer limit is reached. The footstep listener receives events from contributing layers and suppresses repeated cues within the imported time window.

## Motion settings

Select **FullBody** in the level and expand **Motion Settings**. Each controller owns its motion history, active samples and foot state. Actors can share the configuration and animation bank. Duplicate the settings resource to give a character different tuning.

| Setting | Effect |
| --- | --- |
| Trajectory / velocity / body / contact weights | Change the relative cost of each group in ordinary matching. Special actions retain their own selection rules. |
| History seconds / repeat penalty | Discourage jumping back to recently played frames during optional loop changes. Set either to zero to disable. |
| Continuation bias / change ratio | A lower ratio or greater bias keeps the current loop longer. |
| Use bounds | Skip 12-frame blocks whose two future planar positions already cost more than the best candidate. Disable native search too for a script-only baseline. |
| Bone speeds | Per-bone multipliers for profiled blends. A value of 2 halves blend time. Keys use the source names, such as `foot_l`. Omitted bones keep the sample profile. |
| Spine share / warp response | Distribute heading correction and control its smoothing. |
| Release control | Slow the loaded sole and lift the free shoe while braking or pivoting. The extra drag fades out as the support reaches its release radius. |
| Sparse distance / distance margin / sparse stride | Reduce optional loop queries for distant NPCs. Crossing different entry and exit distances avoids toggling at the boundary. Set distance to zero for full detail. |

The ordinary query compares FK feet against the FK training features before floor IK. The foot solver still uses the animated IK targets. Distant agents keep the same physics tick and mandatory transitions. The motion bank shares decoded tracks across actors. Its default 8 MiB limit covers cached float arrays. Active layers can still reference evicted tracks. Set `bank.cache_limit = 0` to disable reuse.

## An additional humanoid

1. Set **FullBody → Visual Profile** to a new resource from [visual_profile.gd](../mechanics/character/full_body/visual_profile.gd). Assign a visual-only scene with a single Skeleton3D and skinned mesh. Keep collisions, controllers and gameplay scripts out of the visual.
2. Set label, yaw and offset. Start with 180 degrees for the native model. The character should face local −Z after mounting. Use uniform scale.
3. Identical bone names bind directly. Basic Godot humanoid names have aliases in [pose_retarget.gd](../mechanics/character/full_body/pose_retarget.gd). Add source-to-target entries in **Names** for custom skeletons. Map the pelvis, head and both complete arms and legs. Include spine, clavicles and fingers when available.
4. Cycle to the new label with **M**. The follower runs after interpolation while visible. Matching rest hierarchies preserve local translations. Other rigs use rest-relative rotations, corrected limb axes and scaled hip displacement. Check the stance, both hands and the floor on the actual mesh. With different proportions the source capsule, limb contacts and weapon mounts remain authoritative. Use the [full-body solver](full-body-ik.md) to correct hand and foot endpoints on the follower.

## Reproducing the measurements

Run from the project directory with local assets installed and Godot 4.8 available on PATH.

```powershell
godot --headless --fixed-fps 60 --script res://dev/tests/measure_soles.gd -- --no-mouse-capture
godot --headless --fixed-fps 60 --script res://dev/tests/measure_soles.gd -- --no-mouse-capture --stops
```

Each route uses six sprint phases and one second of observation. Camera turns take 12 ticks. A sample is the median horizontal travel of at least eight matching sole vertices within 12 mm of the ground in two consecutive ticks. This includes some rolling and intentional skidding. A higher shoe can leave the sample, so this metric alone cannot establish a planted contact.

Use `gasp_graph_check.gd` to verify profiles, interruption, offsets and notification filtering. The schema check compares candidate clips, frames and costs with the reference search. The directional test reports agreement against the UE capture independently. Use the [pose parity workflow](pose-parity.md) to compare aligned clips, animation times, search costs and joint positions.

## Design references

- [mrqasuka/godot-motion-matching](https://github.com/mrqasuka/godot-motion-matching/tree/642de4a539dbf82205a44ce02d238e71193da150) informed pose history, support release, a separate follower skeleton, paired actions and directional hit response.
- [MrWen33/GASP-Godot](https://github.com/MrWen33/GASP-Godot/tree/443b433184772a9f17ec12718be4881b1f3bbcf1) informed per-bone blend timing, pose features and rest-space retargeting.

The local implementations use GDScript and an optional C++ scoring kernel. Neither reference repository is required at runtime.
