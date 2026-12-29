# Full-body IK for a custom visual

Follow [the visual setup](motion-lab.md#an-additional-humanoid). The three bundled skins share one skeleton. A fourth visual with the same bind pose and hierarchy copies all local tracks exactly. A different skeleton receives rest-relative rotations and scaled hip displacement. Its **Visual Profile → Body IK** resource adjusts the result to match the driver's final animated hands and feet. Clear this resource for forward kinematics (FK) alone.

The [visual adapter](../integrations/gasp_visuals.gd) runs only while the custom visual is selected. It reads the final pose after interpolation and equipment placement. The source skeleton still controls gameplay. All targets come from that frame of animation. The solver has no independent motion generator, ground raycasts or accumulated corrections between frames.

## Rig settings

Use a uniform scale. Set up the following resources before attaching the scene. The solver caches the hierarchy, mappings and torso limits during binding.

- **Chains** lists three landmarks per limb, using the source bone names. The middle joint must lie between the other two in the follower hierarchy. Helper bones along the path keep their local pose. Limb paths must be disjoint below their common body. Remove a chain if it should follow its parent without trying to maintain contact.
- **Minimum / maximum bend** specify knee or elbow flexion in degrees, with 0° straight. **Swing limit** bounds the thigh or upper arm correction relative to the incoming pose. The animated bend plane follows the target. For a perfectly straight limb, set **Fallback pole** to the desired bend direction in follower skeleton space.
- **Position weight** blends from FK to the animated contact. **Rotation weight** controls how closely the wrist or ankle retains its incoming orientation as the limb turns. **Offset** calibrates a different ankle or grip pivot in the local axes of the transferred end bone. **Pull** sets relative influence on the shared body. By default feet have three times the influence of hands when requests conflict.
- **Joint limits** bounds local rotation changes in degrees at the pelvis and any mapped shared joints. Missing optional bones are skipped. **Pelvis travel** caps translation from the scaled hip target. Translation, offsets and **Tolerance** use follower skeleton units, normally metres.

## Solver and checks

[Body IK](../mechanics/character/full_body/body_ik.gd) measures each pair of segment lengths from the incoming follower pose and uses the cosine rule to project each endpoint into its allowed reach. A single iteration evaluates every limb against the same body pose. It aggregates all residual position errors as weighted translations and angular corrections through their shared ancestors before updating any joint. Iteration stops at tolerance or the configured budget. Unreachable goals leave a gap. Only the pelvis translates, so limbs retain their lengths.

Run `dev/tools/verify.ps1 -Filter 'gasp_(body_ik|retarget|visuals)_check'` with local assets installed. [The contact test](../dev/tests/gasp_body_ik_check.gd) changes proportions on an in-memory copy of the real rig, compares FK and IK while walking and drawing a carbine, then forces conflicting reach limits and reverses the order of the four chains. These checks measure bone transforms. Skin weights and shoe thickness still need inspection on each custom mesh.
