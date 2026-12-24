#!/usr/bin/env python3
"""
Unit tests for the ActionUI JSON verifier.

Covers the platform-suffix helpers, the cross-platform (authoring) and
--platform (deployment) validation modes, the `platforms` schema annotation,
and the command-line surface (flag parsing, recursion, exit codes).

Run:
    python3 test_validate_actionui.py
    python3 -m unittest -v
"""
from __future__ import annotations

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

_HERE = Path(__file__).parent
sys.path.insert(0, str(_HERE))

from verifier import SchemaLoader, ElementValidator  # noqa: E402
from verifier.platform_filter import (  # noqa: E402
    PLATFORM_FAMILIES,
    split_platform_suffix,
    platform_matches,
    platforms_include,
)

from validate_actionui import find_schemas_dir  # noqa: E402

_SCHEMAS = find_schemas_dir(_HERE)
_VALIDATOR = _HERE / "validate_actionui.py"


def _validate(doc: dict, platform: str | None = None):
    """Validate an in-memory element tree; returns the issue list."""
    validator = ElementValidator(SchemaLoader(_SCHEMAS), target_platform=platform)
    return validator.validate(doc, "test", set())


def _errors(issues):
    return [i for i in issues if i.severity == "error"]


def _warnings(issues):
    return [i for i in issues if i.severity == "warning"]


def _msg(issues):
    return " | ".join(str(i) for i in issues)


class PlatformHelperTests(unittest.TestCase):
    def test_split_platform_suffix(self):
        self.assertEqual(split_platform_suffix("text"), ("text", None))
        self.assertEqual(split_platform_suffix("text:ios"), ("text", "ios"))
        # Splits on the LAST colon only.
        self.assertEqual(split_platform_suffix("a:b:ios"), ("a:b", "ios"))

    def test_umbrella_token_matches_members(self):
        self.assertTrue(platform_matches("apple", "ios"))
        self.assertTrue(platform_matches("apple", "macos"))
        self.assertTrue(platform_matches("android", "androidtv"))

    def test_concrete_token_is_not_an_umbrella(self):
        # 'ios' must not match the generic 'apple' umbrella token.
        self.assertFalse(platform_matches("ios", "apple"))
        self.assertFalse(platform_matches("android", "ios"))

    def test_exact_match(self):
        self.assertTrue(platform_matches("android", "android"))

    def test_platforms_include(self):
        self.assertTrue(platforms_include(["android"], "android"))
        self.assertTrue(platforms_include(["apple"], "macos"))
        self.assertFalse(platforms_include(["android"], "ios"))

    def test_families_are_disjoint_and_cover_suffixes(self):
        # apple and android families do not overlap.
        self.assertTrue(PLATFORM_FAMILIES["apple"].isdisjoint(PLATFORM_FAMILIES["android"]))


class CrossPlatformModeTests(unittest.TestCase):
    """Default mode: no --platform. The JSON is authored for all platforms."""

    def test_valid_document_is_clean(self):
        doc = {
            "type": "VStack",
            "properties": {"spacing": 12, "padding": 16},
            "children": [
                {"type": "Text", "properties": {"text": "hi", "frame": {"width": 100}}},
            ],
        }
        issues = _validate(doc)
        self.assertEqual(issues, [], _msg(issues))

    def test_frame_is_canonical_sizing(self):
        doc = {"type": "Text", "properties": {"text": "x", "frame": {"width": 200, "height": 40}}}
        self.assertEqual(_errors(_validate(doc)), [])
        self.assertEqual(_warnings(_validate(doc)), [])

    def test_frame_infinity_is_accepted(self):
        doc = {"type": "Text", "properties": {"text": "x", "frame": {"maxWidth": "infinity"}}}
        self.assertEqual(_errors(_validate(doc)), [], _msg(_validate(doc)))

    def test_top_level_width_is_not_a_property(self):
        # Regression guard: there is no top-level width/height (not SwiftUI).
        doc = {"type": "Text", "properties": {"text": "x", "width": 100}}
        warns = _warnings(_validate(doc))
        self.assertEqual(len(warns), 1, _msg(_validate(doc)))
        self.assertIn("width", str(warns[0]))
        self.assertIn("not a known property", str(warns[0]))

    def test_android_only_property_unsuffixed_warns(self):
        doc = {"type": "Text", "properties": {"text": "x", "weight": 1}}
        warns = _warnings(_validate(doc))
        self.assertEqual(len(warns), 1, _msg(_validate(doc)))
        self.assertIn("platform-specific", str(warns[0]))
        self.assertEqual(_errors(_validate(doc)), [])

    def test_android_only_property_suffixed_is_clean(self):
        doc = {"type": "Text", "properties": {"text": "x", "weight:android": 1}}
        self.assertEqual(_validate(doc), [], _msg(_validate(doc)))

    def test_android_only_property_wrong_suffix_warns(self):
        doc = {"type": "Text", "properties": {"text": "x", "weight:macos": 1}}
        warns = _warnings(_validate(doc))
        self.assertEqual(len(warns), 1, _msg(_validate(doc)))
        self.assertIn("not available on 'macos'", str(warns[0]))

    def test_common_property_may_be_suffixed_without_warning(self):
        doc = {"type": "Text", "properties": {"text": "base", "text:ios": "ios"}}
        self.assertEqual(_validate(doc), [], _msg(_validate(doc)))

    def test_unknown_property_warns(self):
        doc = {"type": "Text", "properties": {"text": "x", "bogus": 1}}
        warns = _warnings(_validate(doc))
        self.assertEqual(len(warns), 1)
        self.assertIn("not a known property", str(warns[0]))

    def test_frame_bad_value_is_error(self):
        doc = {"type": "Text", "properties": {"text": "x", "frame": {"width": "wide"}}}
        self.assertTrue(_errors(_validate(doc)), _msg(_validate(doc)))

    def test_missing_type_is_error(self):
        self.assertTrue(_errors(_validate({"properties": {"text": "x"}})))

    def test_unknown_type_is_error(self):
        self.assertTrue(_errors(_validate({"type": "Nope"})))

    def test_duplicate_id_is_error(self):
        doc = {
            "type": "VStack",
            "children": [
                {"type": "Text", "id": 5, "properties": {"text": "a"}},
                {"type": "Text", "id": 5, "properties": {"text": "b"}},
            ],
        }
        self.assertTrue(any("duplicate" in str(i) for i in _errors(_validate(doc))))

    def test_same_id_in_platform_variants_of_children_is_clean(self):
        # Only one of children / children:ios survives at runtime.
        for doc in (
            {"type": "VStack", "children": [{"type": "Text", "id": 6}],
             "children:ios": [{"type": "Text", "id": 6}]},
            {"type": "VStack", "children:ios": [{"type": "Text", "id": 6}],
             "children": [{"type": "Text", "id": 6}]},
        ):
            self.assertEqual(_errors(_validate(doc)), [], _msg(_validate(doc)))

    def test_id_in_children_variant_duplicating_rest_of_tree_is_error(self):
        doc = {
            "type": "VStack",
            "overlay": {"type": "Text", "id": 6},
            "children": [{"type": "Text", "id": 7}],
            "children:ios": [{"type": "Text", "id": 6}],
        }
        errs = _errors(_validate(doc))
        self.assertEqual(len(errs), 1, _msg(errs))
        # Subview keys are visited in sorted order: children before overlay.
        self.assertIn("test: overlay: duplicate", str(errs[0]))

    def test_duplicate_id_inside_one_children_variant_is_error(self):
        doc = {
            "type": "VStack",
            "children": [{"type": "Text", "id": 6}],
            "children:ios": [{"type": "Text", "id": 6}, {"type": "Text", "id": 6}],
        }
        errs = _errors(_validate(doc))
        self.assertEqual(len(errs), 1, _msg(errs))
        self.assertIn("children:ios[1]", str(errs[0]))

    def test_variant_types_without_plain_type_ignore_key_order(self):
        # Plain properties apply under both variants; 'title' is known to Button.
        a = {"type:macos": "Button", "type:ios": "Text", "properties": {"title": "Go"}}
        b = {"type:ios": "Text", "type:macos": "Button", "properties": {"title": "Go"}}
        self.assertEqual(_validate(a), [], _msg(_validate(a)))
        self.assertEqual(_validate(b), [], _msg(_validate(b)))

    def test_variant_types_without_plain_type_warn_on_key_no_variant_knows(self):
        doc = {"type:ios": "Text", "type:macos": "Button", "properties": {"titel": "Go"}}
        warns = _warnings(_validate(doc))
        self.assertEqual(len(warns), 1, _msg(warns))
        self.assertIn("for Button or Text or View base", str(warns[0]))

    def test_discriminator_list_is_unknown_type_not_crash(self):
        doc = {"type": "Canvas", "properties": {"operations": [{"type": ["fill"]}]}}
        issues = _validate(doc)
        warns = _warnings(issues)
        self.assertEqual(len(warns), 1, _msg(issues))
        self.assertEqual(warns[0].path, "test: properties.operations[0].type")
        self.assertIn("is not a known type", str(warns[0]))

    def test_discriminator_object_is_unknown_type_not_crash(self):
        doc = {"type": "Canvas", "properties": {"operations": [{"type": {"a": 1}}]}}
        warns = _warnings(_validate(doc))
        self.assertEqual(len(warns), 1, _msg(warns))
        self.assertIn("is not a known type", str(warns[0]))


class TemplateRowDataTests(unittest.TestCase):
    """Inside a data-driven "template" the row supplies isOn / disabled / hidden."""

    @staticmethod
    def _list(template: dict) -> dict:
        return {"type": "List", "id": 600, "properties": {"actionID": "sel"}, "template": template}

    def test_row_booleans_are_accepted_as_strings_in_a_template(self):
        doc = self._list({"type": "Toggle", "properties": {
            "style": "checkbox", "isOn": "$1", "title": "$2", "disabled": "$4", "hidden": "$5",
            "actionID": "packs.toggled"}})
        issues = _validate(doc)
        self.assertEqual(issues, [], _msg(issues))

    def test_the_same_strings_are_still_errors_outside_a_template(self):
        doc = {"type": "Toggle", "properties": {"isOn": "$1", "disabled": "true"}}
        errors = _errors(_validate(doc))
        self.assertEqual(len(errors), 2, _msg(errors))

    def test_nested_template_elements_get_the_same_treatment(self):
        doc = self._list({"type": "HStack", "children": [
            {"type": "Toggle", "properties": {"isOn": "$1", "title": "$2"}},
            {"type": "Text", "properties": {"text": "$3", "hidden": "$4"}},
        ]})
        issues = _validate(doc)
        self.assertEqual(issues, [], _msg(issues))

    def test_other_property_types_are_not_loosened(self):
        doc = self._list({"type": "Text", "properties": {"text": "$1", "opacity": "$2"}})
        errors = _errors(_validate(doc))
        self.assertEqual(len(errors), 1, _msg(errors))
        self.assertIn("opacity", str(errors[0]))

    def test_a_toggle_whose_isOn_is_not_one_column_is_display_only(self):
        for is_on in ["$1 x", "$1\n", "$1$2", "$0", "true", True]:
            doc = self._list({"type": "Toggle", "properties": {"isOn": is_on, "title": "t"}})
            issues = _validate(doc)
            self.assertEqual(_errors(issues), [], _msg(issues))
            warnings = _warnings(issues)
            self.assertEqual(len(warnings), 1, f"{is_on!r}: {_msg(issues)}")
            self.assertIn("single column reference", str(warnings[0]))

    def test_a_toggle_without_isOn_in_a_template_is_display_only(self):
        doc = self._list({"type": "Toggle", "properties": {"title": "t"}})
        warnings = _warnings(_validate(doc))
        self.assertEqual(len(warnings), 1, _msg(warnings))
        self.assertIn("no 'isOn' column reference", str(warnings[0]))

    def test_multi_digit_references_name_one_column(self):
        doc = self._list({"type": "Toggle", "properties": {"isOn": "$12", "title": "t"}})
        self.assertEqual(_validate(doc), [])

    def test_an_image_content_mode_needs_resizable(self):
        def warnings(properties, platform="macos"):
            return _warnings(_validate({"type": "Image", "properties": properties}, platform=platform))
        for properties in [{"systemName": "star", "contentMode": "fit"},
                           {"systemName": "star", "contentMode": "fill", "resizable": False}]:
            found = warnings(properties)
            self.assertEqual(len(found), 1, _msg(found))
            self.assertIn("has no effect unless 'resizable' is true", str(found[0]))
        self.assertEqual(warnings({"systemName": "star", "contentMode": "fit", "resizable": True}), [])
        self.assertEqual(warnings({"systemName": "star", "resizable": True}), [])
        # Cross-platform, a resizable for other platforms only leaves the plain contentMode without effect.
        self.assertEqual(len(warnings({"systemName": "star", "contentMode": "fit", "resizable:android": True},
                                      platform=None)), 1)
        self.assertEqual(warnings({"systemName": "star", "contentMode:ios": "fit", "resizable:ios": True},
                                  platform=None), [])
        # Deployed, the variant for that platform counts.
        self.assertEqual(warnings({"systemName": "star", "contentMode": "fit", "resizable:macos": True}), [])
        # The variant the runtime keeps decides: the more specific false wins over a plain true.
        self.assertEqual(len(warnings({"systemName": "star", "contentMode": "fit", "resizable": True,
                                       "resizable:macos": False})), 1)
        # An umbrella suffix covers its platforms.
        self.assertEqual(warnings({"systemName": "star", "contentMode:ios": "fit", "resizable:apple": True},
                                  platform=None), [])

    def test_table_toggle_column_is_clean(self):
        doc = {"type": "Table", "id": 600, "properties": {
            "columns": ["", "Pack"],
            "columnTypes": [
                {"viewType": "Toggle", "style": "checkbox", "actionID": "packs.toggled", "disabledColumn": 4},
                {"viewType": "Text"},
            ],
            "widths": [28, 240],
            "actionID": "packs.selection.changed",
        }}
        issues = _validate(doc, platform="macos")
        self.assertEqual(issues, [], _msg(issues))

    def test_list_item_type_toggle_is_flagged(self):
        doc = {"type": "List", "id": 1, "properties": {"itemType": {"viewType": "Toggle"}}}
        warnings = _warnings(_validate(doc))
        self.assertEqual(len(warnings), 1, _msg(warnings))


class DeploymentModeTests(unittest.TestCase):
    """--platform <p>: validate as if shipped to one platform."""

    def test_android_only_property_active_on_android(self):
        doc = {"type": "Text", "properties": {"text": "x", "weight:android": 1}}
        self.assertEqual(_validate(doc, platform="android"), [])

    def test_other_platform_variant_is_dropped(self):
        # weight:android is irrelevant for an iOS build — dropped, not warned.
        doc = {"type": "Text", "properties": {"text": "x", "weight:android": 1}}
        self.assertEqual(_validate(doc, platform="ios"), [])

    def test_base_android_only_property_warns_on_ios(self):
        doc = {"type": "Text", "properties": {"text": "x", "weight": 1}}
        warns = _warnings(_validate(doc, platform="ios"))
        self.assertEqual(len(warns), 1, _msg(_validate(doc, platform="ios")))
        self.assertIn("not available on target platform 'ios'", str(warns[0]))

    def test_base_android_only_property_ok_on_android(self):
        doc = {"type": "Text", "properties": {"text": "x", "weight": 1}}
        self.assertEqual(_validate(doc, platform="android"), [])

    def test_other_platform_text_variant_dropped(self):
        doc = {"type": "Text", "properties": {"text:ios": "only ios"}}
        # On android the ios variant is dropped; the unsuffixed/required check
        # should not fire for a common optional property like text.
        self.assertEqual(_errors(_validate(doc, platform="android")), [])

    def test_linux_variant_is_known(self):
        # text:linux is a known platform suffix: no unknown-suffix issue on any target, and on
        # linux it is the text.
        doc = {"type": "Text", "properties": {"text": "x", "text:linux": "gtk"}}
        self.assertEqual(_validate(doc, platform="ios"), [])
        self.assertEqual(_validate(doc, platform="linux"), [])
        self.assertEqual(_validate(doc), [])

    def test_windows_variant_is_known(self):
        # text:windows is a known platform suffix: no unknown-suffix issue on any target, and on
        # windows it is the text.
        doc = {"type": "Text", "properties": {"text": "x", "text:windows": "winui"}}
        self.assertEqual(_validate(doc, platform="ios"), [])
        self.assertEqual(_validate(doc, platform="windows"), [])
        self.assertEqual(_validate(doc), [])

    def test_umbrella_suffix_applies_to_member_platform(self):
        # weight:android applies to androidtv via the android umbrella.
        doc = {"type": "Text", "properties": {"text": "x", "weight:android": 1}}
        self.assertEqual(_validate(doc, platform="androidtv"), [])

    def test_target_type_variant_is_used_whatever_key_order(self):
        a = {"type:macos": "Button", "type:ios": "Text", "properties": {"title": "Go"}}
        b = {"type:ios": "Text", "type:macos": "Button", "properties": {"title": "Go"}}
        self.assertEqual(_validate(a, platform="macos"), [], _msg(_validate(a, platform="macos")))
        self.assertEqual(_validate(b, platform="macos"), [], _msg(_validate(b, platform="macos")))
        # On iOS the element is a Text, which has no 'title'.
        for doc in (a, b):
            warns = _warnings(_validate(doc, platform="ios"))
            self.assertEqual(len(warns), 1, _msg(warns))
            self.assertIn("'title' is not a known property for Text", str(warns[0]))

    def test_exact_suffix_beats_umbrella_beats_plain(self):
        doc = {"type": "Text", "type:apple": "Image", "type:macos": "Button",
               "properties": {"title": "Go"}}
        self.assertEqual(_validate(doc, platform="macos"), [], _msg(_validate(doc, platform="macos")))
        warns = _warnings(_validate(doc, platform="ios"))
        self.assertEqual(len(warns), 1, _msg(warns))
        self.assertIn("for Image", str(warns[0]))
        warns = _warnings(_validate(doc, platform="android"))
        self.assertEqual(len(warns), 1, _msg(warns))
        self.assertIn("for Text", str(warns[0]))

    def test_winning_properties_variant_pairs_with_winning_type(self):
        doc = {"type": "Text", "type:macos": "Button",
               "properties": {"text": "x"}, "properties:macos": {"title": "Go"}}
        self.assertEqual(_validate(doc, platform="macos"), [], _msg(_validate(doc, platform="macos")))
        self.assertEqual(_validate(doc, platform="ios"), [], _msg(_validate(doc, platform="ios")))

    def test_no_type_for_target_is_error(self):
        errs = _errors(_validate({"type:ios": "Text"}, platform="macos"))
        self.assertEqual(len(errs), 1, _msg(errs))
        self.assertIn("no 'type' variant applies to target platform 'macos'", str(errs[0]))

    def test_child_typed_only_for_other_platforms_is_skipped(self):
        # The runtime leaves such a child out, so deployed elsewhere it is not checked: not even
        # its properties or its id, which may repeat a shown element's.
        doc = {"type": "VStack", "children": [
            {"type": "Text", "id": 7, "properties": {"text": "x"}},
            {"type:apple": "Button", "id": 7, "properties": {"titel": "Go"}},
        ]}
        self.assertEqual(_validate(doc, platform="linux"), [], _msg(_validate(doc, platform="linux")))
        self.assertEqual(_validate(doc, platform="android"), [], _msg(_validate(doc, platform="android")))
        # On the platform it is typed for, it is checked as usual.
        found = _validate(doc, platform="macos")
        self.assertTrue(any("titel" in str(i) for i in found), _msg(found))
        self.assertTrue(any("7" in str(i) for i in _errors(found)), _msg(found))

    def test_other_platform_children_variant_is_skipped(self):
        doc = {"type": "VStack", "children": [{"type": "Text", "id": 6}],
               "children:ios": [{"type": "Nope", "id": 6}]}
        self.assertEqual(_validate(doc, platform="macos"), [], _msg(_validate(doc, platform="macos")))
        self.assertTrue(_errors(_validate(doc, platform="ios")))


class CliTests(unittest.TestCase):
    def _run(self, *args):
        return subprocess.run(
            [sys.executable, str(_VALIDATOR), *args],
            capture_output=True, text=True,
        )

    def _write(self, dirpath: Path, name: str, doc: dict) -> Path:
        p = dirpath / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(json.dumps(doc))
        return p

    def test_valid_file_exits_zero(self):
        with tempfile.TemporaryDirectory() as d:
            f = self._write(Path(d), "ok.json", {"type": "Text", "properties": {"text": "x"}})
            r = self._run(str(f))
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            self.assertIn("All files valid", r.stdout)

    def test_unknown_platform_errors(self):
        with tempfile.TemporaryDirectory() as d:
            f = self._write(Path(d), "ok.json", {"type": "Text", "properties": {"text": "x"}})
            r = self._run("--platform", "bogus", str(f))
            self.assertEqual(r.returncode, 2)
            self.assertIn("unknown platform", (r.stdout + r.stderr).lower())

    def test_strict_elevates_warnings(self):
        with tempfile.TemporaryDirectory() as d:
            # base android-only weight -> warning in cross-platform mode
            f = self._write(Path(d), "w.json", {"type": "Text", "properties": {"text": "x", "weight": 1}})
            normal = self._run(str(f))
            strict = self._run("--strict", str(f))
            self.assertEqual(normal.returncode, 2)   # warnings only
            self.assertEqual(strict.returncode, 1)   # elevated to failure

    def test_recursive_descends_into_subdirs(self):
        with tempfile.TemporaryDirectory() as d:
            self._write(Path(d), "sub/nested.json", {"type": "Text", "properties": {"text": "x"}})
            # Non-recursive: top-level glob finds nothing.
            flat = self._run(str(d))
            self.assertIn("No *.json files", flat.stdout + flat.stderr)
            # Recursive: the nested file is found and validated.
            rec = self._run("-r", str(d))
            self.assertEqual(rec.returncode, 0, rec.stdout + rec.stderr)
            self.assertIn("All files valid", rec.stdout)

    def test_invalid_json_file_exits_one(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / "bad.json"
            p.write_text("{ not valid ")
            r = self._run(str(p))
            self.assertEqual(r.returncode, 1)

    def test_a_file_that_cannot_be_checked_is_an_error_and_the_run_goes_on(self):
        # Each used to end a folder run: RecursionError and UnicodeDecodeError went uncaught, and
        # a named pipe called *.json blocked the open for good.
        import os
        with tempfile.TemporaryDirectory() as d:
            folder = Path(d)
            depth = 100000
            (folder / "a-deep.json").write_text('{"type": "VStack", "children": [' * depth + "]}" * depth)
            (folder / "b-latin1.json").write_bytes('{"type": "Text", "properties": {"text": "caf\u00e9"}}'.encode("latin-1"))
            os.mkfifo(folder / "c-pipe.json")
            self._write(folder, "d-ok.json", {"type": "Text", "properties": {"text": "x"}})
            r = subprocess.run([sys.executable, str(_VALIDATOR), str(folder)],
                               capture_output=True, text=True, timeout=60)
            output = r.stdout + r.stderr
            self.assertEqual(r.returncode, 1, output)
            self.assertNotIn("Traceback", output)
            self.assertIn("a-deep.json: nested too deeply to check", output)
            self.assertIn("b-latin1.json: not UTF-8 text", output)
            self.assertIn("c-pipe.json: not a regular file", output)
            self.assertIn("[OK] " + str(folder / "d-ok.json"), output, "the files after them are still checked")


class MenuBarCliTests(unittest.TestCase):
    """A top-level JSON array is validated as MainMenu.json menu-bar JSON."""

    def _run(self, *args):
        return subprocess.run(
            [sys.executable, str(_VALIDATOR), *args],
            capture_output=True, text=True,
        )

    def _write(self, dirpath: Path, doc) -> Path:
        p = dirpath / "MainMenu.json"
        p.write_text(json.dumps(doc))
        return p

    def test_command_menu_autopopulate_valid(self):
        with tempfile.TemporaryDirectory() as d:
            f = self._write(Path(d), [
                {"type": "CommandMenu", "properties": {"name": "Commands", "autoPopulate": True}},
            ])
            r = self._run(str(f))
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_command_group_replacing_region_delete_valid(self):
        # Deletion is a CommandGroup "replacing" a region with no children.
        with tempfile.TemporaryDirectory() as d:
            f = self._write(Path(d), [
                {"type": "CommandGroup",
                 "properties": {"placement": "replacing", "placementTarget": "newItem"}},
            ])
            r = self._run(str(f))
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_command_group_replacing_single_item_valid(self):
        # placementTarget may be an individual item id (surgical, e.g. delete only New).
        with tempfile.TemporaryDirectory() as d:
            f = self._write(Path(d), [
                {"type": "CommandGroup",
                 "properties": {"placement": "replacing", "placementTarget": "new"}},
            ])
            r = self._run(str(f))
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_command_group_replacing_menu_title_valid(self):
        # placementTarget may be a top-level menu title (e.g. delete the Format menu).
        with tempfile.TemporaryDirectory() as d:
            f = self._write(Path(d), [
                {"type": "CommandGroup",
                 "properties": {"placement": "replacing", "placementTarget": "Format"}},
            ])
            r = self._run(str(f))
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_command_group_with_button_child_valid(self):
        with tempfile.TemporaryDirectory() as d:
            f = self._write(Path(d), [
                {"type": "CommandGroup",
                 "properties": {"placement": "after", "placementTarget": "newItem"},
                 "children": [
                     {"type": "Button", "properties": {"title": "Import…", "actionID": "file.import"}},
                     {"type": "Divider"},
                 ]},
            ])
            r = self._run(str(f))
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_retired_remove_types_now_invalid(self):
        # RemoveItem / RemoveMenu were retired in favour of CommandGroup replacing.
        for retired in ("RemoveItem", "RemoveMenu"):
            with tempfile.TemporaryDirectory() as d:
                f = self._write(Path(d), [{"type": retired, "properties": {"name": "Format"}}])
                r = self._run(str(f))
                self.assertEqual(r.returncode, 1, f"{retired} should be rejected")
                self.assertIn("not valid at the top level", (r.stdout + r.stderr))

    def test_view_type_at_top_level_errors(self):
        with tempfile.TemporaryDirectory() as d:
            f = self._write(Path(d), [{"type": "VStack", "properties": {}}])
            r = self._run(str(f))
            self.assertEqual(r.returncode, 1)
            self.assertIn("not valid at the top level", (r.stdout + r.stderr))


class AddOnSchemaDirTests(unittest.TestCase):
    """--schema-dir / SchemaLoader extra dirs: add-on element schemas extend the
    built-in set without being baked into core's schemas/."""

    @staticmethod
    def _write_addon_schema(dir_path: Path, type_name: str):
        (dir_path / f"{type_name}.json").write_text(json.dumps({
            "type": type_name,
            "inheritsViewProperties": True,
            "topLevelKeys": [],
            "ownProperties": {"source": {"types": ["string"], "required": False}},
        }))

    def test_loader_merges_extra_dirs(self):
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            self._write_addon_schema(d, "MyAddOn")
            loader = SchemaLoader(_SCHEMAS, [d])
            self.assertIn("MyAddOn", loader.known_types())   # add-on type added
            self.assertIn("Button", loader.known_types())    # built-ins still present
            self.assertIsNotNone(loader.element_schema("MyAddOn"))

    def test_primary_dir_wins_on_collision(self):
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            # An add-on cannot shadow a built-in: the primary schema must win.
            (d / "Button.json").write_text(json.dumps(
                {"type": "Button", "ownProperties": {"bogus": {"types": ["string"]}}}))
            schema = SchemaLoader(_SCHEMAS, [d]).element_schema("Button")
            self.assertNotIn("bogus", schema.get("ownProperties", {}))

    def test_unknown_addon_type_errors_without_schema_dir(self):
        doc = {"type": "VStack", "children": [{"type": "MyAddOn", "properties": {"source": "x"}}]}
        issues = _validate(doc)
        self.assertTrue(any("unknown element type 'MyAddOn'" in str(i) for i in _errors(issues)))

    def test_addon_type_validates_with_extra_dir(self):
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            self._write_addon_schema(d, "MyAddOn")
            validator = ElementValidator(SchemaLoader(_SCHEMAS, [d]))
            doc = {"type": "VStack", "children": [{"type": "MyAddOn", "properties": {"source": "x"}}]}
            issues = validator.validate(doc, "test", set())
            self.assertEqual(_errors(issues), [], _msg(issues))

    def test_cli_schema_dir_flag(self):
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            schema_dir = d / "schemas"
            schema_dir.mkdir()
            self._write_addon_schema(schema_dir, "MyAddOn")
            doc = d / "doc.json"
            doc.write_text(json.dumps(
                {"type": "VStack", "children": [{"type": "MyAddOn", "properties": {"source": "x"}}]}))
            without = subprocess.run([sys.executable, str(_VALIDATOR), str(doc)],
                                     capture_output=True, text=True)
            self.assertEqual(without.returncode, 1, without.stdout + without.stderr)
            with_dir = subprocess.run(
                [sys.executable, str(_VALIDATOR), "--schema-dir", str(schema_dir), str(doc)],
                capture_output=True, text=True)
            self.assertEqual(with_dir.returncode, 0, with_dir.stdout + with_dir.stderr)


class AddOnAutoDiscoveryTests(unittest.TestCase):
    """Add-on element schemas are auto-discovered (no --schema-dir needed) from the
    reserved schemas/add-ons/ directory and from a sibling repo's Add-ons/*/Schemas."""

    def test_discovers_reserved_and_repo_dirs(self):
        from validate_actionui import discover_addon_schema_dirs
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            script_dir = root / "Tools" / "verifier"
            # 1. reserved dir next to the script: <script_dir>/schemas/add-ons/Foo/
            reserved_foo = script_dir / "schemas" / "add-ons" / "Foo"
            reserved_foo.mkdir(parents=True)
            (reserved_foo / "Foo.json").write_text("{}")
            # A packaged schemas/ folder is recognized by its View.json.
            (script_dir / "schemas" / "View.json").write_text("{}")
            # 2. in-repo sources: <repo>/Add-ons/Bar/Schemas/
            repo_bar = root / "Add-ons" / "Bar" / "Schemas"
            repo_bar.mkdir(parents=True)
            (repo_bar / "Bar.json").write_text("{}")
            found = {p.resolve() for p in discover_addon_schema_dirs(script_dir)}
            self.assertIn(reserved_foo.resolve(), found)
            self.assertIn(repo_bar.resolve(), found)

    def test_leftover_schemas_folder_without_view_json_is_not_a_packaged_copy(self):
        from validate_actionui import find_schemas_dir
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            script_dir = root / "Tools" / "verifier"
            (script_dir / "schemas").mkdir(parents=True)
            (script_dir / "schemas" / ".DS_Store").write_text("")
            self.assertEqual(find_schemas_dir(script_dir), root / "ActionUIVerifier" / "Schemas")

    def test_no_addon_dirs_returns_empty(self):
        from validate_actionui import discover_addon_schema_dirs
        with tempfile.TemporaryDirectory() as tmp:
            script_dir = Path(tmp) / "Tools" / "verifier"
            script_dir.mkdir(parents=True)
            self.assertEqual(discover_addon_schema_dirs(script_dir), [])

    def test_quicklook_addon_validates_in_repo_without_flag(self):
        # End-to-end: the real in-repo QuickLook add-on validates with no --schema-dir,
        # because the verifier auto-discovers <repo>/Add-ons/*/Schemas.
        repo_root = _HERE.parent.parent  # <repo>/Tools/verifier -> <repo>
        example = repo_root / "Add-ons" / "ActionUIQuickLook" / "Examples" / "QuickLook.json"
        if not example.exists():
            self.skipTest("ActionUIQuickLook add-on not present")
        r = subprocess.run([sys.executable, str(_VALIDATOR), str(example)],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)



class SchemaReferenceTests(unittest.TestCase):
    """$ref / definitions expansion at schema load (mirrors the Swift SchemaSet)."""

    def test_reference_is_replaced_and_merged_with_siblings(self):
        from verifier.schema_loader import expand_references
        schema = {
            "definitions": {"num": {"types": ["number"], "description": "a"}, "pair": {"a": {"$ref": "num"}}},
            "ownProperties": {"x": {"$ref": "num", "description": "b"}, "p": {"types": ["object"], "properties": {"$ref": "pair", "b": {"$ref": "num"}}}},
        }
        expanded = expand_references(schema, "T")
        self.assertNotIn("definitions", expanded)
        self.assertEqual(expanded["ownProperties"]["x"], {"types": ["number"], "description": "b"})
        self.assertEqual(set(expanded["ownProperties"]["p"]["properties"]), {"a", "b"})

    def test_unknown_self_and_malformed_references_fail(self):
        from verifier.schema_loader import expand_references, SchemaReferenceError
        for schema in ({"x": {"$ref": "missing"}},
                       {"definitions": {"loop": {"inner": {"$ref": "loop"}}}, "x": {"$ref": "loop"}},
                       {"x": {"$ref": 3}}):
            with self.assertRaises(SchemaReferenceError):
                expand_references(schema, "T")


class ChartSchemaTests(unittest.TestCase):
    """The Chart schema: initializer forms (argumentPatterns) and mark modifiers."""

    @staticmethod
    def _chart(marks, foreach=True):
        content = [{"type": "ForEach", "content": marks}] if foreach else marks
        return {"type": "Chart", "id": 1, "properties": {"chart": {"columns": ["day", {"name": "n", "type": "number"}], "content": content}}}

    def test_every_accepted_form_is_clean(self):
        day, n = {"label": "Day", "value": "$day"}, {"label": "N", "value": "$n"}
        marks = [
            {"type": "BarMark", "x": day, "yStart": 1, "yEnd": 2},
            {"type": "BarMark", "xStart": n, "xEnd": n, "y": day},
            {"type": "LineMark", "x": day, "y": n, "series": day},
            {"type": "PointMark", "x": 3, "y": n},
            {"type": "RuleMark", "x": 4, "yStart": n, "yEnd": n},
            {"type": "AreaMark", "x": day, "yStart": n, "yEnd": n, "series": day},
            {"type": "RectangleMark", "xStart": n, "xEnd": n, "yStart": n, "yEnd": n},
            {"type": "RectangleMark", "xStart": 1, "yEnd": 2},
            {"type": "SectorMark", "angle": n, "innerRadius": {"ratio": 0.6}, "angularInset": 1.5},
            {"type": "Plot", "opacity": 0.5, "content": [{"type": "PointMark", "x": day, "y": n}]},
        ]
        self.assertEqual([(i.path, i.message) for i in _validate(self._chart(marks))], [])

    def test_a_top_level_plot_may_hold_a_foreach_of_plots(self):
        day, n = {"label": "Day", "value": "$day"}, {"label": "N", "value": "$n"}
        plot = {"type": "Plot", "foregroundStyle": "red", "content": [
            {"type": "ForEach", "content": [{"type": "Plot", "content": [{"type": "LineMark", "x": day, "y": n}]}]},
            {"type": "RuleMark", "y": n},
        ]}
        self.assertEqual([(i.path, i.message) for i in _validate(self._chart([plot], foreach=False))], [])

    def test_foreach_data_and_style_scales_are_checked(self):
        day, n = {"label": "Day", "value": "$day"}, {"label": "N", "value": "$n"}
        good = {"type": "Chart", "id": 1, "properties": {"chart": {
            "content": [{"type": "ForEach", "columns": ["day", {"name": "n", "type": "number"}], "data": [["Mon", 3]],
                         "content": [{"type": "PointMark", "x": day, "y": n, "symbol": {"by": day}}]}],
            "chartForegroundStyleScale": {"domain": ["A"], "range": {"gradient": ["blue", "red"]}},
            "chartSymbolScale": {"domain": ["Mon"], "range": ["square"]},
            "chartLineStyleScale": {"range": [{"lineWidth": 2}]},
            "chartSymbolSizeScale": {"domain": [0, 10], "range": [10, 100]},
        }}}
        self.assertEqual([(i.path, i.message) for i in _validate(good)], [])
        bad = {"type": "Chart", "id": 1, "properties": {"chart": {
            "content": [{"type": "ForEach", "data": [1], "content": []}],
            "chartSymbolScale": {"range": ["hexagon"]},
            "chartSymbolSizeScale": {"range": ["big"]},
        }}}
        found = [f"{i.path}: {i.message}" for i in _validate(bad)]
        self.assertEqual(len(found), 3, found)
        self.assertTrue(any("content[0].data[0]: expected array, got integer" in f for f in found))
        self.assertTrue(any("chartSymbolScale.range[0]: 'hexagon' is not a known value" in f for f in found))
        self.assertTrue(any("chartSymbolSizeScale.range[0]: expected number, got string" in f for f in found))

    def test_axis_marks_are_checked(self):
        good = {"type": "Chart", "id": 1, "properties": {"chart": {
            "chartXAxis": [{"type": "AxisMarks", "values": {"stride": {"by": "month", "count": 2}}, "content": [
                {"type": "AxisGridLine", "stroke": {"lineWidth": 0.5}},
                {"type": "AxisTick", "length": "label"},
                {"type": "AxisValueLabel", "format": {"dateTime": {"month": "abbreviated"}}, "font": "caption", "offset": {"y": 2}},
            ]}],
            "chartYAxis": [{"type": "AxisMarks", "position": "leading", "values": [0, 50], "format": "percent", "fractionLength": 1}],
        }}}
        self.assertEqual([(i.path, i.message) for i in _validate(good)], [])
        bad = {"type": "Chart", "id": 1, "properties": {"chart": {
            "chartXAxis": [{"type": "AxisMarks", "position": "middle", "content": [{"type": "AxisLabel"}, {"type": "AxisTick", "centered": "yes"}]}],
            "chartYAxis": "shown",
        }}}
        found = [f"{i.path}: {i.message}" for i in _validate(bad)]
        self.assertEqual(len(found), 4, found)
        self.assertTrue(any("chartXAxis[0].position: 'middle' is not a known value" in f for f in found))
        self.assertTrue(any("'AxisLabel' is not a known type" in f for f in found))
        self.assertTrue(any("content[1].centered: expected boolean, got string" in f for f in found))
        self.assertTrue(any("chartYAxis: 'shown' is not a known value" in f for f in found))

    def test_selection_keys_are_checked(self):
        rule = {"type": "RuleMark", "x": {"label": "Selected", "value": "$selection"}}
        good = {"type": "Chart", "id": 1, "properties": {"selectionActionTiming": "continuous", "valueChangeActionID": "picked", "chart": {
            "columns": ["day", {"name": "n", "type": "number"}],
            "content": [{"type": "ForEach", "content": [{"type": "BarMark", "x": {"label": "Day", "value": "$day"}, "y": {"label": "N", "value": "$n"}}]}, rule],
            "chartXSelection": "value", "chartYSelection": "range", "chartAngleSelection": "value",
        }}}
        self.assertEqual([(i.path, i.message) for i in _validate(good)], [])
        bad = {"type": "Chart", "id": 1, "properties": {"selectionActionTiming": "often", "chart": {
            "chartXSelection": "hover", "chartAngleSelection": "range",
        }}}
        found = [f"{i.path}: {i.message}" for i in _validate(bad)]
        self.assertEqual(len(found), 3, found)
        self.assertTrue(any("selectionActionTiming: 'often' is not a known value" in f for f in found))
        self.assertTrue(any("chartXSelection: 'hover' is not a known value" in f for f in found))
        self.assertTrue(any("chartAngleSelection: 'range' is not a known value" in f for f in found))

    def test_scroll_keys_are_checked(self):
        good = {"type": "Chart", "id": 1, "properties": {"chart": {
            "chartScrollableAxes": ["horizontal", "vertical"], "chartXVisibleDomain": {"length": 30},
            "chartScrollPosition": {"initialX": "2026-09-01", "initialY": 5},
        }}}
        self.assertEqual([(i.path, i.message) for i in _validate(good)], [])
        bad = {"type": "Chart", "id": 1, "properties": {"chart": {
            "chartScrollableAxes": "sideways", "chartXVisibleDomain": {"length": "30"}, "chartYVisibleDomain": {},
            "chartScrollPosition": {"initialX": True},
        }}}
        found = [f"{i.path}: {i.message}" for i in _validate(bad)]
        self.assertEqual(len(found), 4, found)
        self.assertTrue(any("chartScrollableAxes: 'sideways' is not a known value" in f for f in found))
        self.assertTrue(any("chartXVisibleDomain.length: expected number, got string" in f for f in found))
        self.assertTrue(any("chartYVisibleDomain.length: required key 'length' is missing" in f for f in found))
        self.assertTrue(any("chartScrollPosition.initialX: expected string or number, got boolean" in f for f in found))

    def test_annotation_elements_are_checked_as_template_rows(self):
        day, n = {"label": "Day", "value": "$day"}, {"label": "N", "value": "$n"}
        good = self._chart([{"type": "BarMark", "x": day, "y": n, "annotation": {
            "position": "top", "alignment": "leading", "spacing": 2, "overflowResolution": {"x": "fit", "y": {"fit": "plot"}},
            "content": {"type": "VStack", "children": [{"type": "Text", "properties": {"text": "$n", "hidden": "$3"}}]},
        }}])
        self.assertEqual([(i.path, i.message) for i in _validate(good)], [])
        # The annotation's ids are its own: id 1 is the chart's too, and is not reported.
        bad = self._chart([
            {"type": "BarMark", "x": day, "y": n, "annotation": {
                "position": "above", "overflowResolution": {"x": "clip"},
                "content": {"type": "Text", "id": 1, "properties": {"text": 3, "colour": "red"}},
            }},
            {"type": "PointMark", "x": day, "y": n, "annotation": {"spacing": 2}},
            {"type": "RuleMark", "y": n, "annotation": {"content": {"type": "Toggle", "properties": {"isOn": "yes"}}}},
        ])
        found = [f"{i.path}: {i.message}" for i in _validate(bad)]
        self.assertEqual(len(found), 6, found)
        self.assertTrue(any("annotation.position: 'above' is not a known value" in f for f in found))
        self.assertTrue(any("annotation.overflowResolution.x: value type 'string'" in f for f in found))
        self.assertTrue(any("annotation.content.properties.text: expected string, got integer" in f for f in found))
        self.assertTrue(any("annotation.content.properties.colour: 'colour' is not a known property" in f for f in found))
        self.assertTrue(any("annotation.content: required key 'content' is missing" in f for f in found))
        self.assertTrue(any("'isOn' of a Toggle in a template must be a single column reference" in f for f in found))
        # A Chart anywhere inside: ActionUI drops the annotation.
        nested = self._chart([{"type": "BarMark", "x": day, "y": n, "annotation": {
            "content": {"type": "VStack", "children": [{"type": "Chart"}]},
        }}])
        self.assertEqual([(i.severity, i.path, i.message) for i in _validate(nested)], [(
            "error", "test: properties.chart.content[0].content[0].annotation.content",
            "'Chart' is not allowed inside this element; ActionUI drops the element when it loads",
        )])

    def test_a_sector_angle_of_another_type_is_reported(self):
        angle = {"label": "Day", "value": "$day", "type": "date", "unit": "day"}
        messages = [i.message for i in _validate(self._chart([{"type": "SectorMark", "angle": angle}]))]
        self.assertEqual(len(messages), 2)
        self.assertTrue(any("'date' is not a known value; expected one of: ['number', 'integer']" in m for m in messages))
        self.assertTrue(any("unexpected key 'unit'" in m for m in messages))

    def test_arguments_that_match_no_initializer_error_with_the_accepted_forms(self):
        issues = _errors(_validate(self._chart([{"type": "RuleMark", "x": 4, "y": 2}], foreach=False)))
        self.assertEqual(len(issues), 1)
        self.assertIn("RuleMark arguments match no initializer (plottable values [], points ['x', 'y'])", issues[0].message)
        self.assertIn("accepted: (x point +) yStart + yEnd |", issues[0].message)

    def test_an_argument_the_mark_lacks_still_counts(self):
        # The element reads every argument key on every mark, so a PointMark's series drops it.
        a, b = {"label": "A", "value": 1}, {"label": "B", "value": 2}
        issues = _errors(_validate(self._chart([{"type": "PointMark", "x": a, "y": b, "series": a},
                                                {"type": "LineMark", "x:foo": a, "y": b}])))
        self.assertEqual(len(issues), 2)
        self.assertIn("PointMark arguments match no initializer (plottable values ['series', 'x', 'y'], points [])", issues[0].message)
        self.assertIn("LineMark arguments match no initializer (plottable values ['y'], points [])", issues[1].message)

    def test_a_boolean_is_not_a_point(self):
        day = {"label": "Day", "value": "$day"}
        issues = _errors(_validate(self._chart([{"type": "PointMark", "x": day, "y": True}])))
        self.assertEqual([(i.path, i.message) for i in issues],
                         [("test: properties.chart.content[0].content[0].y", "value type 'boolean' (value: True) does not match any allowed form")])

    def test_modifier_values_are_checked(self):
        day, n = {"label": "Day", "value": "$day"}, {"label": "N", "value": "$n"}
        mark = {"type": "LineMark", "x": day, "y": n, "interpolationMethod": "wiggly", "lineStyle": {"lineWidth": "thick"},
                "foregroundStyle": {"by": {"label": "P"}}, "accessibilityHidden": "no"}
        paths = sorted(i.path.split(".")[-1] for i in _validate(self._chart([mark])))
        self.assertEqual(paths, ["accessibilityHidden", "interpolationMethod", "lineWidth", "value"])


class AdaptiveViewTests(unittest.TestCase):
    """AdaptiveView's layouts: objects that hold an element, of which one is shown at a time."""

    def _adaptive(self, *layouts):
        return {"type": "AdaptiveView", "id": 1, "layouts": list(layouts)}

    def _found(self, node):
        return sorted(f"{i.severity} {i.path}: {i.message}" for i in _validate(node))

    def test_one_id_in_two_layouts_is_one_element(self):
        wide = {"name": "wide", "when": [{"minWidth": 480, "orientation": "landscape"}, {"minWidth": 600}],
                "content": {"type": "LazyHStack", "id": 10}}
        self.assertEqual(self._found(self._adaptive(
            wide, {"name": "narrow", "content": {"type": "LazyVStack", "id": 10}})), [])
        # Not when both have a value, of different kinds, and not twice in one layout or outside the layouts.
        text = {"name": "wide", "when": {"minWidth": 480}, "content": {"type": "Text", "id": 10}}
        found = self._found(self._adaptive(text, {"name": "narrow", "content": {"type": "Toggle", "id": 10}}))
        self.assertEqual(len(found), 1)
        self.assertIn("layouts[1].content: id 10 is a Toggle here and a Text in another layout", found[0])
        twice = {"type": "HStack", "children": [{"type": "Text", "id": 10}, {"type": "Text", "id": 10}]}
        self.assertIn("duplicate 'id' 10", "".join(self._found(self._adaptive({"name": "a", "content": twice}))))
        outside = {"type": "Text", "id": 10}
        for children in ([outside, self._adaptive(text)], [self._adaptive(text), outside]):
            self.assertEqual(len(_errors(_validate({"type": "VStack", "children": children}))), 1)

    def test_layouts_are_checked(self):
        self.assertEqual(self._found({"type": "AdaptiveView"}), ["error test: required key 'layouts' is missing"])
        self.assertEqual(self._found(self._adaptive()), ["error test: layouts: must be an array of at least one layout"])
        self.assertEqual(self._found(self._adaptive(
            {"name": "a", "content": {"type": "EmptyView"}},
            {"name": "a", "when": {"minWidth": "600", "width": 3}, "content": {"type": "EmptyView"}},
            {"when": [{"orientation": "sideways"}, 7]},
        )), [
            "error test: layouts[1].name: duplicate layout name 'a'",
            "error test: layouts[1].when.minWidth: expected number, got string",
            "error test: layouts[2].content: required key 'content' is missing",
            "error test: layouts[2].name: required key 'name' is missing",
            "error test: layouts[2].when[1]: expected object, got integer",
            "warning test: layouts[0]: a layout without 'when' is for every size: the layouts after it are never shown",
            "warning test: layouts[1].when.width: unexpected key 'width' inside object",
            "warning test: layouts[2].when[0].orientation: 'sideways' is not a known value; expected one of: ['landscape', 'portrait']",
        ])

    def test_in_a_template_it_shows_nothing(self):
        issues = self._found({"type": "List", "template": {
            "type": "AdaptiveView", "layouts": [{"name": "a", "content": {"type": "EmptyView"}}]}})
        self.assertEqual(issues, ["warning test: template: AdaptiveView shows nothing in a template"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
