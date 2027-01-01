#!/usr/bin/env python3
"""
ActionUI Skill Builder
======================
Reads Skill/master/skill.meta.json and Skill/master/content/*.md, then assembles
flavor-specific SKILL.md files and packages them with the Python verifier.

Usage:
    python3 Skill/build_skill.py                    # build all flavors + master SKILL.md
    python3 Skill/build_skill.py --flavor claude     # build one flavor only
    python3 Skill/build_skill.py --master-only       # regenerate Skill/SKILL.md only

Output:
    Skill/SKILL.md                   — claude flavor (primary dev reference)
    Skill/dist/claude/SKILL.md       — packaged claude flavor with verifier
    Skill/dist/capable/SKILL.md      — capable-model flavor (Gemini, Grok, GPT-4o, ...)
    Skill/dist/lite/SKILL.md         — lite/local model flavor
"""

import argparse
import json
import os
import re
import shutil
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).parent.parent
MASTER_DIR = REPO_ROOT / "Skill" / "master"
CONTENT_DIR = MASTER_DIR / "content"
META_FILE = MASTER_DIR / "skill.meta.json"
VERIFIER_SRC = REPO_ROOT / "Tools" / "verifier"
# What of Tools/verifier goes into a packaged skill: the two command-line scripts and the Python
# files of the `verifier` package. Its tests, compiled files and anything else in the folder stay out.
VERIFIER_SCRIPTS = ["validate_actionui.py", "is_actionui_json.py"]
VERIFIER_PACKAGE = "verifier"
# The core element schemas, shared with the Swift verifier; packaged as scripts/schemas/, where the
# Python verifier looks first.
VERIFIER_SCHEMAS = REPO_ROOT / "ActionUIVerifier" / "Schemas"
SKILL_MAIN = REPO_ROOT / "Skill" / "SKILL.md"
# The kinds of file the packaged docs/ folder takes: the schema documents and the element templates.
DOC_SUFFIXES = {".md", ".json"}


# ── Copying by allow list ─────────────────────────────────────────────────────
#
# A packaged skill is text an agent follows and a script it runs, so a copy takes only the kinds of
# file it expects, and never follows a symbolic link: a link in a source folder would bring the
# content of a file from anywhere on this machine into the skill.

def _refuse_link(path: Path) -> None:
    """Stop the build if path, or a folder between it and the repository's root, is a link."""
    for part in [path, *path.parents]:
        if part == REPO_ROOT:
            return
        if part.is_symlink():
            print(f"error: {part} is a symbolic link. The skill is built from regular files only; "
                  f"replace the link with the file or remove it.", file=sys.stderr)
            sys.exit(1)


def _raise(error: OSError) -> None:
    raise error


def _copy_file(src: Path, dst: Path) -> None:
    """Copy one regular file, creating the folder it goes into."""
    _refuse_link(src)
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dst)


def _copy_tree(src: Path, dst: Path, suffixes: set[str]) -> None:
    """Copy the files below src whose suffix is in suffixes, keeping the folders. Files of any
    other kind and __pycache__ folders are left out; a symbolic link stops the build."""
    _refuse_link(src)
    # os.walk skips a missing or unreadable folder silently unless onerror raises.
    for folder, subfolders, files in os.walk(src, onerror=_raise, followlinks=False):
        folder_path = Path(folder)
        for name in subfolders:
            _refuse_link(folder_path / name)
        subfolders[:] = sorted(name for name in subfolders if name != "__pycache__")
        for name in sorted(files):
            file_path = folder_path / name
            _refuse_link(file_path)
            if file_path.suffix in suffixes:
                _copy_file(file_path, dst / file_path.relative_to(src))


# ── YAML front-matter parsing (no external deps) ──────────────────────────────

def parse_frontmatter(text: str) -> tuple[dict, str]:
    """Split YAML front-matter from markdown body. Returns (meta, body)."""
    if not text.startswith("---"):
        return {}, text
    end = text.find("\n---", 3)
    if end == -1:
        return {}, text
    fm_block = text[3:end].strip()
    body = text[end + 4:].lstrip("\n")
    meta = {}
    for line in fm_block.splitlines():
        if ":" in line:
            k, _, v = line.partition(":")
            v = v.strip()
            if v.startswith("[") and v.endswith("]"):
                items = [i.strip() for i in v[1:-1].split(",")]
                meta[k.strip()] = items
            else:
                meta[k.strip()] = v
    return meta, body


# ── Content loading ───────────────────────────────────────────────────────────

def load_content_pieces(meta: dict) -> dict[str, tuple[dict, str]]:
    """Return {content_id: (frontmatter, body)} for all declared content."""
    pieces = {}
    for entry in meta["content"]:
        filename = Path(entry["file"]).name
        path = CONTENT_DIR / filename
        if not path.exists():
            print(f"[WARN] content file not found: {path}", file=sys.stderr)
            continue
        _refuse_link(path)
        text = path.read_text(encoding="utf-8")
        fm, body = parse_frontmatter(text)
        pieces[entry["id"]] = (fm, body)
    return pieces


# ── Flavor-specific transformations ──────────────────────────────────────────

def apply_transforms(body: str, content_id: str, flavor: str, flavor_cfg: dict) -> str:
    """Apply per-flavor transformations to a content piece body."""
    # Validation section: adapt script-execution instruction for non-script flavors
    if content_id == "validation" and not flavor_cfg.get("script_execution", True):
        body = body.replace(
            "```bash\npython3 Skill/scripts/validate_actionui.py <file-or-directory>\n```",
            "```bash\n# If you have Python available:\npython3 validate_actionui.py <file>\n```\n\n"
            "If you cannot run scripts, manually verify: no duplicate `id` values, "
            "all property names match the element schema, all required fields present."
        )

    # Lite: strip Markdown tables (replace with brief prose)
    if flavor_cfg.get("format") == "markdown":
        body = _strip_tables(body)

    return body


def _strip_tables(text: str) -> str:
    """Remove Markdown tables, preserving the heading above each table."""
    lines = text.splitlines()
    result = []
    i = 0
    while i < len(lines):
        line = lines[i]
        # Detect table header row (contains | and next line is separator)
        if "|" in line and i + 1 < len(lines) and re.match(r"^\|[-| :]+\|", lines[i + 1]):
            # Skip the entire table block
            while i < len(lines) and "|" in lines[i]:
                i += 1
            result.append("*(see schema files for full reference)*")
        else:
            result.append(line)
            i += 1
    return "\n".join(result)


# ── Assembly ──────────────────────────────────────────────────────────────────

def _build_description(meta: dict, flavor: str, flavor_cfg: dict) -> str:
    """Build the description field, appending trigger keywords for lite flavor."""
    base = meta["description"]
    triggers = flavor_cfg.get("triggers", [])
    if triggers:
        kw = ", ".join(triggers)
        return f"{base}\nKeywords: {kw}"
    return base


HEADER_TEMPLATE = """\
---
name: {name}
description: >
  {description}
version: "{version}"
---

# ActionUI Skill
"""

FOOTER = "*Generated by Skill/build_skill.py - edit Skill/master/content/*.md, not this file.*"


def assemble(meta: dict, pieces: dict, flavor: str) -> str:
    """Assemble a SKILL.md string for the given flavor."""
    flavor_cfg = meta["flavors"][flavor]
    max_levels = flavor_cfg["disclosure_levels"]
    description = _build_description(meta, flavor, flavor_cfg)

    parts = [HEADER_TEMPLATE.format(
        name=meta["name"],
        description=description,
        version=meta["version"],
    )]

    for entry in meta["content"]:
        cid = entry["id"]
        if flavor not in entry["flavors"]:
            continue
        if entry["level"] not in max_levels:
            continue
        if cid not in pieces:
            continue
        _fm, body = pieces[cid]
        body = apply_transforms(body, cid, flavor, flavor_cfg)
        parts.append(body.strip())
        parts.append("")

    parts.append(FOOTER)
    return "\n\n".join(parts) + "\n"


# ── Distribution packaging ────────────────────────────────────────────────────

def _copy_docs(meta: dict, docs_out: Path) -> None:
    """Copy Documentation/ reference material into docs/ inside the dist flavor."""
    docs_src_rel = meta["build"].get("docs_source")
    if not docs_src_rel:
        return
    docs_src = REPO_ROOT / docs_src_rel

    if docs_out.exists():
        shutil.rmtree(docs_out)
    docs_out.mkdir()

    for name in ["ActionUI-Elements.md", "ActionUI-JSON-Guide.md", "ActionUI-MenuBar-JSON-Guide.md"]:
        src = docs_src / name
        if src.exists():
            _copy_file(src, docs_out / name)

    for subdir in ["Schemas", "Elements"]:
        src = docs_src / subdir
        if src.exists():
            _copy_tree(src, docs_out / subdir, DOC_SUFFIXES)

    _copy_addon_docs(docs_out)


def _copy_addon_docs(docs_out: Path) -> None:
    """Merge each add-on's Documentation/Schemas + Elements into the dist docs/, so an
    add-on element's schema doc and insert template sit alongside the core ones."""
    addons = REPO_ROOT / "Add-ons"
    if not addons.is_dir():
        return
    for addon in sorted(addons.iterdir()):
        for subdir in ["Schemas", "Elements"]:
            src = addon / "Documentation" / subdir
            if not src.is_dir():
                continue
            _refuse_link(src)
            dst = docs_out / subdir
            dst.mkdir(parents=True, exist_ok=True)
            for f in sorted(src.iterdir()):
                _refuse_link(f)
                if f.is_file() and f.suffix in DOC_SUFFIXES:
                    _copy_file(f, dst / f.name)


def _copy_addon_schemas(scripts_out: Path) -> None:
    """Copy each add-on's verifier schemas into the bundled verifier's reserved
    schemas/add-ons/<AddOn>/ directory. The dist verifier has no repo around it to
    auto-discover Add-ons/ from, so the self-contained copy is what lets it validate
    add-on element types."""
    addons = REPO_ROOT / "Add-ons"
    if not addons.is_dir():
        return
    dest_root = scripts_out / "schemas" / "add-ons"
    for addon in sorted(addons.iterdir()):
        schema_src = addon / "Schemas"
        if not schema_src.is_dir():
            continue
        _refuse_link(schema_src)
        dest = dest_root / addon.name
        dest.mkdir(parents=True, exist_ok=True)
        for f in sorted(schema_src.glob("*.json")):
            _copy_file(f, dest / f.name)


def package_flavor(meta: dict, skill_md: str, flavor: str) -> None:
    """Write SKILL.md + verifier + docs into Skill/dist/<flavor>/."""
    out_dir = REPO_ROOT / "Skill" / "dist" / flavor
    scripts_out = out_dir / "scripts"
    docs_out = out_dir / "docs"
    # Start from nothing, so a file an earlier build put there (from another branch, or of a kind
    # no longer copied) cannot stay in the package.
    _refuse_link(out_dir)
    if out_dir.exists():
        shutil.rmtree(out_dir)
    out_dir.mkdir(parents=True)
    scripts_out.mkdir()

    (out_dir / "SKILL.md").write_text(skill_md, encoding="utf-8")

    for name in VERIFIER_SCRIPTS:
        _copy_file(VERIFIER_SRC / name, scripts_out / name)
    _copy_tree(VERIFIER_SRC / VERIFIER_PACKAGE, scripts_out / VERIFIER_PACKAGE, {".py"})

    _copy_tree(VERIFIER_SCHEMAS, scripts_out / "schemas", {".json"})
    _copy_addon_schemas(scripts_out)
    _copy_docs(meta, docs_out)

    print(f"  [{flavor}] → {out_dir}")


# ── CLI ───────────────────────────────────────────────────────────────────────

def main() -> None:
    parser = argparse.ArgumentParser(description="ActionUI Skill Builder")
    parser.add_argument("--flavor", choices=["claude", "capable", "lite"],
                        help="Build a single flavor only")
    parser.add_argument("--master-only", action="store_true",
                        help="Regenerate Skill/SKILL.md (claude flavor) only; skip dist packaging")
    args = parser.parse_args()

    if not META_FILE.exists():
        print(f"error: {META_FILE} not found", file=sys.stderr)
        sys.exit(1)

    _refuse_link(META_FILE)
    meta = json.loads(META_FILE.read_text(encoding="utf-8"))
    pieces = load_content_pieces(meta)

    missing = [e["id"] for e in meta["content"] if e["id"] not in pieces]
    if missing:
        print(f"[WARN] missing content pieces: {missing}", file=sys.stderr)

    if args.master_only:
        skill_md = assemble(meta, pieces, "claude")
        SKILL_MAIN.write_text(skill_md, encoding="utf-8")
        print(f"  [master] → {SKILL_MAIN}")
        print("Done.")
        return

    flavors_to_build = [args.flavor] if args.flavor else list(meta["flavors"].keys())

    print("Building skill flavors…")
    for flavor in flavors_to_build:
        skill_md = assemble(meta, pieces, flavor)
        if flavor == "claude":
            SKILL_MAIN.write_text(skill_md, encoding="utf-8")
            print(f"  [master] → {SKILL_MAIN}")
        package_flavor(meta, skill_md, flavor)

    print("Done.")


if __name__ == "__main__":
    main()
