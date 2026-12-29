# Testing GASP Godot

Run these commands from the repository root with Godot 4.8 and PowerShell 7. The checks run without a game window or mouse capture. Logs are written to `.godot/verification/`.

## Without local assets

The CMC, Mover and animation play-rate checks use the numerical reference data included in Git.

```powershell
pwsh -File dev/tools/verify.ps1 -SourceOnly
```

The runner defaults to the Windows Steam installation. For another installation, append `-Godot "/path/to/godot"`. You can also run one check directly.

```sh
godot --headless --path . --script res://dev/tests/gasp_motor_parity_check.gd -- --no-mouse-capture
```

## With local assets

[Install the sample data](setup.md) first. During conversion, the installer checks the animation library and starts the course headlessly. To check the 23 generated data files and run the full test suite, use the first two commands below. Use `-Filter` with a regular expression to select individual tests.

```powershell
python dev/tools/local_data.py
pwsh -File dev/tools/verify.ps1
pwsh -File dev/tools/verify.ps1 -Filter 'gasp_station|gasp_library'
```

The traversal prediction check presses **P** and runs a hurdle, straight and angled climbs, a vault and an airborne catch with each controller. It enables the overlay mid-climb, checks predicted points against later character positions and checks actual history across the action and exit.

```powershell
pwsh -File dev/tools/verify.ps1 -Filter 'gasp_traversal_trajectory'
```

To save screenshots and Godot sample traces, set `GASP_TRAJECTORY_OUTPUT` to an output directory and run `res://dev/tests/gasp_traversal_trajectory_check.gd` with rendering enabled. The [UE capture script](../dev/tools/gasp_traversal_trajectory_reference.py) records reference samples from the original course in a disposable Unreal project. Set `GASP_TRAVERSAL_ROUTE` to `Hurdle`, `Climb` or `Vault` and start a fresh session for each route.

See the [5.9 report](ue59-audit.md) for measurements and known limitations.

## v0.2.0 validation

The three source checks pass from a clean checkout. CMC falls back to a GDScript trajectory forecast when the native extension is missing. The full playable sample requires [Windows setup](setup.md), which generates the local game data and builds the extension.

With the native extension enabled, 40 of 44 checks passed in the full run recorded before the fallback was added. Four existing CMC checks still show differences from the Unreal reference.

| Check | Observed difference |
| --- | --- |
| `gasp_chained_turns_check` | Different animation clips and root yaw, backward striding, and different exit angles |
| `gasp_reference_check` | Different lean and turn timing around a corner |
| `gasp_reversal_check` | Heading lag in the 93-tick sprint reversal case |
| `gasp_stride_check` | Heading loss after glancing off a wall |

## Repository checks

Run `python dev/tools/check_repository.py` with Python 3.10 or later to check the Git index for broken documentation links, Python syntax errors, files that exceed their size budgets and accidentally staged runtime data. The file limit is 5 MB, with a 10 MB limit for the extended `docs/media/demo.gif`. The [GitHub workflow](../.github/workflows/repository.yml) runs the same check on pushes and pull requests.
