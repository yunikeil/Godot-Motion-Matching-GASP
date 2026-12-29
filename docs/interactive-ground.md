# Snow and mud in NPCLevel

Open **F9** and press **F6** to cycle **Default → Snow → Mud → Default**. Look down at the soles or turn the camera to see the tracks. Walk past the other characters, run and press **C** for the existing slide. The surface only changes rendering. The floor collider, locomotion controller, contact solver and animation clips remain intact.

The [scene adapter](../integrations/surface_lab.gd) reads the player and crowd at the end of each physics step. [Contact sampling](../mechanics/ground/sole_contacts.gd) combines floor state, authored left/right support, and world-space ankle and toe heights. A foot must release before it can stamp again. The ankle-to-toe axis orients each heel, instep, toe and tread pattern. During a slide or a prone pose the low joints sweep short capsules between consecutive positions. Teleports reset those paths.

[The ground field](../mechanics/ground/contact_field.gd) stores compressed areas and displaced ridges separately. Each material retains up to 1,024 occupied world tiles in memory while this scene is loaded. Each tile covers 62.5 cm square. The oldest tile is evicted at capacity. Changing mode and walking away preserve those tiles. Reloading the level clears the history.

| Layer | Width | Cells per side | Cell spacing |
| --- | ---: | ---: | ---: |
| Near | 6.25 m | 320 | 1.95 cm |
| Medium | 20 m | 256 | 7.81 cm |

The windows snap to tile boundaries and refresh at most 30 times per second. Only touched tiles rebuild their coarse samples. A changed window uploads its whole RG8 texture, while a clean, stationary window skips the upload. The [surface shader](../mechanics/ground/surface.gdshader) matches the fine boundary to the coarse triangles. Beyond 10 m along either axis the undisturbed material continues out to the background.

Snow throws windblown particles from contacts. Mud darkens in compressed patches and recent steps produce short ripples. [The player coating](../mechanics/ground/coating.gdshader) accumulates near low joints, then fades as the player lifts away. It uses the driver's interpolated bone centers for all skins. Unusual custom proportions can shift these patches. The sampler assumes this level's horizontal floor at world Y = 0 and the supplied humanoid bone names.

Run `dev/tools/verify.ps1 -Filter gasp_surface_check` with local assets installed. [The check](../dev/tests/gasp_surface_check.gd) covers the F6 controls, player and crowd steps, a slide, a separate prone fixture, tile boundaries, teleport recovery, retained marks, coating and collision preservation.

Design reference: [mrqasuka/godot-motion-matching](https://github.com/mrqasuka/godot-motion-matching/tree/642de4a539dbf82205a44ce02d238e71193da150) for interactive ground. The implementation uses this project's pose tracks and local GDScript and shaders.
