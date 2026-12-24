#!/usr/bin/env python3
"""Builds the Art Gallery for Windows into Examples/ArtGallery/out/ArtGallery, a folder with the program, the DLLs of
ActionUI and the Windows App SDK that it loads, and its JSON files. Run it on Windows, from any folder:

  python Examples/ArtGallery/windows/build.py [--install-runtime] [--release] [--run]

  --install-runtime  first installs the Windows App SDK runtime for the current user (needed once)
  --release          an optimized build
  --run              starts the app once it is built

ActionUI's shim must be built first: this runs "Scripts/ci-windows.py shim" when it is not, or when --install-runtime
is given. After a change in ActionUIWinUI/Shim, run that yourself. The Swift runtime's DLLs are not copied: Windows
finds them on PATH, where the Swift installer puts them. ActionUIWinUI/README.md lists what an app that goes to other
machines carries.

Exit status: 0 built, 1 a step failed or this is not Windows, 2 bad arguments.
"""

import argparse
import platform
import shutil
import subprocess
import sys
from pathlib import Path

EXAMPLE = Path(__file__).resolve().parent.parent
REPO = EXAMPLE.parent.parent
OUT = EXAMPLE / "out" / "ArtGallery"
ARCH = "arm64" if platform.machine().upper() == "ARM64" else "x64"
SHIM = REPO / ".build" / "winui-shim" / ARCH
DLLS = ["ActionUIWinUIShim.dll", "Microsoft.WindowsAppRuntime.Bootstrap.dll"]
# A window program, not a console one, so no console window opens with it.
WINDOW_PROGRAM = ["-Xlinker", "/SUBSYSTEM:WINDOWS", "-Xlinker", "/ENTRY:mainCRTStartup"]


def build_shim(install_runtime):
    """ActionUI's shim, with its import library. True when it is there."""
    needed = [SHIM / name for name in DLLS + ["ActionUIWinUIShim.lib"]]
    if not install_runtime and all(path.is_file() for path in needed):
        return True
    command = [sys.executable, REPO / "Scripts" / "ci-windows.py", "shim"]
    if install_runtime:
        command.append("--install-runtime")
    if subprocess.run(command, cwd=REPO).returncode != 0:
        print("build: Scripts/ci-windows.py shim failed; see .build/ci-windows-results (without the Windows App SDK "
              "runtime, run this again with --install-runtime)", file=sys.stderr)
        return False
    return True


def build_program(configuration):
    """The program's path, or None when the build failed."""
    # Package.swift leaves the folder out of the package, and SwiftPM warns when it is not there.
    OUT.parent.mkdir(exist_ok=True)
    # --manifest-cache none: ActionUI's Package.swift reads the folder listing.
    command = ["swift", "build", "--package-path", str(EXAMPLE), "-c", configuration, "--manifest-cache", "none",
               "-Xswiftc", f"-L{SHIM}"] + WINDOW_PROGRAM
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
    program = Path(lines[-1]) / "ArtGallery.exe"
    if not program.is_file():
        print(f"build: no program at {program}", file=sys.stderr)
        return None
    return program


def make_folder(program):
    """The app's folder: the program and its DLLs, and the JSON files in Resources, where ActionUI looks for them."""
    if OUT.exists():
        shutil.rmtree(OUT)
    (OUT / "Resources").mkdir(parents=True)
    shutil.copy2(program, OUT / program.name)
    for name in DLLS:
        shutil.copy2(SHIM / name, OUT / name)
    # The Windows versions the program is made for, and sharp drawing at every display scale.
    shutil.copy2(REPO / "ActionUIWinUI" / "Apps" / "Smoke" / "ActionUIWinUISmoke.exe.manifest",
                 OUT / f"{program.name}.manifest")
    for source in sorted((EXAMPLE / "shared").glob("*.json")):
        shutil.copy2(source, OUT / "Resources" / source.name)


def main():
    parser = argparse.ArgumentParser(description="Builds the Art Gallery for Windows.")
    parser.add_argument("--install-runtime", action="store_true", help="first install the Windows App SDK runtime")
    parser.add_argument("--release", action="store_true", help="an optimized build")
    parser.add_argument("--run", action="store_true", help="start the app once it is built")
    arguments = parser.parse_args()
    if platform.system() != "Windows":
        print("build: this builds the Windows app, on Windows; the Apple apps are in apple/", file=sys.stderr)
        return 1
    # SwiftPM names a local package after its folder, and Package.swift asks for the package named ActionUI.
    if REPO.name.lower() != "actionui":
        print(f"build: the repository's folder is named {REPO.name}; Package.swift needs it named ActionUI",
              file=sys.stderr)
        return 1
    if not build_shim(arguments.install_runtime):
        return 1
    program = build_program("release" if arguments.release else "debug")
    if program is None:
        return 1
    try:
        make_folder(program)
    except OSError as error:
        print(f"build: could not make {OUT}: {error} (is the app still running?)", file=sys.stderr)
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
