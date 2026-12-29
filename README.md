# Godot Motion Matching

A third-person character controller for Godot 4.8 with motion matching, parkour and active ragdolls. It adapts Epic Games’ [Game Animation Sample (GASP)](https://www.fab.com/listings/880e319a-a59e-4ed2-b268-b32dac7fa016) for Unreal Engine 5.9. The playable demo includes zero-gravity jumps, pendulum impacts and paired NPC tackles.

[Download for Windows x86_64](https://github.com/yunikeil/Godot-Motion-Matching-GASP/releases/download/v0.2.0/GASP-Godot-v0.2.0-windows-x86_64.zip) · [Download for Linux x86_64](https://github.com/yunikeil/Godot-Motion-Matching-GASP/releases/download/v0.2.0/GASP-Godot-v0.2.0-linux-x86_64.tar.gz) · [Build from source](#build-from-source) · [Changelog](CHANGELOG.md) · [Controls](#controls)

![Unreal and Godot compare sprinting, hurdling and turning, followed by Godot pendulum ragdoll, zero-gravity flight and an NPC tackle](docs/media/demo.gif)

## Gameplay

<details>
<summary>Ragdoll falls and recovery</summary>

Press **F10** and cross the pendulum bridge. A swinging pendulum knocks the character off the bridge, and the character gets back up.

![The character falls into a ragdoll and gets back up](docs/media/ragdoll.gif)

</details>

<details>
<summary>Zero-gravity flight</summary>

Press **F10** to visit the physics course, then jump into the zero-gravity zone and drift out to land.

![The character moves through the zero-gravity course](docs/media/flight.gif)

</details>

<details>
<summary>Paired NPC actions</summary>

Press **F9** to visit the NPC level. Run toward an NPC with empty hands and press **F** within reach for a shoulder tackle. Both characters fall and get back up.

![Paired character interaction in the NPC level](docs/media/action.gif)

</details>

<details>
<summary>Traversal trajectory preview</summary>

Switch to Mover with **N**, then press **P** to show the trajectory overlay. Approach the rail, press **Space** to vault, and follow the arc to the lower floor.

![Mover previews the vault trajectory over a rail before landing on the floor below](docs/media/trajectory.gif)

</details>

## Unreal Engine and Godot comparisons

<details>
<summary>Watch seven slow-motion comparisons</summary>

The Unreal Engine 5.9 sample and the Godot 4.8 port receive the same timed movement commands at 60 Hz. Each engine chooses its own animation. Watch which foot takes the landing and how the character turns when input reverses. [Capture notes](docs/comparison.md)

**Sprint and stop · 0.5×**

![Sprint and braking in Unreal Engine and Godot](docs/media/sprint.gif)

**Running jump · 0.5×**

![Running jump and landing in Unreal Engine and Godot](docs/media/jump.gif)

**180° turn · 0.5×**

![Direction reversal in Unreal Engine and Godot](docs/media/pivot.gif)

**Climb from standing · 2.5 m wall · 0.5×**

![Climbing onto a high wall from a standstill in Unreal Engine and Godot](docs/media/climb.gif)

**Running hurdle · 1 m barrier · 0.5×**

![Clearing a low barrier on the run in Unreal Engine and Godot](docs/media/hurdle.gif)

**Vault · 2.5 m drop · 0.5×**

![Vaulting over a railing and landing on the lower floor in Unreal Engine and Godot](docs/media/vault.gif)

**High fall · 30.2 m platform · 0.5×**

![Running off the high platform and landing in Unreal Engine and Godot](docs/media/drop.gif)

</details>

## Play the demo

The demo runs without a Godot or Unreal Engine editor installation. Read the bundled `DEMO-TERMS.txt`.

**Windows x86_64.** Download the [ZIP](https://github.com/yunikeil/Godot-Motion-Matching-GASP/releases/download/v0.2.0/GASP-Godot-v0.2.0-windows-x86_64.zip), choose **Extract All**, then launch `GASP-Godot/GASP-Godot.exe`. Keep the bundled DLLs next to the executable.

**Linux x86_64.** Download the [archive](https://github.com/yunikeil/Godot-Motion-Matching-GASP/releases/download/v0.2.0/GASP-Godot-v0.2.0-linux-x86_64.tar.gz), then extract and launch it as shown below. Keep the bundled `.so` next to the executable.

```sh
tar -xzf GASP-Godot-v0.2.0-linux-x86_64.tar.gz
./GASP-Godot/GASP-Godot.x86_64
```

Step onto the blue **01** pad to your left. Hold **W + Shift** and press **Space** just before the orange barrier. Press **P** to see the trajectory path and sample-facing arrows in 3D, including height in the air. Press **F7** to see the source animation name as you turn.

- Start with Character Movement Component (CMC) and switch to Mover on the same course.
- Vault walls, climb platforms and catch ledges across seven routes.
- Browse 1,879 clips in the animation viewer or try seated interactions in the NPC level.
- Try [paired takedowns and recovery](docs/paired-actions.md) on the NPC level. Press **F10** for pendulums, moving platforms and zero gravity.

[![Seven-route obstacle course](docs/preview.jpg)](docs/gasp-port.md#obstacle-course)

[Starting area](docs/start.jpg) · [Green slope](docs/slope.jpg)

## How motion matching works

The [controller](mechanics/character/full_body/controller.gd) selects a group of clips for the current movement. [Pose search](mechanics/character/full_body/search.gd) scores candidates against the current pose and predicted path. The [animation player](mechanics/character/full_body/playback.gd) blends into the selected clip. During a vault or climb, [traversal](mechanics/character/full_body/traversal.gd) aligns the clip’s root motion with the ledge.

## Build from source

**Windows x64 setup** requires Unreal Engine 5.9 with its engine source files installed, Godot 4.8, Python 3.10 or later with pip, and at least 12 GiB free on the temporary drive.

1. Clone this repository or download and extract the [source ZIP](https://github.com/yunikeil/Godot-Motion-Matching-GASP/archive/refs/tags/v0.2.0.zip). Create a local UE 5.9 project from Epic's [Game Animation Sample](https://www.fab.com/listings/880e319a-a59e-4ed2-b268-b32dac7fa016).
2. Close the Godot project. Double-click [Install.cmd](Install.cmd) and select `GameAnimationSample.uproject` if prompted. The installer converts 1,879 animation clips, builds the models, levels and sounds, and compiles the trajectory extension from the installed Unreal source. The generated data and extension stay local.
3. Launch [Run.cmd](Run.cmd), or open [project.godot](project.godot) in Godot and press **F5**. On later runs, go straight to this step.

Setup uses local NumPy and Zig when available and can install them through pip. See the [setup guide](docs/setup.md) for custom editor paths, log files, and restoring an existing installation.

## Controls

Movement, weapons and camera controls appear at the bottom left. Character selection, movement mode, debug tools, scene shortcuts and window controls appear at the bottom right.

| Input | Action |
| --- | --- |
| WASD / arrow keys | Move relative to the camera / world axes |
| Ctrl or F8 | Toggle walking and running |
| Hold Shift | Sprint |
| C | Crouch or slide at speed |
| Space | Jump in the open or traverse a nearby obstacle |
| Hold Space | Keep checking for a ledge while airborne |
| Middle mouse button | Toggle strafing while facing the camera’s heading |
| Right mouse button / left mouse button | Aim / fire while aiming |
| 1 / 2 / H | Draw the carbine / draw the pistol / holster |
| M | Cycle through UEFN, Manny and Quinn |
| F5 / V | Cycle camera presets / switch shoulders |
| N | Switch between CMC and Mover while grounded |
| F7 / P | Show the source animation name / toggle 3D trajectory history and prediction |
| R / J | Return to the start / teleport to the aim point if there is room |
| F4 / F9 | Open the animation library / visit the NPC level |
| F10 | Visit the physics course or return to DefaultLevel |
| E | Sit or stand in NPC Level |
| F / G | Shove or tackle at a run / takedown in NPC Level, empty hands |
| K | Fall and recover, empty hands |
| Esc / left mouse button | Release / recapture the cursor |
| F1 / F11 | Return to the course / toggle fullscreen |

[Course guide](docs/gasp-port.md#obstacle-course) · [Implementation](docs/gasp-port.md) · [Motion tuning](docs/motion-lab.md) · [Testing](docs/testing.md) · [Results and limitations](docs/ue59-audit.md) · [Pose parity workflow](docs/pose-parity.md)

Feel free to slop. Fork the project and experiment with your own controller, animation setup, or obstacle course.

## License

The project's original source code is available under the [MIT License](LICENSE). See [third-party notices](NOTICE.md) for Epic Games content, media and fonts.
