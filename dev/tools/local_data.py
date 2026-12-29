"""Verify or restore locally built runtime data without changing tracked files."""
import argparse
from pathlib import Path
import sys

from setup_gasp import FILES, ROOT, install, matches_sample, pending


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--from-dir", type=Path, help="another complete UE 5.9 Godot build")
    args = parser.parse_args()
    if args.from_dir:
        source = args.from_dir.resolve()
        if source == ROOT:
            parser.error("Choose another installation as the source")
        # Never combine an old or partial set of banks with a new skeleton.
        install(source)
    missing = pending()
    if missing:
        print("Missing local data. See docs/setup.md.")
        print("\n".join(missing))
        return 1
    if not matches_sample(ROOT):
        print("Rebuild the complete UE 5.9 dataset with Install.cmd.")
        return 1
    print(f"Found all {len(FILES)} UE 5.9 data files. Run dev/tools/verify.ps1 for gameplay tests.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError) as error:
        sys.exit(str(error))
