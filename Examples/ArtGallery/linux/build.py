#!/usr/bin/env python3
"""Builds the Art Gallery for Linux into Examples/ArtGallery/out/ArtGallery.app, a folder with the program and its JSON
files. Run it on Linux, from any folder:

  python3 Examples/ArtGallery/linux/build.py [--release] [--run]

  --release  an optimized build
  --run      starts the app once it is built

ActionUI's symbol icons must be generated first: this runs Scripts/prepare-linux-symbols.sh, which downloads two fonts
the first time, when they are not. The program uses the Swift runtime of the toolchain that built it.
ActionUIAdwaita/README.md says how to make an app that goes to other machines.

Exit status: 0 built, 1 a step failed or this is not Linux, 2 bad arguments.
"""

import argparse
import platform
import shutil
import subprocess
import sys
from pathlib import Path

EXAMPLE = Path(__file__).resolve().parent.parent
REPO = EXAMPLE.parent.parent
OUT = EXAMPLE / "out" / "ArtGallery.app"


def make_symbols():
    """ActionUI's symbol icons, compiled into the program. True when they are there."""
    if (REPO / "ActionUIAdwaita" / "CSymbolResource" / "generated" / "symbols-resource.inc").is_file():
        return True
    if subprocess.run(["/bin/bash", REPO / "Scripts" / "prepare-linux-symbols.sh"], cwd=REPO).returncode != 0:
        print("build: Scripts/prepare-linux-symbols.sh failed; it says why above", file=sys.stderr)
        return False
    return True


def build_program(configuration):
    """The program's path, or None when the build failed."""
    # Package.swift leaves the folder out of the package, and SwiftPM warns when it is not there.
    OUT.parent.mkdir(exist_ok=True)
    # --manifest-cache none: ActionUI's Package.swift reads the folder listing.
    command = ["swift", "build", "--package-path", str(EXAMPLE), "-c", configuration, "--manifest-cache", "none"]
    try:
        if subprocess.run(command).returncode != 0:
            print("build: swift build failed", file=sys.stderr)
            return None
        shown = subprocess.run(command + ["--show-bin-path"], capture_output=True, text=True)
    except FileNotFoundError:
        print("build: no swift on PATH; install the Swift toolchain from swift.org", file=sys.stderr)
        return None
    lines = [line.strip() for line in shown.stdout.splitlines() if line.strip()]
    if shown.returncode != 0 or not lines:
        print(f"build: swift build --show-bin-path failed: {shown.stderr.strip()}", file=sys.stderr)
        return None
    program = Path(lines[-1]) / "ArtGallery"
    if not program.is_file():
        print(f"build: no program at {program}", file=sys.stderr)
        return None
    return program


def make_folder(program):
    """The app's folder: the program with the JSON files beside it, where ActionUI looks for them."""
    if OUT.exists():
        shutil.rmtree(OUT)
    OUT.mkdir(parents=True)
    shutil.copy2(program, OUT / program.name)
    for source in sorted((EXAMPLE / "shared").glob("*.json")):
        shutil.copy2(source, OUT / source.name)


def main():
    parser = argparse.ArgumentParser(description="Builds the Art Gallery for Linux.")
    parser.add_argument("--release", action="store_true", help="an optimized build")
    parser.add_argument("--run", action="store_true", help="start the app once it is built")
    arguments = parser.parse_args()
    if platform.system() != "Linux":
        print("build: this builds the Linux app, on Linux; the Apple apps are in apple/, the Windows one in windows/",
              file=sys.stderr)
        return 1
    # SwiftPM names a local package after its folder, and Package.swift asks for the package named ActionUI.
    if REPO.name.lower() != "actionui":
        print(f"build: the repository's folder is named {REPO.name}; Package.swift needs it named ActionUI",
              file=sys.stderr)
        return 1
    if not make_symbols():
        return 1
    program = build_program("release" if arguments.release else "debug")
    if program is None:
        return 1
    try:
        make_folder(program)
    except OSError as error:
        print(f"build: could not make {OUT}: {error}", file=sys.stderr)
        return 1
    print(f"Built {OUT / program.name}")
    if arguments.run:
        try:
            subprocess.Popen([OUT / program.name], cwd=OUT)
        except OSError as error:
            print(f"build: could not start {OUT / program.name}: {error}", file=sys.stderr)
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
