# Install v0.2.0 on Windows x64

Use a trusted local copy of Epic’s [Game Animation Sample](https://www.fab.com/listings/880e319a-a59e-4ed2-b268-b32dac7fa016) for **Unreal Engine 5.9**. The exporter expects this sample’s asset layout and 1,879 animation sequences.

1. Clone this repository or download and extract the [v0.2.0 source ZIP](https://github.com/yunikeil/Godot-Motion-Matching-GASP/archive/refs/tags/v0.2.0.zip). Install Unreal Engine 5.9 with its engine source files, Godot 4.8, and Python 3.10 or later with pip. Leave at least 12 GiB free on the temporary drive. If Python cannot import NumPy, setup downloads a binary wheel from the configured pip index into its temporary folder.
2. Close the Godot project. Double-click [Install.cmd](../Install.cmd) and choose `GameAnimationSample.uproject` if prompted. Setup checks the Epic Vault cache first. You can also drag the file or its enclosing folder onto the launcher.
3. Wait for the success message, then open [project.godot](../project.godot) in Godot and press **F5**, or use [Run.cmd](../Run.cmd).

Setup compiles the trajectory extension from the installed UE 5.9 source. It uses a local Zig compiler or installs Zig 0.14.1 through pip. Rerunning setup updates the extension independently of the animation banks. If a UE 5.9 installation predates traversal warp-window metadata, setup updates that file from cached montage exports when available. It runs the sample conversion when those exports are unavailable or incomplete.

The installer exports a temporary copy with the Python plugin enabled. It builds the motion banks, paired actions, profiles, models, levels and sounds, checks all 1,879 clips and starts the course headlessly. It stages the [23 files](../dev/tools/local-data.txt) as a set. A 5.7 install is upgraded automatically. Existing files are backed up under `.backups/before-59-*` before replacement. The original Unreal project stays unchanged.

## Custom paths

Setup looks for the default Epic Games and Steam installations, then searches PATH. In PowerShell, run the following from the Godot project root with your own paths.

```powershell
$env:GASP_PYTHON = 'D:\Python\python.exe'
$env:GASP_EDITOR = 'D:\Epic Games\UE_5.9\Engine\Binaries\Win64\UnrealEditor-Cmd.exe'
$env:GODOT = 'D:\Godot\godot.exe'
.\Install.cmd 'D:\Unreal Projects\GameAnimationSample\GameAnimationSample.uproject'
```

For unattended use, run `python dev/tools/setup_gasp.py "D:\Unreal Projects\GameAnimationSample"`. The same editor and Godot overrides apply. The selected Python interpreter runs the conversion.

Use `GASP_SAMPLE_59` to specify a local project or `GASP_EDITOR_59` to override the editor. Run `python dev/tools/setup_gasp.py --force` to rebuild a current installation. The [paired bank](paired-actions.md#repair-the-local-bank) can also be repaired separately.

## Restore an existing installation

If you have a working copy of GASP Godot, copy the generated files from that project instead of exporting the sample again. From the new checkout, run

```powershell
python dev/tools/local_data.py --from-dir "D:\Projects\GASP-Godot-working"
python dev/tools/local_data.py
```

Run Install.cmd after restoring to compile the local trajectory extension. Restoring requires a complete 5.9 build and replaces the local set with a backup. For an Unreal project, use [Install.cmd](../Install.cmd).

## Troubleshooting

- If the editor cannot export the sample, check `.godot/setup/unreal.log`. If a packing step fails, check `.godot/setup/build.log`.
- If both the complete animation set and the current trajectory extension exist, setup exits without rebuilding them. Use [the tests](testing.md) to check an existing installation.
- See the [pose parity workflow](pose-parity.md) to record new Unreal and Godot references.
- See the [manual conversion steps](gasp-port.md#rebuilding-the-data) for individual exporters and intermediate formats.
