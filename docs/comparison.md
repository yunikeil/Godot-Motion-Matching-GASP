# Movement comparison

The first seven comparisons use CMC in DefaultLevel. The left panel is Play In Editor in Unreal Engine 5.9.0. The right panel is the Godot 4.8 port using the 5.9 sample data. In these seven clips, each engine picks its own poses. The gray and orange characters have different materials, and the Godot character carries equipment.

<img src="media/demo.gif" alt="Unreal and Godot compare sprint, hurdle, turn, pendulum impact, zero-gravity flight and an NPC tackle" width="100%">

The opening split-screen shows a sprint, running hurdle and 180° turn at normal speed. The opening is followed by side-by-side comparisons of a pendulum fall, zero-gravity flight and a running tackle. The opening montage plays at normal speed.

## Acceleration and braking

<img src="media/sprint.gif" alt="Run, sprint and brake in Unreal and Godot at half speed" width="100%">

The character starts running on tick 0. Sprint starts on tick 48, ends on tick 120 and forward input stops on tick 135. The panels show ticks 30 through 170. Both controllers reach 7 m/s, with different poses for the sprint transition and the stop.

## Running jump

<img src="media/jump.gif" alt="Takeoff and landing in both engines at half speed" width="100%">

Jump is pressed on tick 62 while running forward. The horizontal input stays held through landing. The panels show ticks 32 through 148. Both controllers detect ground contact on tick 124. Watch the right foot touch down while the left leg stays forward, then the left foot takes the next step. The [running jump test](../dev/tests/gasp_jump_turn_check.gd) checks foot order, floor clearance and travel during this transfer.

## Reversal

<img src="media/pivot.gif" alt="Running reversal in both engines at half speed" width="100%">

On tick 81 the input reverses from forward to backward in world space. The panels show ticks 46 through 140. Both engines select the right-turn animation on tick 82.

## Climbing and vaulting

<img src="media/climb.gif" alt="Standing climb in Unreal and Godot at half speed" width="100%">

The character starts 68 cm from the 2.5 m wall. The traversal command comes on tick 0. Both engines start the climb on tick 1. The clip includes eight ticks before the command. Watch the hands on the edge as the feet come up.

<img src="media/hurdle.gif" alt="Running hurdle in Unreal and Godot at half speed" width="100%">

The runner starts 4.5 m from a 1 m barrier. Both engines receive the traversal command on tick 47 and start the hurdle on tick 48.

<img src="media/vault.gif" alt="Running vault off an elevated platform in Unreal and Godot at half speed" width="100%">

The approach and input timing match the hurdle. This time the railing stands at the edge of a 2.5 m platform. Watch how the feet clear the rail and reach the floor below.

## High fall

<img src="media/drop.gif" alt="Full descent from the 30.2 m platform in Unreal and Godot at half speed" width="100%">

The character runs off the circular platform without pressing jump. Both engines select a step off the edge on tick 42. The clip covers ticks 18 through 212, including the full descent and the start of recovery. Godot detects ground contact on tick 191 and Unreal on tick 192. Both start braking on tick 196. Unreal stays low for longer during recovery. The camera follows the fall. The ramp passing behind the character belongs to the adjacent lane.

## Pendulum impact and recovery

<img src="media/ragdoll.gif" alt="Pendulum impact and recovery in Unreal and Godot" width="100%">

The clip covers ticks 0–284. The pendulum hits in Godot on tick 16. Unreal applies the impact impulse on tick 17. Godot starts getting up automatically on tick 140. Unreal uses a Space input to recover.

## Zero-gravity flight

<img src="media/flight.gif" alt="Jump, drift and landing in Unreal and Godot" width="100%">

The clip covers ticks 16–248. Both captures request a jump on tick 35. Godot takes off on tick 36 and lands on tick 220. Unreal takes off on tick 38 and lands on tick 242, about 0.37 seconds later.

## Running NPC tackle

<img src="media/action.gif" alt="Shoulder tackle and fall in Unreal and Godot" width="100%">

In Unreal Play In Editor, the original paired attack and victim animations play directly on CMC characters. The take disables context-specific warping, collision, movement and ragdoll notifies. A script switches both characters to Chaos physics on tick 153. In Godot, the attacker runs at 5 m/s, presses F on tick 55 and both characters enter ragdoll on tick 96.

The two 30 fps captures are aligned by eye on shoulder contact (Unreal frame 35, Godot frame 28). The comparison shows the tackle animation and fall. Input timing differs between the captures.

## Vault trajectory preview

<img src="media/trajectory.gif" alt="Mover vault trajectory in Unreal and Godot" width="100%">

Both captures use Mover gameplay at the same elevated rail, viewed from a fixed side camera. Both select the Vault_1_0_run_F_Lfoot clip base. The 4.14-second comparison plays at half speed and aligns the Space input (Unreal tick 65, Godot tick 63). The Unreal lines connect live Pose History sample positions in Play In Editor. Its forecast stays level at the rail and curves down once the character falls. Godot previews the warped vault arc and lower landing before takeoff.


## Capture method

The first seven comparisons run the simulation at 60 Hz with camera-facing strafing disabled. The ground clips use a side camera at a fixed height. The running jump uses a wider view. The camera follows elevation during the vault and high fall. Each clip uses every second simulation tick. The first seven comparisons and the vault trajectory play at 15 fps for **0.5×** speed. The split-screen opening of the [README demo](../README.md) plays excerpts from the sprint, hurdle and reversal at 30 fps for normal speed. The first seven pairs use a shared input timeline and no interpolation or shifts to match foot contacts. The pendulum and zero-gravity captures use Mover in RagdollLevel at 60 Hz. The pendulum and zero-gravity clips sample every fourth simulation tick without shifting either timeline. The tackle uses the aligned 30 fps captures described above. All three gallery clips play at a nominal 7.5 fps for **0.5×** speed.

The clips show individual runs. See the [UE 5.9 measurements and known differences](ue59-audit.md) for numerical comparisons.

Source footage uses Epic Games’ [Game Animation Sample](https://www.fab.com/listings/880e319a-a59e-4ed2-b268-b32dac7fa016).
