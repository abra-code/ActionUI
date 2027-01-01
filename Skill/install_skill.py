#!/usr/bin/env python3
"""
ActionUI Skill Installer
========================
Deploy a built skill flavor to a target location.

The `claude` flavor installs as a Claude Code skill directory (SKILL.md + scripts + docs).
The `capable` and `lite` flavors install as a single concatenated SKILL.md file,
intended to be pasted into a system prompt or attached as a document.

The flavor is built again by build_skill.py before every install, so what is installed comes from
the sources as they are now, never from an earlier build left in Skill/dist.

Usage:
    # Install the claude flavor into the current project's .claude/skills/actionui/
    python3 Skill/install_skill.py claude

    # Install the claude flavor at the user level (~/.claude/skills/actionui/)
    python3 Skill/install_skill.py claude --user

    # Install the claude flavor into a specific Claude Code project
    python3 Skill/install_skill.py claude --dest /path/to/project

    # Write the capable / lite flavor SKILL.md to a file
    python3 Skill/install_skill.py capable --out actionui-capable.md
    python3 Skill/install_skill.py lite    --out actionui-lite.md

    # Or print to stdout (for piping)
    python3 Skill/install_skill.py capable --print
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
DIST_DIR = REPO_ROOT / "Skill" / "dist"
BUILD_SCRIPT = REPO_ROOT / "Skill" / "build_skill.py"
SKILL_NAME = "actionui"


def build(flavor: str) -> Path:
    """Build the flavor from the sources as they are now and return its folder. Skill/dist is not
    under version control and outlives a change of branch, so a folder found there may have been
    built from other sources: it is never installed as found."""
    src = DIST_DIR / flavor
    # The build's own lines go to standard error, so that --print writes the skill only.
    print(f"[info] building the {flavor} flavor with build_skill.py", file=sys.stderr)
    result = subprocess.run(
        [sys.executable, "-B", str(BUILD_SCRIPT), "--flavor", flavor],
        stdout=sys.stderr,
    )
    if result.returncode != 0:
        print(f"error: build_skill.py failed (exit {result.returncode}); nothing was installed.",
              file=sys.stderr)
        sys.exit(1)
    if not (src / "SKILL.md").exists():
        print(f"error: build did not produce {src/'SKILL.md'}", file=sys.stderr)
        sys.exit(1)
    return src


def claude_target(dest_root: Path, force: bool) -> Path:
    """The folder the claude flavor installs into. Exits when it exists and --force was not
    given, before anything is built."""
    target = dest_root / ".claude" / "skills" / SKILL_NAME
    if target.exists() and not force:
        print(f"error: {target} already exists. Re-run with --force to overwrite.",
              file=sys.stderr)
        sys.exit(1)
    return target


def install_claude(src: Path, target: Path) -> None:
    """Install the claude flavor as a Claude Code skill directory."""
    if target.exists():
        print(f"replacing {target}")
        shutil.rmtree(target)
    target.parent.mkdir(parents=True, exist_ok=True)

    shutil.copytree(src, target)
    print(f"installed → {target}")
    print()
    print("Next steps:")
    print(f"  • Restart Claude Code (or run /skills reload) so it picks up {SKILL_NAME}.")
    print(f"  • The validator is bundled at {target}/scripts/validate_actionui.py.")
    print(f"  • Reference docs live in {target}/docs/.")


def install_single_file(src: Path, out: Path | None, do_print: bool) -> None:
    """Install capable/lite flavor as a single SKILL.md file."""
    skill_md = (src / "SKILL.md").read_text(encoding="utf-8")

    if do_print:
        sys.stdout.write(skill_md)
        return

    if out is None:
        print("error: specify --out FILE or --print", file=sys.stderr)
        sys.exit(2)

    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(skill_md, encoding="utf-8")
    print(f"wrote → {out}")
    print()
    print("Usage:")
    print("  • Paste the file's contents into the target model's system prompt, OR")
    print("  • Attach the file as a document/context input.")


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Install a built ActionUI skill flavor to a target location.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument(
        "flavor",
        choices=["claude", "capable", "lite"],
        help="Which flavor to install",
    )
    parser.add_argument(
        "--dest",
        type=Path,
        help="Destination root for claude flavor (defaults to current directory). "
             "The skill is written to <dest>/.claude/skills/actionui/.",
    )
    parser.add_argument(
        "--user",
        action="store_true",
        help="Install claude flavor at user level (~/.claude/skills/actionui/).",
    )
    parser.add_argument(
        "--out",
        type=Path,
        help="Output file path for capable/lite flavor.",
    )
    parser.add_argument(
        "--print",
        dest="do_print",
        action="store_true",
        help="Print capable/lite flavor SKILL.md to stdout instead of writing to a file.",
    )
    parser.add_argument(
        "--force",
        action="store_true",
        help="Overwrite an existing claude skill directory.",
    )
    args = parser.parse_args()

    if args.flavor == "claude":
        if args.user and args.dest:
            print("error: --user and --dest are mutually exclusive", file=sys.stderr)
            sys.exit(2)
        if args.user:
            dest_root = Path.home()
        elif args.dest:
            dest_root = args.dest.expanduser().resolve()
        else:
            dest_root = Path.cwd()
        target = claude_target(dest_root, args.force)
        install_claude(build(args.flavor), target)
    else:
        if args.out is None and not args.do_print:
            print("error: specify --out FILE or --print", file=sys.stderr)
            sys.exit(2)
        install_single_file(build(args.flavor), args.out, args.do_print)


if __name__ == "__main__":
    main()
