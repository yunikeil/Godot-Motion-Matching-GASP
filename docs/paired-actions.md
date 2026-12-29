# Paired actions and physical recovery

## Try it in NPC Level

Open NPC Level with F9. Holster any weapon with H. The first actor waits five metres ahead of the spawn for twelve seconds.

- Hold W and tap F when the actor is within two metres. The forward run should end in a shoulder tackle. Both actors fall and get back up.
- Face a nearby actor at less than 2 m/s and press F for a recorded shove.
- Press G for a takedown. The sample has separate standing, walking and running takes.
- Press K to fall. Hold a movement direction or crouch as the character settles to request a moving or crouched recovery.
- R resets the player and releases any pair.

Actions require ground contact, empty hands and a clear line of sight. The approach must be within 60 degrees of the character's forward direction. Each participant uses the same montage clock. A wall that blocks alignment cancels the action.

## Repair the local bank

[Install.cmd](../Install.cmd) builds interactions and recovery together with the other data from Epic's **Game Animation Sample 5.9**. Keep the UE assets, intermediate exports and generated resources local.

From the repository root on Windows, with Unreal Editor 5.9, the 5.9 Vault sample and Godot 4.8 installed in their default locations, repair just the interactions with

```powershell
python dev/tools/setup_pairs.py --force
```

For a separate project copy or custom installation, pass the full paths.

```powershell
python dev/tools/setup_pairs.py --sample "D:\UE\GameAnimationSample\GameAnimationSample.uproject" --editor "D:\UE_5.9\Engine\Binaries\Win64\UnrealEditor-Cmd.exe" --godot "D:\Godot\Godot.exe"
```

The installer stages the sample, runs [the Unreal exporter](../dev/tools/export_pairs.py), reads the original interaction origins, montage timing and notifies with [the converter](../dev/tools/bake_pairs.py), then runs [the Godot packer](../dev/tools/pack_pairs.gd). It replaces `mechanics/character/full_body/pairs.res` after the build succeeds. Use `--force` to replace an existing bank. Use `--extracted <directory>` to reuse an export containing `data/inventory.json`, `raw/*.t3d` and `anims/*.fbx`. The base project can still run without the bank. Missing paired and recovery takes remain unavailable.

## Runtime

The [pair player](../mechanics/character/full_body/shove.gd) searches the recorded time windows using the participants' relative position and facing. It aligns the two roots to the original interaction and samples both poses at the recorded offsets and rates. A tackle uses an attacker and victim recording. No synthetic arm reach replaces a missing role.

The 5.9 export supplies four shove pairs, eight tackle pairs and twelve takedown pairs. Its ragdoll notifies hand each role to [Jolt physics](../mechanics/character/full_body/active_ragdoll.gd) independently. The final animated bone displacements provide initial velocities. Thirteen colliding rigid bodies are connected at the joints. Physical motors use recorded flail, reach and injury targets. The locomotion capsule follows the pelvis until a ground and clearance check permits recovery. The recovery selector compares head, hand, foot and thigh positions against the available recordings and aligns the chosen clip to the fallen body. The bank includes standing, rolling, running, walking and crouched exits.

[Shot tests](../mechanics/character/full_body/hit_zones.gd) use animated body segments up to the nearest solid obstruction. A hit transfers momentum at the contact point and reduces the corresponding joint drive during that fall. Aiming alone has no effect. Further shots can strike the simulated bodies directly.

The design follows the interaction and physics split illustrated by [mrqasuka's motion matching project](https://github.com/mrqasuka/godot-motion-matching). This implementation uses the local Godot pose bank and the project's own Unreal export. The physics approximation and role selection can differ from the original sample.

## Checks

Run the focused checks from the repository root.

```powershell
./dev/tools/verify.ps1 -Filter 'gasp_(pairs|impact|npc|equipment)_check'
```

The paired check needs the local 5.9 bank for its gameplay assertions. The impact check also verifies the missing-bank path, a two-track in-memory playback fixture, the joint layout and ray hits. The fixture never becomes a gameplay asset.
