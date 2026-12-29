# UE 5.9 pose parity workflow

Use UE 5.9.0 CL 61469031, the matching Game Animation Sample, Godot 4.8, Python 3.10+ and the [23 local data files](setup.md). These Windows steps run from the Godot project root and write to `.godot/parity59`. Use a fresh output directory for each capture set.

## Capture Unreal at 60 Hz

Create a disposable copy of the sample under `.godot/parity59/UE`, with the project file, `Content` and `Config`. Enable `PythonScriptPlugin` in the copied project's plugin list. The CMC and orbit recorder makes an unsaved flat floor for the test. The Mover recorder loads DefaultLevel and uses its default pawn.

Set the editor path for your machine. Stage the Mover script at the path shown so its script-relative output lands under the capture directory.

```powershell
$editor = 'C:\Program Files\Epic Games\UE_5.9\Engine\Binaries\Win64\UnrealEditor-Cmd.exe'
$work = (Resolve-Path .godot/parity59).Path
$project = Join-Path $work 'UE/GameAnimationSample.uproject'
New-Item -ItemType Directory -Force "$work/dev/tools" | Out-Null
Copy-Item dev/tools/gasp_reference.py,dev/tools/gasp_mover_reference.py "$work/dev/tools"

$env:GASP_EXTENDED_JOINTS = '1'
$env:GASP_RECORD_CLOCK = '1'
Remove-Item Env:GASP_TURN_REFERENCE,Env:GASP_ORBIT_REFERENCE,Env:GASP_POSE_SKELETON -ErrorAction SilentlyContinue

function Capture-Route($route, $script) {
    $record = Join-Path "$work/dev/tools" $script
    $args = @(
        ('"{0}"' -f $project)
        ('-ExecutePythonScript="{0}"' -f $record)
        '-trace=PoseSearch,Object'
        ('-tracefile="{0}/{1}.utrace"' -f $work,$route)
        '-UseFixedTimeStep', '-FPS=60', '-RenderOffscreen', '-NoMouse'
        '-unattended', '-NoSplash', '-NoSound', '-NoP4', '-NoLiveCoding'
        '-NoAutoLoadPackages', '-ResX=640', '-ResY=360'
        ('-abslog="{0}/{1}.log"' -f $work,$route)
    )
    $run = Start-Process -FilePath $editor -ArgumentList $args -WindowStyle Hidden -Wait -PassThru
    if ($run.ExitCode -ne 0) { throw "Unreal capture failed for $route" }
}
Capture-Route cmc gasp_reference.py
$env:GASP_ORBIT_REFERENCE = '1'
Capture-Route orbit gasp_reference.py
Remove-Item Env:GASP_ORBIT_REFERENCE
Capture-Route mover gasp_mover_reference.py
Remove-Item Env:GASP_EXTENDED_JOINTS,Env:GASP_RECORD_CLOCK
```

Check each log for the requested channels and a completed PIE session. The CMC and orbit CSV and clock pairs are in `UE/Saved`. The Mover pair is in `.godot/gasp_audit` inside the capture directory. The CSV records the selected sequence, database when exposed, and 15 joint positions. Keep each CSV and clock file with the trace from the same run. The clock file contains a Windows performance-counter mark per recorded tick.

## Decode and compare

```powershell
python dev/tools/pose_trace.py "$work/UE/Saved/cmc_reference.csv" "$work/cmc.utrace" "$work/reference.csv" --route-type cmc
python dev/tools/pose_trace.py "$work/UE/Saved/orbit_reference.csv" "$work/orbit.utrace" "$work/orbit.csv" --route-type orbit
python dev/tools/pose_trace.py "$work/.godot/gasp_audit/mover_pose.csv" "$work/mover.utrace" "$work/mover_ref.csv" --route-type mover

godot --headless --fixed-fps 60 --script res://dev/tests/record_pose_route.gd -- --no-mouse-capture
python dev/tools/compare_pose_routes.py "$work" --replay .godot --out "$work/report" --strict
```

The decoder associates trace events with tick boundaries and checks their world clocks. The Godot recorder replays the route inputs, using the checked-in camera headings in [orbit_59.txt](../dev/tests/fixtures/orbit_59.txt) for orbit. It writes three `*_parity.csv` files in the project's `.godot` directory. The CMC and orbit windows start at tick 146, with 1,006 and 900 ticks respectively. Mover starts at tick 1 and has 611 ticks. The comparator aligns each pair by tick, converts coordinates to a common frame and writes one CSV per route plus `summary.json`. Joint distances are in centimetres and clip time differences are in milliseconds. Use a separate output directory when measuring a baseline.

Strict mode returns exit code 1 when the captured fields differ. CMC and orbit require trace data for every compared tick. Mover emits sparse search events, so the trace provides animation times and costs only on those event ticks. The CSV's clip names and joint positions still cover the whole route. Unreal database pose indices and Godot clip-local frame indices are recorded as diagnostics because they use different index spaces. See the [5.9 audit](ue59-audit.md) for engine evidence and the remaining differences.
