#!/usr/bin/env python3
"""Windows build and test driver for ActionUI, used by .github/workflows/windows.yml and runnable
by hand on a Windows machine with the Swift toolchain installed.

Usage:
  python Scripts/ci-windows.py core [--results DIR]
      Builds the portable core (ACTIONUI_CORE_ONLY=1 selects that package) with its tests, then
      runs the tests, in its own build folder (.build/ci-windows-core) so a full build's folder is
      left alone. Writes each step's log, summary.md and summary.json into DIR (default:
      .build/ci-windows-results). On GitHub Actions the summary is also added to the job summary.
  python Scripts/ci-windows.py shim [--results DIR] [--install-runtime]
      Builds the WinUI shim (ActionUIWinUI/Shim) for this machine's architecture: downloads the
      pinned Windows App SDK and C++/WinRT NuGet packages, generates the C++/WinRT projection,
      compiles ActionUIWinUIShim.dll with MSVC, then builds and runs the C smoke test, which
      renders a window's content into DIR/shim-smoke.png. Everything goes to .build/winui-shim.
      --install-runtime first installs the Windows App SDK runtime from the package's MSIX files
      for the current user (the smoke test needs it; CI machines do not have it).
  python Scripts/ci-windows.py winui [--results DIR] [--install-runtime] [--quick] [--part PART] [--mcp-package] [--actionui-package]
      What shim does, then builds the Swift package for Windows (windowsPackage in Package.swift)
      with the shim's import library on the linker path, in .build/ci-windows-winui, runs its
      smoke test ActionUIWinUISmoke, which renders DIR/swift-smoke.png, and renders each test file
      in ActionUIWinUI/Apps/Preview/TestFiles with ActionUIWinUIPreview into
      DIR/preview-<name>.png, printing where each element was placed. It also builds ActionUI.dll's
      package (ActionUIWinUI/Library) in .build/ci-windows-library, runs the C, C++ and language
      binding checks against the DLL, and renders each test file in ActionUIWinUI/Apps/Preview/TestFiles/AddOns
      with ActionUIWinUIAddOnPreview (the add-ons the DLL links) into DIR/add-on-preview-<name>.png.
      It makes the demo's folder, which runs without the Swift toolchain, and runs the demo from it:
      .build/ci-windows-package/actionui-demo-windows-<arch>/ and its .zip.
      --quick builds the same, runs the smoke tests and the MCP server's tests, and makes the library
      package, without the previews, the demo, and the language and app checks: for trying a change, not a check.
      --mcp-package also builds the MCP server for release and makes its package once its tests
      passed: .build/ci-windows-package/actionui-mcp-<version>-windows-<arch>/ and its .zip.
      --actionui-package also builds the demo, the viewer and the verifier for release and makes the ActionUI
      package for users: .build/ci-windows-package/actionui-<version>-windows-<arch>/ and its .zip.
      Each package carries its installer (ActionUIWinUI/Install) and is installed and uninstalled once made.
      --part previews|apps|hosts runs one of three parts of the checks after the shared builds (the shim and the
      Swift package), so they can run on three machines at once (the Windows workflow): previews renders the test
      files (and checks what less-trusted content reaches); apps checks the viewer, the demo and the MCP server;
      hosts builds ActionUI.dll and runs what loads it (the C, C++, Python, Node.js and Rust checks, the add-on
      previews). The default, all, runs the three.

The shim's objects and precompiled header (ShimPrecompiled.h) are kept in the work folder between runs:
a run compiles the sources whose text, local includes or shared headers changed (by content).

Exit status: 0 passed, 1 a step failed or a tool is missing, 2 bad arguments.
"""

import argparse
import ctypes
import datetime
import functools
import hashlib
import http.client
import http.server
import json
import os
import platform
import queue
import re
import shutil
import stat
import subprocess
import sys
import tarfile
import threading
import time
import urllib.error
import urllib.request
import uuid
import zipfile
from pathlib import Path

REPO_DIR = Path(__file__).resolve().parent.parent
STEP_TIMEOUT_SECONDS = 45 * 60
ANSI_ESCAPE = re.compile(r"\x1b\[[0-9;]*m")

SHIM_DIR = REPO_DIR / "ActionUIWinUI" / "Shim"
SHIM_WORK = REPO_DIR / ".build" / "winui-shim"
# The NuGet packages the shim is built from. WinUI 2.7.0 refers to WebView2's metadata, at the
# version its own package depends on.
WINUI_PACKAGES = {
    "microsoft.windows.cppwinrt": "3.0.260818.1",
    "microsoft.windowsappsdk.foundation": "2.7.0",
    "microsoft.windowsappsdk.interactiveexperiences": "2.7.0",
    "microsoft.windowsappsdk.dwrite": "2.7.0",
    "microsoft.windowsappsdk.winui": "2.7.0",
    "microsoft.windowsappsdk.runtime": "2.7.0",
    "microsoft.web.webview2": "1.0.3719.77",
}
# The SHA-256 of each package's archive, by "<id>.<version>". An archive is used only when it matches,
# so a new version needs its value here. Values from nuget.org's downloads; each archive's SHA-512 matched
# the one nuget.org's catalog recorded when the package was published.
WINUI_PACKAGE_SHA256 = {
    "microsoft.windows.cppwinrt.3.0.260818.1": "a8993608ae9263a8288e1a1d9ee2684a5632f4acc59e1e89ddd86b3b889a7367",
    "microsoft.windowsappsdk.foundation.2.7.0": "4131660bda7476eef751ce134c9847b5a79e4051809bffbf9dd171f4246afdf8",
    "microsoft.windowsappsdk.interactiveexperiences.2.7.0": "5df51fd9e30a6093f737698ae8ad4e8d62d87f7081b00aa6a4ea0b893f03e1c2",
    "microsoft.windowsappsdk.dwrite.2.7.0": "d9ea79e67c2379d100a51a8ea681d1fb21af211c1a6676fd60ecf7795ac46a44",
    "microsoft.windowsappsdk.winui.2.7.0": "027ecdc0c51a2d31fd25985616ef2e9438f02ee3e7b6e72fd0601ddb119688b4",
    "microsoft.windowsappsdk.runtime.2.7.0": "326b47f40f051e767bfc83ce99c753c758bbba75a25f0a4febab8cd9ea8b5152",
    "microsoft.web.webview2.1.0.3719.77": "2f6be3a10a1a8d6d1fde986af4131dab344f8181fffe75590824e0f4b037ed73",
}
# WebView2's WinRT component, beside the programs (a WebView's browser cannot start without it).
WEBVIEW2_CORE = "Microsoft.Web.WebView2.Core.dll"
# Installed in this order: the framework package first, the others depend on it.
WINUI_RUNTIME_MSIX = [
    "Microsoft.WindowsAppRuntime.2.msix",
    "Microsoft.WindowsAppRuntime.Main.2.msix",
    "Microsoft.WindowsAppRuntime.Singleton.2.msix",
    "Microsoft.WindowsAppRuntime.DDLM.2.msix",
]
SMOKE_TIMEOUT_SECONDS = 180
# WinHTTP's text for ERROR_WINHTTP_NAME_NOT_RESOLVED, as ActionUI logs a remote load that failed on it. A preview
# that loads a test file from GitHub fails on it when the network's DNS does not answer for a moment (seen on the
# VMware NAT's resolver); such a preview runs once more after NAME_RETRY_SECONDS (render_previews). No test
# expects this error.
NAME_NOT_RESOLVED = "The server name or address could not be resolved"
NAME_RETRY_SECONDS = 15
# The longest a web check waits for the first sign of its page (--wait-for-state, --wait-for-log): the browser's first
# start in a run has taken from 6 s to over 20 s on the x64 runner (about 2 s on Arm64), and a run's first web check
# pays it. The waits end as soon as the page answers, and later waits in the same check are shorter, so a check stays
# within SMOKE_TIMEOUT_SECONDS.
WEB_WAIT_MS = "60000"
# Options for ActionUIWinUIPreview by test file name (ActionUIWinUI/Apps/Preview/TestFiles), beside
# the test file and the PNG: elements to operate with the actions they must fire, and a window size only
# where a check needs one (real mouse input at points, scrolling, an expected width or height, how many
# rows a lazy stack makes) or a popover kept in the window must fit; the others open at their content's
# own size, as an application's window opens, so the PNG shows what the content asks for on Windows.
# "{test_files_url}" in an option is the test files folder's file URL (an AsyncImage's file URLs);
# "{program_folder}" the folder the preview runs from (the app's resources, where ActionUIWinUI/Apps/Preview/Bundled
# is copied), and "{program_folder_upper}" the same in upper case; "{test_files_folder_json}" the test files
# folder's path as a JSON string's contents (backslashes doubled).
PREVIEW_OPTIONS = {
    # An element registered the way an add-on registers one (the preview's AddOnProbe) shows its text, and so does
    # one registered through the linked add-ons call (ActionUILinkedAddOns_register, defined by the preview); an
    # element type nothing registered shows the placeholder.
    "AddOns": [
               "--expect-automation", "3", "name", "add-on: registered",
               "--expect-automation", "5", "name", "add-on: linked",
               "--expect-log", "NoSuchAddOn is not available on Windows yet; showing a placeholder"],
    # An add-on's element that shows ActionUI's elements (RenderNode.showContent): it is as tall as its content, a text, then
    # the table that replaces it; and in the rows of a template each row has its own content (30 and 50 tall, and 4 between).
    "AddOnContents": ["420", "380", "--expect-height", "3", "40", "--set-value", "3", "1", "--wait", "--expect-height", "3", "150",
                      "--add-row", "5", "0", "--add-row", "5", "1", "--wait", "--expect-height", "5", "84",
                      "--forbid-log", "ContentProbe"],
    # Chart 16 is named by its marks' accessibilityLabel and accessibilityValue, read through UI Automation.
    "Charts": ["--expect-automation", "16", "name",
               "Swift, 42 projects; Kotlin, 31 projects; JavaScript, 27 projects; Rust, 12 projects"],
    "ChartTypes": [],
    "ChartAnnotations": [],
    # Selection with the real mouse (x64): a drag across the range chart (3; its range goes at the release),
    # then one across the hover chart (1; not taken, so its moves hover and the value stays under the
    # pointer), a pause for the settled action.
    "ChartSelection": ["660", "560", "--drag", "3", "40", "100", "200", "100",
                       "--drag", "1", "40", "100", "150", "100", "--delay", "500"],
    # Scrolling with the real wheel (x64): two notches over the dates (1; the pointer there also hovers its
    # value), three over the teams (2); the windows moved show in the PNG.
    "ChartScroll": ["600", "520", "--wheel", "1", "280", "100", "0", "2", "--wheel", "2", "280", "100", "0", "3",
                    "--delay", "500"],
    "Floors": [],
    "NestedFloors": [],
    "Images": [],
    # A PNG that declares 144 pixels per inch (Image 4) is half as wide as the same one that declares none (Image 3);
    # resizable, it takes its frame (5, 6). A Table's image cells: with no text, nothing (the first row); the
    # same picture by its path in the second.
    "ImageDensity": ["720", "400", "--add-row", "10", "Empty||||||",
                     "--add-row", "10", "144 dpi|Images/declares-144-dpi.png|folder|Images/declares-144-dpi.png|PreviewResource.png|PreviewAsset|Images/declares-144-dpi.png",
                     "--wait", "--expect-width", "3", "32", "--expect-width", "4", "16", "--expect-width", "5", "48",
                     "--forbid-log", "No Windows symbol for"],
    "Labels": [],
    "States": [],
    "Forms": [],
    "Pickers": [],
    # A menu with sections: headings and lines among the items, as macOS and Linux show them. Picker 2's menu is
    # opened (UI Automation's ExpandCollapse), so the PNG shows Popular, HTML, JSON, Other, XML, a line, YAML, with
    # JSON selected (a Picker's value comes from its host: set here); Picker 3 shows Gamma, after a line in its
    # options. No Picker error.
    "PickerSections": ["360", "360", "--set-value", "2", "json", "--set-value", "3", "c", "--toggle", "2", "--delay", "600",
                       "--forbid-log", "Picker: "],
    "Lists": ["--add-row", "3", "Apples", "--add-row", "3", "Bananas", "--add-row", "3", "Cherries"],
    "ListTemplates": ["--add-row", "3", "folder|Documents|12 items", "--add-row", "3", "photo|Pictures|3 items",
                      "--add-row", "3", "music.note|Music|0 items",
                      "--add-row", "10", "false|Milk", "--add-row", "10", "true|Eggs", "--add-row", "10", "false|Bread",
                      "--toggle", "11", "--expect-action", "item.toggled",
                      "--on-action", "item.toggled", "12", "The first row was toggled"],
    "ListCells": ["--add-row", "3", "Open", "--add-row", "3", "Rename", "--add-row", "3", "Delete",
                  "--add-row", "5", "star.fill", "--add-row", "5", "heart", "--add-row", "5", "folder",
                  "--invoke-row", "3", "1", "--expect-action", "row.pressed"],
    "TextEditors": ["--set-text", "8", "typed through UI Automation", "--expect-action", "typed.changed",
                    "--forbid-action", "wrapped.changed",
                    "--on-action", "typed.changed", "9", "The editor's text changed"],
    "DatePickers": ["--forbid-action", "day.changed", "--forbid-action", "time.changed",
                    "--forbid-action", "both.changed", "--forbid-action", "calendar.changed",
                    "--forbid-action", "outside.changed",
                    "--expect-automation", "2", "name", "Day", "--expect-automation", "4", "name", "Both",
                    "--expect-automation", "5", "name", "Calendar"],
    # Times in the system's zone (LocalTime's offset from Windows' zone data): on a machine in US Eastern time the PNG
    # shows 1:30 AM for both 05:30Z and 06:30Z on 2026-11-01 (before and after the clocks go back), 2:30 PM for
    # "14:30", and Jul 4, 6:00 PM for 22:00Z that day; in GMT they would read 5:30, 6:30 and 10:00 PM. Nothing fires.
    "DatePickerLocalTime": ["--forbid-action", "local.changed"],
    "Sliders": ["--set-text", "10", "0.75", "--expect-action", "moved.changed",
                "--on-action", "moved.changed", "12", "Moved through UI Automation",
                "--forbid-action", "plain.changed", "--forbid-action", "stepped.changed", "--forbid-action", "outside.changed"],
    # The bar or ring carries the element's name (the title): accessibility tools do not see its panel.
    "ProgressViews": ["--set-property", "7", "value", "0.8", "--expect-automation", "2", "name", "A known progress",
                      "--expect-automation", "6", "name", "Circular"],
    # The label carries the element's name (no group peer on WinUI): the label's text, a format's too.
    "Steppers": ["--expect-automation", "2", "name", "Quantity", "--expect-automation", "3", "name", "Rating: 2.5",
                 "--invoke-part", "6", "1", "--invoke-part", "6", "1", "--invoke-part", "6", "1",
                 "--expect-action", "count.changed", "--on-action", "count.changed", "7", "Stepped up three times"],
    "ContentUnavailable": [],
    "Gauges": ["--set-value", "7", "80"],
    # Number formats: each value as the locale writes it; text typed into the integer field sets the value from the
    # number it starts with; a value is shown rounded to the format.
    "FormattedFields": ["--set-text", "5", "77abc", "--expect-action", "integer.changed",
                        "--wait"],
    # Fields of several lines (axis vertical): their heights between lineLimit's fewest and most lines, a field
    # that grows with three typed lines, and a text with a line break that is no change (the TextBox keeps it as "\r").
    "VerticalFields": ["--set-text", "5", "one\rtwo\rthree", "--expect-action", "typed.changed",
                       "--forbid-action", "loaded.changed", "--wait"],
    "SecureFields": ["--expect-automation", "2", "name", "Password",
                     "--set-text", "4", "hunter2", "--expect-action", "typed.changed",
                     "--on-action", "typed.changed", "5", "The field's text changed",
                     "--forbid-action", "empty.changed", "--forbid-action", "filled.changed"],
    "FormSections": [],
    "FormColumns": [],
    # A Group's children are the Form's rows: their titles end at the Form's label column (seen in the PNG).
    "FormGroups": [],
    # A Section's and a Group's children are rows of the List, under the Section's header row, as in SwiftUI. The rows
    # are the VStack's selectable parts in order (an element row has no name to check): the header, Mercury, Venus,
    # Earth, then Mars, part 4, whose choice fires planet.chosen (with Mars's id, 8, seen in the log). The header row is
    # not chosen: Moons, part 6, the second List's header, fires nothing.
    "ListSections": ["--select-part", "1", "4", "--expect-action", "planet.chosen",
                     "--select-part", "1", "6", "--forbid-action", "header.chosen"],
    "Grids": [],
    # A long Text in a Grid wraps in its column (each cell's height measured at its column's width), so the Grid takes
    # the 328 points inside the window's padding, not the Text's unwrapped width.
    "GridWrap": ["360", "300", "--expect-width", "2", "328"],
    "TabViews": ["--select-part", "2", "2", "--expect-action", "tabs.changed",
                 "--on-action", "tabs.changed", "10", "Chose Advanced", "--set-value", "11", "1"],
    "LazyStacks": [],
    "NavigationStacks": ["--invoke", "4", "--wait", "--invoke-part", "1", "0", "--wait", "--invoke", "5",
                         "--set-path", "20", "30", "--select-part", "40", "1", "--expect-action", "places.chosen"],
    "StackTemplates": ["--add-row", "2", "star|Starred", "--add-row", "2", "heart|Liked", "--add-row", "2", "folder|Filed",
                       "--add-row", "6", "A", "--add-row", "6", "B", "--add-row", "6", "C",
                       "--add-row", "8", "Lazy one", "--add-row", "8", "Lazy two",
                       "--add-row", "10", "true|Wi-Fi", "--add-row", "10", "false|Bluetooth",
                       "--add-row", "13", "Sounds|true", "--add-row", "13", "Haptics|false",
                       "--add-row", "15", "A single ZStack layer",
                       "--toggle", "11", "--expect-action", "row.toggled"],
    "LazyRows": ["420", "440", "--add-rows", "4", "2000", "Row #|item #", "--add-rows", "10", "500", "#", "--wait",
                 "--scroll", "3", "0", "20000", "--scroll", "9", "4000", "0",
                 "--max-instances", "4", "200", "--max-instances", "10", "200"],
    "LazyLists": ["420", "440", "--add-rows", "2", "2000", "star|Row #", "--add-rows", "7", "1000", "Button #", "--wait",
                  "--scroll-row", "2", "1000", "--scroll-row", "7", "500", "--wait", "--invoke-row", "7", "500",
                  "--expect-action", "cell.pressed", "--on-action", "cell.pressed", "9", "Pressed row 500",
                  "--expect-row-name", "2", "1000", "star, Row 1001", "--expect-row-name", "2", "1900", "star, Row 1901",
                  "--expect-row-name", "7", "500", "Button 501",
                  "--max-instances", "2", "200"],
    "LazyGrids": ["420", "460", "--add-rows", "21", "2000", "Cell #", "--add-rows", "31", "300", "#", "--wait",
                  "--scroll", "20", "0", "5000", "--scroll", "30", "3000", "0",
                  "--max-instances", "21", "300", "--max-instances", "31", "150"],
    "DisclosureGroups": ["--add-row", "7", "Row one", "--add-row", "7", "Row two", "--toggle", "2",
                         "--expect-action", "details.toggled", "--on-action", "details.toggled", "9", "Details collapsed"],
    "Links": [],
    # Text's markdown as SwiftUI's Text shows it: inline styles (the PNG shows bold, italic, struck and monospaced
    # runs, and the hard break's two lines), its characters as the accessible name; a link and an autolink each
    # open through the trust policy (--no-launch: logged, nothing opened); the text property stays literal; a value
    # set over styled markdown turns it into plain text.
    "TextMarkdown": ["--no-launch", "--invoke-part", "3", "0", "--invoke-part", "3", "1",
                     "--expect-log", "element 3: opening https://github.com/abra-code/ActionUI",
                     "--expect-log", "element 3: opening https://example.com/docs",
                     "--expect-automation", "2", "name", "Bold, italic, gone and code",
                     "--expect-automation", "5", "name", "**Not markdown**: the text property is shown as written",
                     "--expect-automation", "6", "name", "No styles at all: plain text",
                     "--set-value", "7", "Plain now", "--expect-automation", "7", "name", "Plain now",
                     # The same characters as plain text: the PNG shows element 8 no longer bold.
                     "--set-value", "8", "Same text, bold until its value is set",
                     # One link however many styles its text has: part 1 is the second link, not the bold word.
                     "--invoke-part", "9", "1", "--expect-log", "element 9: opening https://example.com/two",
                     "--forbid-log", "opening https://example.com/one",
                     # Text 10, disabled: the PNG shows its link drawn as one (no option checks that it has no parts).
                     "--forbid-log", "Text: "],
    # The app's own links open whatever they name; links in JSON from a server or from a file outside the
    # app's resources open only web and mail addresses. --no-launch: nothing is opened.
    "LessTrustedLinks": ["--no-launch", "--delay", "4000",
                         "--invoke", "3", "--invoke", "4", "--invoke", "101", "--invoke", "102", "--invoke", "103",
                         "--invoke", "104", "--invoke", "105", "--invoke", "106", "--invoke", "107", "--invoke", "201",
                         "--invoke", "202",
                         # The address the policy judged (b.example), as Foundation writes it, not the text as written.
                         "--expect-log", "Link 105: opening https://a.example%5C@b.example/",
                         # A ShareLink's item with another scheme is asked as a link.
                         "--expect-log", "Not opening ms-settings:display from element 106 ",
                         "--expect-log", "Not opening \\\\server\\share\\report.txt from element 107 ",
                         "--expect-log", "Link 3: opening ms-settings:display",
                         "--expect-log", "Link 4: opening https://github.com/abra-code/ActionUI",
                         "--expect-log", "Not opening ms-settings:display from element 101 ",
                         "--expect-log", "Not opening file://server/share/report.txt from element 102 ",
                         "--expect-log", "Link 103: opening https://example.com/",
                         "--expect-log", "Link 104: opening mailto:someone@example.com",
                         "--expect-log", "Not opening ms-settings:display from element 201 ",
                         "--expect-log", "Link 202: opening https://example.com/"],
    "ColorPickers": ["--set-text", "2", "#2060FF",
                     "--expect-action", "color.picked", "--forbid-action", "color.renderer",
                     "--on-action", "color.picked", "8", "Picked"],
    "ControlGroups": ["--invoke", "4", "--expect-action", "group.italic"],
    "Canvases": [],
    "CanvasShading": [],
    "CanvasImages": [],
    "CanvasEffects": [],
    "ScrollReaders": ["--set-property", "4", "scrollTo", "230", "--wait"],
    # The window's Ctrl+W (actionui-mcp's close key); the key presses themselves are real input (x64).
    "CloseKey": ["--close-key", "W"],
    # The theme switched while running: shown light, then dark; what was painted from the theme (secondary text, a
    # shape's default fill, a semantic background, the accent, a gauge, a color swatch, a divider, a GroupBox's and a
    # grouped List's card, the window's background) is rendered in the dark theme.
    # The named colors (red, blue, blue at half) in each theme: SwiftUI's light and dark values (macOS 27.2).
    "ThemeSwitch": ["--theme", "light", "--delay", "500", "--expect-brush", "24", "foreground", "#FF383C",
                    "--expect-brush", "25", "foreground", "#0088FF", "--expect-brush", "31", "foreground", "#0088FF80",
                    "--theme", "dark", "--delay", "500", "--expect-brush", "24", "foreground", "#FF4245",
                    "--expect-brush", "25", "foreground", "#0091FF", "--expect-brush", "31", "foreground", "#0091FF80",
                    "--delay", "300"],
    # The animation modifier: rendered about 2 s after the changes (the delay, then the preview's settle), three 4-second animations part of the way.
    "Animations": ["--set-property", "2", "rotationEffect", "90", "--set-property", "3", "opacity", "0",
                   "--set-property", "4", "scaleEffect", "0.5", "--set-property", "5", "rotationEffect", "45",
                   "--set-property", "6", "rotationEffect", "45", "--set-property", "7", "opacity", "0.2",
                   "--set-property", "8", "cornerRadius", "30", "--delay", "1500"],
    # Colors with the animation modifier, rendered about 2 s after the changes: three 4-second ones half way.
    "AnimatedColors": ["--set-property", "2", "foregroundStyle", "blue", "--set-property", "3", "background", "blue",
                       "--set-property", "5", "foregroundStyle", "blue", "--set-property", "4", "foregroundStyle", "blue",
                       "--set-property", "6", "foregroundStyle", "blue", "--set-property", "7", "foregroundStyle", "secondary",
                       "--delay", "1500"],
    # A Text in a reader that shares a row (17) is laid out in the reader's width, on one line, not in its ideal one.
    # Reader 16 fires with its first size, and again when the Text beside it gets shorter.
    "GeometryReaders": ["--expect-height", "17", "19", "--wait-for-action", "reader.first", "3000",
                        "--set-property", "16", "sizeChangeActionID", "reader.again", "--set-value", "15", "In one:",
                        "--wait-for-action", "reader.again", "3000"],
    # The layout for each size is there as soon as WinUI has laid the window out, one inside another too (element 20,
    # in the wide layout of 1); what was typed in one layout shows in the other; a layout larger than its AdaptiveView
    # is centered on it (element 30: the PNG shows the middle of its content); one in a template shows nothing. A sheet of
    # an element that only the layout left has (12) closes with its action.
    "AdaptiveViews": ["--expect-automation", "10", "name", "Side by side", "--expect-automation", "21", "name", "Inner tall",
                      "--expect-height", "21", "19", "--add-row", "40", "never shown",
                      "--set-text", "11", "typed", "--delay", "300", "--expect-layout", "1", "300", "200", "narrow",
                      "--expect-automation", "10", "name", "One below the other",
                      "--expect-width", "1", "300",
                      "--delay", "300", "--expect-action", "layout.changed", "--set-state", "12", "sheetVisible", "true", "--delay", "800",
                      "--expect-layout", "1", "440", "120", "wide", "--expect-automation", "10", "name", "Side by side",
                      "--expect-automation", "22", "name", "Inner flat",
                      "--expect-layout", "1", "440", "200", "wide", "--expect-automation", "21", "name", "Inner tall",
                      "--delay", "800", "--expect-action", "sheet.gone",
                      "--on-action", "layout.changed", "2", "A layout was chosen",
                      "--expect-action", "wide.gone", "--expect-action", "narrow.gone",
                      "--expect-log", "An AdaptiveView in a template shows nothing"],
    # The test files folder as the app's resources, so the files it loads are the app's own and load the files
    # beside them (content from a file elsewhere loads no local files).
    "Loadables": ["--configuration", '{"resourceFolder": "{test_files_folder_json}"}', "--delay", "4000", "--expect-action", "child.loaded", "--expect-action", "grandchild.loaded",
                  "--expect-action", "remote.loaded"],
    # Relative paths in a JSON file start from its folder (the preview runs in the folder above): less-trusted JSON
    # shows the image beside it, 16 wide, and is refused one elsewhere.
    "RelativePaths": ["--delay", "1000", "--expect-width", "11", "16",
                      "--expect-log", "elsewhere.png for element 12: the trust policy refuses it"],
    # A LoadableView's download: a redirect (github.com to raw.githubusercontent.com) is followed; a body past
    # the limit (lowered to 50 bytes here) is refused.
    "FetchRedirects": ["--delay", "6000", "--expect-action", "redirected.loaded"],
    "FetchSizeLimit": ["--fetch-limit", "50", "--delay", "4000", "--forbid-action", "oversized.loaded",
                       "--expect-log", "the response is larger than 50 bytes"],
    # A host policy that refuses LoadableViews' remote loads: the download is not even started; a file loads.
    "LoadPolicy": ["--refuse-remote-loads", "--delay", "3000", "--forbid-action", "refused.loaded",
                   "--expect-action", "file.loaded",
                   "--expect-log", "LoadableView 3: not loading https://raw.githubusercontent.com/abra-code/ActionUI/WinUI-CI/ActionUIWinUI/Apps/Preview/TestFiles/Loadable/Remote.json: the trust policy refuses it"],
    # The host trusts raw.githubusercontent.com (its configuration); JSON asked of github.com and redirected
    # there is judged by where it came from: trusted, so its Windows settings link opens (--no-launch).
    "TrustedOrigins": ["--no-launch",
                       "--configuration", '{"trust": {"trustedOrigins": ["https://raw.githubusercontent.com"]}}',
                       "--delay", "6000", "--invoke", "101",
                       "--expect-log", "was redirected to https://raw.githubusercontent.com/",
                       "--expect-log", "Link 101: opening ms-settings:display"],
    "Groups": ["--add-row", "21", "First", "--add-row", "21", "Second"],
    "NavigationSplitViews": ["420", "460", "--select-part", "2", "1", "--expect-action", "sidebar.changed",
                             "--drag", "20", "180.5", "70", "210.5", "70", "--expect-width", "23", "116",
                             "--invoke-part", "40", "0", "--expect-action", "sidebar.toggled"],
    "ButtonStyles": [],
    "Shadows": [],
    # Black shadows of radius 4, 8 and 12 on clean edges, to compare their blur with SwiftUI's.
    "ShadowBlur": [],
    "Overlays": [],
    "ControlSizes": [],
    "Tints": [],
    "TextAlignments": [],
    "TextSelections": [],
    # Hovers (x64, real mouse; a drag's points are in the element's own view, a Text's TextBlock, so its padding of 24
    # is at negative points): into the yellow label and out; from the blue canvas into the blue box's empty padding,
    # 8 above and left of its words; then clicks (a drag that does not move), each after a pause longer than a double
    # click's time: on the pink canvas itself (a click reaches a canvas), in the empty padding of the green box's plain
    # text and of the blue box's hover text, which must reach the canvas behind each (the hover area takes no clicks);
    # last across the gray area, over the place where the scroll view's clipped row lies hidden, which must not hover it.
    "Hovers": ["420", "540", "--drag", "2", "-30.5", "20.5", "40.5", "20.5", "--drag", "2", "40.5", "20.5", "180.5", "20.5",
               "--drag", "6", "-60.5", "-16.5", "-15.5", "-16.5",
               "--delay", "800", "--drag", "13", "20.5", "15.5", "20.5", "15.5",
               "--delay", "800", "--drag", "12", "-15.5", "-16.5", "-15.5", "-16.5",
               "--delay", "800", "--drag", "6", "-15.5", "-16.5", "-15.5", "-16.5",
               "--delay", "800", "--drag", "9", "5.5", "60.5", "250.5", "60.5"],
    # ContainerTaps (x64, real mouse; points in each Text's own view, so a cell's padding is at negative points):
    # clicks (drags that do not move, each after a pause longer than a double click's time) in the empty padding of
    # the blue cell, on the inner cell's text, on the Button beside it, and on the disabled cell's text. The blue
    # cell and the inner cell fire, the Button fires its own action and the cell around them does not, the
    # disabled cell does not (REAL_INPUT_EXPECTATIONS).
    "ContainerTaps": ["420", "360", "--drag", "11", "-10.5", "-10.5", "-10.5", "-10.5",
                      "--delay", "800", "--drag", "22", "5.5", "5.5", "5.5", "5.5",
                      "--delay", "800", "--drag", "23", "5.5", "5.5", "5.5", "5.5",
                      "--delay", "800", "--drag", "31", "5.5", "5.5", "5.5", "5.5"],
    "Sheets": ["--invoke", "2", "--delay", "500", "--expect-state", "2", "sheetVisible", "true",
               "--expect-automation", "11", "name", "A sheet", "--invoke", "13", "--expect-action", "sheet.done"],
    # JSON from a server presents no sheet or popover and titles no screen: a tap on its Button changes no state
    # (Core's Button.userTapped, since ed09d0ef) and nothing is shown.
    "LessTrustedPresentations": ["--delay", "4000", "--invoke", "301", "--delay", "500",
                                 "--expect-state", "301", "sheetVisible", "(none)",
                                 "--expect-log", "Not presenting a sheet, cover or popover for element 301 ",
                                 "--expect-log", "Not presenting a sheet, cover or popover for element 303 ",
                                 "--expect-log", "Not setting the title for element 310 ",
                                 "--expect-log", "Not setting the title for element 321 "],
    # A template row's sheet shows the row (its content made for the row), and the row's own Toggle in it writes the row
    # without closing it: the row's new node takes the dialog over and shows the new data, no dismissal fires.
    "TemplateRowSheets": ["--add-row", "1", "false|Apple", "--invoke", "3", "--delay", "500",
                          "--expect-automation", "31", "name", "Sheet Apple false", "--toggle", "32", "--delay", "500",
                          "--expect-automation", "31", "name", "Sheet Apple true", "--forbid-action", "row.sheet.dismissed"],
    "Popovers": ["440", "260", "--invoke", "4", "--delay", "500", "--expect-automation", "40", "name", "A sheet the host closes",
                 "--set-state", "4", "sheetVisible", "false", "--delay", "500", "--invoke", "3", "--delay", "500",
                 "--expect-automation", "21", "name", "A popover", "--expect-action", "sheet.dismissed",
                 "--expect-action", "popover.shown"],
    "Appearances": ["--select-part", "3", "1", "--add-row", "9", "Row a", "--delay", "300",
                    "--add-row", "9", "Row b", "--delay", "300", "--expect-action", "page.shown",
                    "--expect-action", "first.shown", "--expect-action", "first.hidden", "--expect-action", "second.shown",
                    "--expect-action", "row.shown", "--forbid-action", "row.hidden"],
    "Accessibility": ["--expect-automation", "2", "name", "Save the document",
                      "--expect-automation", "2", "help", "Writes it to disk", "--expect-automation", "2", "id", "save-button",
                      "--expect-automation", "3", "help", "Turns on alerts", "--expect-automation", "4", "name", "Plain name",
                      "--expect-automation", "7", "name", "Wireless network", "--expect-automation", "7", "id", "wifi-toggle",
                      "--expect-automation", "2", "accelerator", "Ctrl+S"],
    # A disabled element says its hint and then its help, an enabled one its hint alone, also when that changes. The
    # tooltips are in REAL_INPUT_EXPECTATIONS.
    "DisabledHelp": ["620", "900", "--expect-automation", "3", "help", "Why 3",
                     "--expect-automation", "8", "help", "Why 8", "--expect-automation", "10", "help", "Why 10",
                     "--expect-automation", "18", "help", "Sends the form. Why 18",
                     "--expect-automation", "19", "help", "Sends the form",
                     "--set-property", "19", "disabled", "true", "--delay", "300",
                     "--expect-automation", "19", "help", "Sends the form. Why 19",
                     "--set-property", "19", "disabled", "false", "--delay", "300",
                     "--expect-automation", "19", "help", "Sends the form"],
    "Shares": [],
    # JSON from a server: a WebView shows the "Blocked" page for a file: address and reads no script file.
    # --allow-user-scripts: a host policy that lets it run user scripts, so only their files are refused. A script's
    # resourceName is looked for in the app's resource folders only (AppFolders), not the current folder:
    # LessTrustedWebViews.json is not there.
    # Each wait ends as soon as its message is logged; the first refusal comes once the server's JSON has loaded and
    # made element 601.
    "LessTrustedWebViews": ["--allow-user-scripts",
                            "--wait-for-log", "WebView not showing file:///C:/Windows/win.ini: the trust policy refuses it",
                            WEB_WAIT_MS,
                            "--set-value", "601", "file:///C:/Windows/system.ini",
                            "--wait-for-log", "WebView not showing file:///C:/Windows/system.ini: the trust policy refuses it",
                            "10000",
                            "--expect-log", "Not reading Loadable/Child.json for element 602: the trust policy refuses it",
                            "--expect-log", "WebView userScript: resource 'LessTrustedWebViews.json' not found"],
    # JSON from a server: its WebView runs none of its user scripts (the page keeps its own title, still its own a
    # second after it first showed it).
    "LessTrustedWebScripts": ["--wait-for-state", "901", "title", "page", WEB_WAIT_MS,
                              "--delay", "1000", "--expect-state", "901", "title", "page",
                              "--expect-log", "WebView not running its 1 user script(s): the trust policy refuses them"],
    # JSON from a server: its pages' own navigations open no other app's scheme and no window.
    "LessTrustedWebPages": ["--wait-for-log", "WebView not going to ms-settings:display: the trust policy refuses it",
                            WEB_WAIT_MS,
                            "--wait-for-log", "WebView 702 not opening a window for https://example.com/", "20000"],
    # JSON from a server: its page (html under a base on the JSON's own https origin, so a secure context
    # where the location is asked for, not refused unasked)
    # gets confirm() answered as dismissed, print() a no-op and the location denied (geolocation error 1),
    # with no dialog or question shown.
    "LessTrustedWebLimits": ["--wait-for-state", "801", "title", "secure:true confirm:false print:off geo:1", WEB_WAIT_MS],
    # html under an https base: the page has the base's origin and its relative image loads from there.
    "WebViewBase": ["--wait-for-state", "3", "title", "loaded at https://raw.githubusercontent.com", WEB_WAIT_MS],
    # The app's own page opens no window either: not itself, not from a frame, not by a link.
    "WebViewNewWindows": ["--wait-for-state", "2", "title", "window:null frame:null", WEB_WAIT_MS,
                          "--wait-for-log", "WebView 2 not opening a window for https://example.com/opened", "20000",
                          "--wait-for-log", "WebView 2 not opening a window for https://example.com/from-a-frame", "20000",
                          "--wait-for-log", "WebView 2 not opening a window for https://example.com/linked", "20000"],
    "WebViews": ["--wait-for-state", "2", "title", "Hello Windows (script ran)", WEB_WAIT_MS,
                 "--wait-for-action", "web.loaded", "20000", "--wait-for-action", "web.url", "20000"],
    # The tiles' report (5 s after the map's first layout) before the drag: the map is laid out and shown, and the
    # window has its size, when the pointer goes down (REAL_INPUT_EXPECTATIONS waits for the drag's actions).
    "Maps": ["420", "330", "--wait-for-log", "Map 2 tiles: ", "30000", "--drag", "2", "200", "110", "120", "70"],
    "SymbolMix": [],
    "UserLocations": ["--delay", "6000", "--expect-log", "; user location: "],
    # 20 s: Media Foundation's first open on a cold runner has taken more than 8 s (x64 twice, arm64 once).
    "VideoPlayers": ["--set-value", "2", "{test_files_url}/Media/one-second.mp4", "--delay", "20000",
                     "--expect-log", "VideoPlayer 2 opened", "--expect-log", "VideoPlayer 4 could not play"],
    # A host policy decides for the app's own videos too: refused, an https video is not opened.
    "RefusedMedia": ["--refuse-media", "--delay", "3000",
                     "--expect-log", "Not playing https://example.com/clip.mp4 for element 2 of window"],
    # JSON from a server plays no address of another scheme than file, http and https (the default policy).
    "LessTrustedVideos": ["--delay", "4000",
                          "--expect-log", "Not playing rtsp://example.com/stream for element 501 of window",
                          "--expect-log", "Not playing ms-appdata:///local/clip.mp4 for element 502 of window",
                          # A drive path is a local file to Windows' player: asked as a file read, not as media.
                          "--expect-log", "Not reading C:/Windows/Media/clip.mp4 for element 503"],
    "SplitViews": ["420", "380", "--drag", "2", "120.5", "45", "180.5", "45", "--expect-width", "3", "180",
                   "--expect-width", "11", "287", "--expect-width", "12", "100",
                   "--expect-width", "21", "226", "--expect-width", "23", "80", "--expect-width", "24", "80"],
    "TableCells": ["--add-row", "2", "Write|false|star|false|{test_files_url}/Images/sample_image.png|Open",
                   "--add-row", "2", "Test|true|heart|true|{test_files_url}/Images/sample_image.png|Open", "--wait",
                   "--invoke-part", "2", "0", "--expect-action", "open.pressed", "--on-action", "open.pressed", "3", "Pressed row 0"],
    "Tables": ["420", "330", "--add-rows", "2", "100", "File #.txt|Document|# KB", "--add-row", "3", "Build|Run",
               "--add-row", "3", "Test|Run", "--wait", "--select-part", "2", "2", "--expect-action", "table.selected",
               "--on-action", "table.selected", "4", "Selected File 3.txt",
               "--drag", "2", "305.5", "10", "265.5", "10"],
    # The app's own Image and AsyncImage show a local file; the same file named by JSON from a server (Image,
    # AsyncImage, Canvas, List and Table cells, VideoPlayer) is refused, outside the app's resources.
    "LessTrustedFiles": ["--set-value", "5", "{test_files_url}/Images/sample_image.png", "--delay", "4000",
                         "--set-value", "405", "{test_files_url}/Images/sample_image.png",
                         "--set-value", "406", "{test_files_url}/Media/one-second.mp4",
                         "--add-row", "403", "Images/sample_image.png",
                         "--add-row", "404", "Images/sample_image.png|{test_files_url}/Images/sample_image.png",
                         "--delay", "1000",
                         "--expect-log", "for element 401: the trust policy refuses it",
                         "--expect-log", "for element 402: the trust policy refuses it",
                         "--expect-log", "for element 403: the trust policy refuses it",
                         "--expect-log", "for element 404: the trust policy refuses it",
                         "--expect-log", "for element 405: the trust policy refuses it",
                         "--expect-log", "for element 406: the trust policy refuses it",
                         "--expect-log", "for element 407: less-trusted content reads no network or device path",
                         "--expect-log", "for element 408: less-trusted content reads no network or device path",
                         "--expect-log", "Not loading C:/Windows/Web/Screen/img100.jpg for element 409: less-trusted content"],
    # JSON from a server loads no local file outside the app's resources, whatever form its Windows path has
    # (backslashes, forward slashes, a drive-relative path, an 8.3 short name, "..", a file: URL). Core's
    # refusal line names the element, so each element's line is one only the trust policy writes.
    "LessTrustedLocalFiles": ["--delay", "4000"]
                             + [option for element in range(851, 857)
                                for option in ["--expect-log", f"LoadableView {element}: not loading "]]
                             + ["--expect-log", ": the trust policy refuses it"],
    # JSON from a server: its LoadableView loads no file on a share (never touched).
    # The share on this machine (807) is the one check_share_reads shares and watches.
    "LessTrustedShares": ["--delay", "4000"]
                         + [option for element in range(801, 812)
                            for option in ["--expect-log", f"for element {element}: less-trusted content reads no network or device path"]],
    # ActionUI JSON in the program's folder (the app's resources) is trusted, its path in any case: its links
    # open Windows' settings, which a server's cannot. --no-launch: nothing is opened.
    "TrustedResources": ["--no-launch", "--set-value", "3", "{program_folder}\\BundledLinks.json",
                         "--set-value", "4", "{program_folder_upper}\\BUNDLEDLINKSUPPER.JSON", "--delay", "1000",
                         "--invoke", "901", "--invoke", "951",
                         "--expect-log", "Link 901: opening ms-settings:display",
                         "--expect-log", "Link 951: opening ms-settings:display"],
    # An image file that declares 9000 x 9000 pixels (in 10 KB) is not decoded: the photo symbol, logged.
    "ImageDecodeCap": ["--set-value", "6", "{test_files_url}/Images/declares-81-megapixels.png", "--delay", "1000",
                       "--expect-log", "Image not shown: Images/declares-81-megapixels.png is 9000 x 9000 pixels",
                       "--expect-log", "TestFiles/Images/declares-81-megapixels.png is 9000 x 9000 pixels"],
    "AsyncImages": ["--set-value", "7", "{test_files_url}/Images/sample_image.png",
                    "--set-value", "8", "{test_files_url}/Images/ActionUIDemo.svg"],
    "Menus": ["--invoke-menu-item", "2", "0", "--toggle-menu-item", "2", "3",
              "--expect-action", "menu.copy", "--expect-action", "menu.grid",
              "--on-action", "menu.grid", "12", "Copied, then the grid turned on"],
    "Toolbars": ["--invoke", "15", "--invoke", "20", "--expect-action", "toolbar.add",
                 "--expect-action", "toolbar.export", "--on-action", "toolbar.export", "3", "Added, then exported"],
    # The window stays 320 wide: the items that do not fit (the last trailing ones, Sort among them) move to the
    # "see more" flyout, above Export, and still work there.
    "ToolbarOverflow": ["320", "200", "--delay", "500", "--expect-width", "1", "320", "--invoke", "18", "--invoke", "25",
                        "--expect-action", "toolbar.sort", "--expect-action", "toolbar.export"],
    # An asset found in the program's Assets folder and a resource beside the program, each the 160 by 100 sample
    # image (100 high, where the photo placeholder is a symbol's size).
    # A Label's imageName (7) is the asset's image in the symbol's square before its title; one with a missing asset (8)
    # shows its title alone, with no error.
    "AppFolders": ["--expect-height", "1", "100", "--expect-height", "2", "100", "--forbid-log", "Label: "],
    # Controls in frames smaller than they are keep their own height (Fluent's button, check box and text box are 32
    # high), centered in the room inside the padding and overflowing it, as on macOS. Delete: 12 of padding, 20 of
    # room, so 12 - 6; Cancel: 10 - 6; the toggle and the text field in 12-high frames: -10.
    # A resizable fit image above a fixed 150 in a 300 tall column takes the 150 left, as SwiftUI's (measured on
    # macOS 27); and so do a GroupBox holding one and an AsyncImage once loaded. They took the height their width
    # gives them (250) before.
    "FitImageInColumn": ["1260", "320", "--set-value", "9", "{test_files_url}/Images/sample_image.png", "--delay", "1500",
                         "--expect-log", "AsyncImage 9 loaded", "--expect-height", "2", "150", "--expect-height", "5", "150",
                         "--expect-height", "9", "150"],
    # A row of pictures in a horizontal ScrollView takes the height a column has left (100 less the title's 30), as in
    # SwiftUI; rows of a fixed height keep it (180).
    "RowsFitHeight": ["1180", "240", "--add-row", "4", "{test_files_url}/Images/sample_image.png|One",
                      "--add-row", "4", "{test_files_url}/Images/sample_image.png|Two",
                      "--add-row", "4", "{test_files_url}/Images/sample_image.png|Three", "--delay", "1500",
                      "--expect-height", "3", "70", "--expect-height", "13", "70", "--expect-height", "15", "70",
                      "--expect-height", "23", "180", "--max-instances", "4", "3"],
    # A LazyHStack in no ScrollView fits the height its column leaves, and less when that shrinks (170, then 70); a
    # LazyHStack whose template is a picture fits too.
    "LazyRowsFitHeight": ["860", "260", "--add-row", "4", "{test_files_url}/Images/sample_image.png|One",
                          "--add-row", "4", "{test_files_url}/Images/sample_image.png|Two",
                          "--add-row", "34", "One", "--add-row", "34", "Two", "--add-row", "34", "Three", "--delay", "1500",
                          "--expect-height", "4", "170",
                          "--set-property", "5", "collapsed", "false", "--delay", "800", "--expect-height", "4", "70", "--expect-height", "33", "70"],
    # A row offered 355 and laid out as wide as the 356 beside it settles: its cells keep the widths they were measured
    # at (WinUI ended the program with "Layout cycle detected"), and so does one whose pictures are in two rows in it.
    "RowWiderThanOffered": ["460", "380", "--delay", "1500", "--expect-width", "13", "30", "--expect-width", "19", "31"],
    "FrameSqueeze": ["--expect-content-frame", "1", "6", "32", "--expect-content-frame", "2", "4", "32",
                     "--expect-content-frame", "3", "-10", "32", "--expect-content-frame", "4", "-10", "32"],
    "NavigationToolbars": ["--invoke", "6", "--invoke", "31", "--invoke", "12", "--wait", "--invoke", "24",
                           "--expect-action", "nav.compose", "--expect-action", "nav.refresh", "--expect-action", "nav.reply"],
    "FloorChanges": ["--set-property", "3", "padding", "40", "--set-property", "7", "padding", "40"],
    "Fonts": [],
    "Scroll": ["360", "300", "--scroll", "3", "0", "50"],
    "Shapes": [],
    "GreedyRows": [],
    "NestedStacks": [],
    # A nested HStack whose first or last view is a Spacer gets no default spacing on that side, as in SwiftUI (the
    # layout parity fixtures hstack-*-spacer-*): 200 less the two 40-wide Colors, less 8 on each side that is not a
    # Spacer's edge; padding hides the edge (104), a Group around the stack does not. HStacks: a VStack's default
    # spacing is 0 in ActionUI, so the rule shows only across. --expect-width runs on x64 only (REAL_INPUT_OPTIONS);
    # on Arm64 the frames the preview prints show the widths.
    "SpacerEdges": ["--expect-width", "4", "120", "--expect-width", "9", "112", "--expect-width", "15", "104",
                    "--expect-width", "22", "120"],
    "ScrollShare": ["280", "260", "--scroll", "3", "0", "40"],
    "Controls": ["--invoke", "3", "--expect-action", "button.pressed",
                 "--on-action", "button.pressed", "2", "Pressed through UI Automation"],
    "Inputs": ["--toggle", "3", "--toggle", "4", "--set-text", "6", "typed through UI Automation",
               "--expect-action", "checkbox.changed", "--expect-action", "switch.changed",
               "--expect-action", "field.changed",
               "--on-action", "checkbox.changed", "2", "The check box changed",
               "--on-action", "field.changed", "5", "The field changed"],
}


def run_step(name, command, results, env, cwd=REPO_DIR, timeout=STEP_TIMEOUT_SECONDS, stdin=None):
    """Runs `command` in `cwd`, writing its combined output to results/<name>.log.
    Returns a dict with the step's name, exit status, duration and a note."""
    log_path = results / f"{name}.log"
    started = time.monotonic()
    status = None
    note = ""
    with open(log_path, "w", encoding="utf-8", errors="replace") as log:
        log.write(f"$ {' '.join(str(part) for part in command)}\n(cwd {cwd})\n\n")
        log.flush()
        try:
            completed = subprocess.run([str(part) for part in command], cwd=cwd, env=env, stdin=stdin,
                                       stdout=log, stderr=subprocess.STDOUT, timeout=timeout)
            status = completed.returncode
            if status > 255 or status < 0:
                # A Windows exception code such as 0xC0000409 (fail-fast) reads better in hex.
                note = f"exit 0x{status & 0xFFFFFFFF:08X}"
        except FileNotFoundError as error:
            note = f"could not start (the command or its current folder is missing): {error}"
            log.write(f"\n{note}\n")
        except OSError as error:
            # A current folder Windows cannot enter (on a share), for one.
            note = f"could not start: {error}"
            log.write(f"\n{note}\n")
        except subprocess.TimeoutExpired:
            note = f"timed out after {timeout} s"
            log.write(f"\n{note}\n")
    seconds = round(time.monotonic() - started, 1)
    print(f"{name}: status {status} in {seconds} s {note}".rstrip(), flush=True)
    return {"step": name, "status": status, "seconds": seconds, "note": note, "log": log_path.name}


def capture(command):
    """The stripped output of a short informational command, or the error it raised."""
    try:
        completed = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                   text=True, timeout=120)
    except (FileNotFoundError, subprocess.TimeoutExpired) as error:
        return f"<{error}>"
    return completed.stdout.strip()


def environment_facts():
    return {
        "date_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
        "platform": platform.platform(),
        "machine": platform.machine(),
        "swift_version": capture(["swift", "--version"]).replace("\n", " "),
        "commit": capture(["git", "-C", str(REPO_DIR), "rev-parse", "HEAD"]),
        "runner_image": (os.environ.get("ImageOS", "") + " " + os.environ.get("ImageVersion", "")).strip(),
    }


def xctest_counts(log_path):
    """The 'Executed N tests, with M failures' lines under XCTest's 'All tests' suite, added up over the
    test bundles the run ran (one per test target on Windows), as numbers; None when the run printed no
    total (it crashed or ran nothing). A crashed run's last 'Executed' line belongs to whichever suite
    finished last, not to the whole run."""
    text = log_path.read_text(encoding="utf-8", errors="replace")
    matches = re.findall(r"Test Suite 'All tests' (?:passed|failed) at [^\n]*\n"
                         r"\s*Executed (\d+) tests?, with (?:\d+ tests? skipped and )?(\d+) failures?", text)
    if not matches:
        return None
    return {"executed": sum(int(executed) for executed, _ in matches),
            "failures": sum(int(failures) for _, failures in matches)}


def testing_counts(log_path):
    """Swift Testing's closing line ('Test run with N tests ... passed' or '... failed ... with M
    issues') as numbers; None when it printed none (no Swift Testing tests ran)."""
    text = ANSI_ESCAPE.sub("", log_path.read_text(encoding="utf-8", errors="replace"))
    matches = re.findall(r"Test run with (\d+) tests?\b[^\n]*?\b(passed|failed)(?:[^\n]*?with (\d+) issues?)?", text)
    if not matches:
        return None
    # swift test runs Swift Testing once per test product (an empty run after the real one, measured): all of them.
    return {"executed": sum(int(count) for count, _, _ in matches),
            "passed": all(outcome == "passed" for _, outcome, _ in matches),
            "issues": sum(int(issues or 0) for _, _, issues in matches)}


def check_verifier_tool(results, summary):
    """Builds Apps/ActionUIVerifier's actionui-verify and runs it on the parity fixtures: a valid
    UI description (exit 0, or 2 for warnings only) and one with errors (exit 1). It finds the schemas in
    this checkout, as a tool built from one does. True when both answered so."""
    scratch = ["--scratch-path", str(REPO_DIR / ".build" / "ci-windows-verifier")]
    package = ["--package-path", str(REPO_DIR / "Apps" / "ActionUIVerifier")]
    build = run_step("verifier-build", ["swift", "build"] + package + scratch, results, dict(os.environ))
    summary["steps"].append(build)
    if build["status"] == 0 and fails_on_warnings(build, results, summary):
        return False
    if build["status"] != 0:
        summary["errors"] = first_errors(results / build["log"])
        return False
    shown = subprocess.run(["swift", "build", "--show-bin-path"] + package + scratch, capture_output=True, text=True)
    tool = Path(shown.stdout.strip()) / "actionui-verify.exe"
    fixtures = REPO_DIR / "ActionUIVerifierTests" / "Parity" / "fixtures"
    passed = True
    for name, accepted in (("good-chart-nested.json", (0, 2)), ("bad-view.json", (1,))):
        step = run_step(f"verifier-{name.removesuffix('.json')}", [tool, fixtures / name], results, dict(os.environ))
        summary["steps"].append(step)
        answered = step["status"] in accepted
        summary["findings"].append(f"actionui-verify {name}: exit {step['status']} ({'as expected' if answered else 'NOT as expected'})")
        passed = passed and answered
        # Not a failure of the step itself: the exit code is the answer.
        step["status"] = 0 if answered else step["status"]
    return passed


def build_warnings(log_path, limit=40):
    """The distinct warnings of a Swift build log, first `limit` of them: the compiler's ('path:line:column:
    warning:'), the linker's (lld-link) and SwiftPM's about files a target does not handle. Not the build
    system's notes about stale objects, which a renamed file leaves once. The builds fail on them: a warning is
    not ignored. SwiftPM repeats a warning only for a file it compiles again, so a run that reuses a scratch
    folder (the VM's) may pass on warnings a fresh build reports; GitHub's builds are fresh."""
    text = ANSI_ESCAPE.sub("", log_path.read_text(encoding="utf-8", errors="replace"))
    found = re.findall(r"^\S.*:\d+:\d+: warning: .*$", text, flags=re.MULTILINE)
    # Not a warning located in a compiled module of the toolchain (WinSDK.swiftmodule): Swift 6.4.2 on Windows
    # reports "reference to type 'wchar_t' broken by a context change" from WinSDK in every fresh build of a
    # module that imports it, which no source here can change.
    found = [line for line in found if not re.match(r"^.*\.(swiftmodule|swiftinterface):\d+:\d+: warning: ", line)]
    found += [line for line in text.splitlines()
              if (line.startswith("warning:") and "which are unhandled" in line) or "lld-link: warning" in line]
    seen = []
    for line in found:
        if line not in seen:
            seen.append(line)
    return seen[:limit]


def fails_on_warnings(step, results, summary):
    """True when the step's log has build warnings (build_warnings): they become the summary's errors and a
    finding, and the step counts as failed."""
    warnings = build_warnings(results / step["log"])
    if not warnings:
        return False
    summary["errors"] = warnings
    summary.setdefault("findings", []).append(f"{step['step']}: {len(warnings)} warning(s), which fail the build")
    return True


def first_errors(log_path, limit=40):
    """The distinct 'path:line:column: error:' lines of a log, without color codes, first `limit`
    of them; else the distinct lines with 'error: ' or an MSVC 'error C2440:' / 'error LNK2019:'
    (a failed link, a failed command, an MSVC compile)."""
    text = ANSI_ESCAPE.sub("", log_path.read_text(encoding="utf-8", errors="replace"))
    located = re.findall(r"^\S.*:\d+:\d+: error: .*$", text, flags=re.MULTILINE)
    if not located:
        msvc_error = re.compile(r"\berror [A-Z]+\d{4}:")
        located = [line for line in text.splitlines() if "error: " in line or msvc_error.search(line)]
    seen = []
    for line in located:
        if line not in seen:
            seen.append(line)
        if len(seen) >= limit:
            break
    return seen


def write_summary(results, summary):
    (results / "summary.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    title = f"Windows {summary['environment']['machine']}: {summary['name']}"
    lines = [f"## {title}: {'passed' if summary['passed'] else 'FAILED'}", ""]
    for key, value in summary["environment"].items():
        lines.append(f"- {key}: {value}")
    lines += ["", "| Step | Status | Seconds | Note |", "|---|---|---|---|"]
    for step in summary["steps"]:
        lines.append(f"| {step['step']} | {step['status']} | {step['seconds']} | {step['note']} |")
    if summary.get("tests"):
        lines += ["", f"Tests: {summary['tests']['executed']} executed, "
                      f"{summary['tests']['failures']} failures"]
    if summary.get("findings"):
        lines += ["", "Findings:", ""] + [f"- {finding}" for finding in summary["findings"]]
    if summary.get("errors"):
        lines += ["", "First errors:", "", "```"] + summary["errors"] + ["```"]
    text = "\n".join(lines) + "\n"
    (results / "summary.md").write_text(text, encoding="utf-8")
    step_summary = os.environ.get("GITHUB_STEP_SUMMARY", "")
    if step_summary:
        with open(step_summary, "a", encoding="utf-8") as handle:
            handle.write(text)
    print(text, flush=True)


def check_core(results):
    env = dict(os.environ, ACTIONUI_CORE_ONLY="1")
    # --manifest-cache none: the package's exclude lists come from the folder listing (Package.swift).
    scratch = ["--scratch-path", str(REPO_DIR / ".build" / "ci-windows-core"), "--manifest-cache", "none"]
    summary = {"name": "core builds and passes its tests", "environment": environment_facts(),
               "steps": [], "passed": False}
    build = run_step("core-build", ["swift", "build", "--build-tests"] + scratch, results, env)
    summary["steps"].append(build)
    if build["status"] != 0 or fails_on_warnings(build, results, summary):
        if build["status"] != 0:
            summary["errors"] = first_errors(results / build["log"])
        write_summary(results, summary)
        return 1
    test = run_step("core-test", ["swift", "test", "--skip-build"] + scratch, results, env)
    summary["steps"].append(test)
    tests = xctest_counts(results / test["log"])
    summary["tests"] = tests
    # The verifier's tests (Swift Testing): coreCheckPackage adds them on Windows.
    testing = testing_counts(results / test["log"])
    summary["swift_testing"] = testing
    summary["findings"] = [f"Swift Testing: {testing['executed']} tests, {'passed' if testing['passed'] else 'FAILED'}"
                           if testing else "Swift Testing: no run"]
    if test["status"] != 0:
        summary["errors"] = first_errors(results / test["log"])
    # A zero exit with no XCTest total, or a total of none, ran nothing: not a pass. Likewise for
    # Swift Testing, which reports "Test run with 0 tests ... passed" when no target has its tests.
    summary["passed"] = (test["status"] == 0 and tests is not None and tests["executed"] > 0
                         and testing is not None and testing["passed"] and testing["executed"] > 0)
    summary["passed"] = check_verifier_tool(results, summary) and summary["passed"]
    summary["passed"] = check_overlay_packages(results, summary) and summary["passed"]
    write_summary(results, summary)
    return 0 if summary["passed"] else 1


# Packages ActionUI depends on, as their working trees, for a Windows check before their release: a CI-only commit
# puts each in OVERLAY_DIR/<package name> (a released ActionUI has none).
OVERLAY_DIR = REPO_DIR / ".ci-overlay"


def overlay_packages():
    """The packages in OVERLAY_DIR (folders with a Package.swift), by name."""
    if not OVERLAY_DIR.is_dir():
        return []
    return sorted(folder for folder in OVERLAY_DIR.iterdir() if (folder / "Package.swift").is_file())


def dependency_identities(node):
    """The identities of a `swift package show-dependencies --format json` tree, lowercased, the root's own included."""
    identities = {str(node.get("identity", node.get("name", ""))).lower()}
    for child in node.get("dependencies", []):
        identities |= dependency_identities(child)
    return identities


def edit_overlay_dependencies(package_arguments, results, summary, env):
    """Puts each overlay package the package of `package_arguments` (--package-path, --scratch-path) depends on in edit
    mode on its working tree (swift package edit), so the build uses it in place of its release. True when there was
    none, or each was put in edit mode."""
    overlays = overlay_packages()
    if not overlays:
        return True
    shown = subprocess.run(["swift", "package"] + package_arguments + ["show-dependencies", "--format", "json"],
                           capture_output=True, text=True, env=env)
    try:
        identities = dependency_identities(json.loads(shown.stdout))
    except (json.JSONDecodeError, AttributeError):
        summary["findings"].append(f"overlays: the dependencies could not be listed: {shown.stderr.strip()[-300:]}")
        return False
    for folder in overlays:
        if folder.name.lower() not in identities:
            continue
        # An edit left by an earlier run in a kept build folder is undone first: SwiftPM refuses a second edit. (No
        # edit to undo is an error, and is ignored.)
        subprocess.run(["swift", "package"] + package_arguments + ["unedit", "--force", folder.name.lower()],
                       capture_output=True, text=True, env=env)
        step = run_step(f"overlay-{folder.name}-edit", ["swift", "package"] + package_arguments
                        + ["edit", folder.name.lower(), "--path", str(folder)], results, env)
        summary["steps"].append(step)
        if step["status"] != 0:
            summary["findings"].append(f"{folder.name} (working tree): FAILED to put it in edit mode")
            return False
        summary["findings"].append(f"{folder.name} (working tree): built in place of its release")
    return True


def check_overlay_packages(results, summary):
    """Builds each overlay package and runs its tests. True when each built and passed its tests (with at least
    one test run), or when there are none."""
    passed = True
    for folder in overlay_packages():
        name = folder.name
        arguments = ["--package-path", str(folder), "--scratch-path", str(REPO_DIR / ".build" / f"ci-overlay-{name}")]
        build = run_step(f"overlay-{name}-build", ["swift", "build", "--build-tests"] + arguments, results,
                         dict(os.environ))
        summary["steps"].append(build)
        if build["status"] != 0:
            summary.setdefault("errors", []).extend(first_errors(results / build["log"]))
            summary["findings"].append(f"{name} (working tree): FAILED to build")
            passed = False
            continue
        test = run_step(f"overlay-{name}-test", ["swift", "test", "--skip-build"] + arguments, results, dict(os.environ))
        summary["steps"].append(test)
        if test["status"] != 0:
            summary.setdefault("errors", []).extend(first_errors(results / test["log"]))
        counts = xctest_counts(results / test["log"])
        ran = counts is not None and counts["executed"] > 0
        summary["findings"].append(f"{name} (working tree): {counts['executed'] if counts else 0} XCTest tests, "
                                   f"{'passed' if test['status'] == 0 and ran else 'FAILED'}")
        passed = passed and test["status"] == 0 and ran
    return passed


# MARK: - The WinUI shim


def windows_arch():
    """'arm64' or 'x64': the names the NuGet packages and vcvarsall.bat use."""
    return "arm64" if platform.machine().upper() == "ARM64" else "x64"


# Real mouse input (--drag, and the --expect-width checks that follow one) needs the preview's window in
# front. On the Arm64 runner a system window (Windows.UI.Core.CoreWindow, in another program) stays in
# front and Windows refuses to bring another one there, so those options run on x64 only.
REAL_INPUT_OPTIONS = {"--drag": 5, "--wheel": 5, "--mouse-back": 3, "--key": 3, "--expect-width": 2,
                      "--hover": 3, "--expect-tooltip": 2}
# What runs only where real input runs (x64), after a test file's other options: what its --drag must cause, and
# steps of real input with their checks.
REAL_INPUT_EXPECTATIONS = {
    # The mouse rests on disabled controls: each shows its help (one tooltip), a Button without one that of the disabled
    # stack around it; none over the window's empty part, on a hidden one, or once the control is enabled and the mouse
    # has not come again; and a changed help shows at once.
    "DisabledHelp": ["--hover", "3", "12", "12", "--delay", "1800", "--expect-tooltip", "1", "Why 3",
                     "--set-property", "3", "help", "Now 3", "--delay", "300", "--expect-tooltip", "1", "Now 3",
                     "--set-property", "3", "disabled", "false", "--delay", "300", "--expect-tooltip", "1", "-",
                     "--hover", "5", "300", "12", "--delay", "1800", "--expect-tooltip", "1", "Why 5",
                     "--hover", "1", "400", "20", "--delay", "300", "--expect-tooltip", "1", "-",
                     "--hover", "16", "12", "12", "--delay", "1800", "--expect-tooltip", "1", "Why 15",
                     "--hover", "17", "12", "12", "--delay", "1800", "--expect-tooltip", "1", "Why 17",
                     "--set-property", "18", "hidden", "true", "--hover", "18", "12", "12",
                     "--delay", "1800", "--expect-tooltip", "1", "-"],
    # Going back with the mouse's back button and Alt+Left, after the file's options leave stack 1 on an inline
    # screen, stack 20 on [30] and stack 40 on [51]: the back button over stack 1's page and then over stack 40's
    # page pops them, and Alt+Left then pops stack 20, the only stack left that can go back (stack 1's inline screen
    # is in no path: had the mouse not popped it, Alt+Left could have).
    "NavigationStacks": ["--mouse-back", "1", "60", "80", "--delay", "500",
                         "--mouse-back", "40", "60", "80", "--delay", "500", "--expect-state", "40", "navigationPath", "[]",
                         "--key", "20", "37", "2", "--delay", "500", "--expect-state", "20", "navigationPath", "[]"],
    # Ctrl+W (W is virtual key 87, Control modifier 1) presses the button that has it, and the window is not asked to
    # close; with the button disabled, the next Ctrl+W asks the window to close, once.
    "CloseKey": ["--key", "4", "87", "1", "--delay", "400", "--set-property", "3", "disabled", "true", "--delay", "400",
                 "--key", "4", "87", "1", "--delay", "400", "--expect-action", "closekey.button",
                 "--expect-log", "the window was asked to close (1)", "--forbid-log", "the window was asked to close (2)"],
    # The delay lets the tiles the drag uncovered load before the rendering, which is compared by eye.
    "Maps": ["--wait-for-action", "map.changed", "10000", "--expect-action", "map.moved", "--delay", "3000"],
    "Hovers": ["--expect-action", "hover.changed", "--expect-action", "hover.padding", "--expect-action", "canvas.direct",
               "--expect-action", "plain.behind.tapped", "--expect-action", "behind.tapped", "--forbid-action", "hover.clipped"],
    "ChartSelection": ["--expect-action", "chart.selection.changed"],
    "ContainerTaps": ["--expect-action", "cell.tapped", "--expect-action", "inner.tapped", "--expect-action", "button.tapped",
                      "--forbid-action", "outer.tapped", "--forbid-action", "disabled.tapped"],
    "ChartScroll": ["--expect-action", "chart.selection.changed"],
}


# A host that names the server of the test images, whose images then need no click.
IMAGE_ORIGIN_CONFIGURATION = '{"trust": {"remoteImageOrigins": ["https://raw.githubusercontent.com"]}}'

# The same for the add-on elements' test files (ActionUIWinUI/Apps/Preview/TestFiles/AddOns), rendered by the preview tool with the
# add-ons ActionUI.dll links (ActionUIWinUIAddOnPreview).
ADD_ON_PREVIEW_OPTIONS = {
    # The Diff add-on's element (linked into the program through ActionUILinkedAddOns_register): the add-on's example, a
    # diff with collapsed context (two gaps), and two identical texts ("No changes"). None shows the placeholder, and
    # each takes the width it is offered (520 less the stack's padding), as the SwiftUI view does.
    "Diff": ["520", "420",
             "--expect-automation", "2", "name", "Diff (add-on element): greet(_:) before and after",
             "--expect-width", "3", "496", "--expect-width", "4", "496", "--expect-width", "5", "496",
             "--forbid-log", "Diff is not available on Windows yet", "--forbid-log", "creating the element Diff",
             "--forbid-log", "Diff: "],
    # The CachedImage add-on's element over AsyncImageCache's Windows engine: a data: image (40 x 30), the preview's
    # sample image (160 x 100) by file URL in two elements (one load, one shared WinUI source), and an empty box with
    # a size hint. Each box takes its frame's width and the image's aspect for its height; WinUI shows every image
    # (no failure line).
    "CachedImage": ["520", "360",
                    "--set-value", "5", "{test_files_url}/../Images/sample_image.png",
                    "--set-value", "6", "{test_files_url}/../Images/sample_image.png",
                    "--delay", "3000",
                    "--expect-width", "4", "120", "--expect-height", "4", "90",
                    "--expect-width", "5", "160", "--expect-height", "5", "100",
                    "--expect-width", "6", "160", "--expect-height", "6", "100",
                    "--expect-width", "7", "320", "--expect-height", "7", "180",
                    "--forbid-log", "CachedImage is not available on Windows yet",
                    "--forbid-log", "creating the element CachedImage", "--forbid-log", "CachedImage: "],
    # The RichText add-on's element: headings, inline styles, a link, nested lists, a quote, a code block, a rule, a
    # table and an image in one RichTextBlock. It takes the width it is offered; no failure line.
    "RichText": ["520", "620", "--expect-width", "2", "496",
                 "--forbid-log", "RichText is not available on Windows yet", "--forbid-log", "creating the element RichText",
                 "--forbid-log", "RichText: "],
    # Its decorations where they are hardest to place: inline code at a line's start and wrapping onto the next line,
    # a quote with a nested quote (only the innermost bar) and a rule inside, a highlighted code block that ends in an
    # empty line. Narrow, so the long inline code wraps; no failure line.
    "RichTextDecorations": ["360", "520", "--expect-width", "2", "336",
                            "--forbid-log", "creating the element RichText", "--forbid-log", "RichText: "],
    # Images in RichText: a data: image shown in the text at its size; a remote image held for a click under
    # "on-click" (its placeholder names the host), and one left off under "never" (its placeholder says so: the PNG
    # shows both placeholders); and images in a table's cells, which count toward their column's width (the PNG shows
    # the picture column as wide as the picture plus "icon", the names in their own column). No failure line.
    "RichTextImages": ["--delay", "1500", "--forbid-log", "creating the element RichText", "--forbid-log", "RichText: "],
    # The host names a server whose images need no click (trust.remoteImageOrigins). Each element has one image, 160 x 100, and is
    # as tall as it, or as its placeholder: the named server's loads by itself in 2, and another server's waits in 3. "never" keeps
    # one of the named server off in 4, and in 5 until the property changes to "on-click", when the host's rule must be taken. The
    # queries keep the images apart in the cache.
    "RichTextImageOrigins": ["--configuration", IMAGE_ORIGIN_CONFIGURATION, "--delay", "4000",
                             "--expect-height", "2", "100", "--expect-height", "3", "120", "--expect-height", "4", "120",
                             "--expect-height", "5", "120", "--set-property", "5", "remoteImages", "on-click", "--delay", "4000",
                             "--expect-height", "5", "100",
                             "--forbid-log", "creating the element RichText", "--forbid-log", "RichText: "],
    # states["search"] highlights the matches of a term: "ready" in element 2 (one across a bold run's edge, one after an
    # emoji (two UTF-16 units), in a list, a link, a table cell and a code block: the PNG shows six, the first in
    # orange, the others in yellow), "resume" in element 3 (folding case and accents: r\u00e9sum\u00e9 after a typed U+FFFC,
    # which is text, Resume, RESUMES, resumed, pr\u00e9sum\u00e9's inner one). No failure line.
    "RichTextFind": ["--set-state", "2", "search", "ready", "--set-state", "3", "search", "resume", "--delay", "500",
                     "--forbid-log", "creating the element RichText", "--forbid-log", "RichText: "],
    # The find bar ("showFindBar"): states["search"] opens element 2's bar with the term, without the focus: the field
    # shows "ready", the count "1 of 5", and the matches are painted below it, the first in orange. Element 3's bar is
    # not open and takes no room. No failure line.
    "RichTextFindBar": ["520", "420", "--set-state", "2", "search", "ready", "--delay", "500", "--expect-width", "2", "496",
                        "--forbid-log", "creating the element RichText", "--forbid-log", "RichText: "],
    # The QuickLook add-on's element: a Markdown file (with RichText) and a CSV file (a Table) under a header; without one a
    # JSON file (its text) and a program (its icon, kind and size, and no "Open"); and a file that is not there. Each takes the
    # size it is offered, and the action comes once for each source.
    "QuickLook": ["900", "640",
                  "--set-value", "4", "{test_files_url}/QuickLook.json",
                  "--set-value", "4", "{test_files_url}/../../../../../Add-ons/ActionUIAddOnTestApp/Resources/QuickLookSample.md",
                  "--set-value", "5", "{test_files_url}/../../../../../Add-ons/ActionUIAddOnTestApp/Resources/QuickLookSample.csv",
                  "--set-value", "7", "{test_files_url}/QuickLook.json",
                  "--set-value", "8", "file:///C:/Windows/notepad.exe",
                  "--set-value", "9", "C:/no-such-folder/missing.txt",
                  "--delay", "1500", "--expect-action", "quicklook.shown",
                  "--expect-no-part", "8", "0", "--expect-width", "4", "430", "--expect-height", "7", "220",
                  "--forbid-log", "QuickLook is not available on Windows yet", "--forbid-log", "creating the element QuickLook",
                  "--forbid-log", "QuickLook: "],
    # An HTML page in the QuickLook add-on's element runs its scripts and has the files of its folder, but not those beside the
    # folder, and nothing from the web. It says what it loaded in the address that it goes to at the end, which is refused, as no
    # one clicked a link; so is the window. No address is opened in another app. Beside it a PDF, in the browser's viewer.
    "QuickLookPage": ["900", "500", "--no-launch",
                      "--set-value", "2", "{test_files_url}/QuickLookPage/with%20space/page%20%231.html",
                      "--set-value", "3", "{test_files_url}/../../../../../Add-ons/ActionUIAddOnTestApp/Resources/Sample.pdf",
                      "--wait-for-log", "WebView not going to https://example.com/inside-module-style-fetched-storage from the file it shows",
                      WEB_WAIT_MS,
                      "--wait-for-log", "WebView not going to https://example.com/window from the file it shows", "5000",
                      "--delay", "3000", "--forbid-log", "preview: not launching", "--forbid-log", "creating the element QuickLook",
                      "--forbid-log", "QuickLook: "],
    # A read-only Chat: a session's start, a question in a card, a thought that is unfolded, an answer with code, a list
    # and a link, a notice and a red error. It takes the space it is offered. No failure line.
    "Chat": ["520", "620", "--delay", "500", "--expect-width", "1", "520", "--expect-height", "1", "620",
             "--forbid-log", "creating the element Chat", "--forbid-log", "Chat: ", "--forbid-log", "RichText: "],
    # The same host and a Chat between people. The PNG shows three pictures without a click, all of the named server: Ann's first
    # message, the first one in Ann's text, and Ann's avatar beside it. Bo's message and the second one in the text name
    # example.com and wait for a click, and Bo has initials.
    "ChatImageOrigins": ["520", "720", "--configuration", IMAGE_ORIGIN_CONFIGURATION, "--delay", "4000",
                         "--forbid-log", "creating the element Chat", "--forbid-log", "Chat: ", "--forbid-log", "RichText: "],
    # A Diff in JSON from a server reads no file on a share or a device, whatever form the path has: the add-on asks
    # the trust policy about the full path Windows opens (two slashes become backslashes, NUL is \\.\NUL), so each
    # refusal names that path. The share (actionui-canary, CANARY_SHARE) is the one check_share_reads shares and
    # watches; 904 and 905 (a relative path and the current drive's root) are judged there with the current folder
    # on the share.
    "LessTrustedDiffShares": ["--delay", "4000"]
                             + [option for element in [901, 902]
                                for option in ["--expect-log", f"Not reading \\\\localhost\\actionui-canary\\old.txt "
                                                               f"for element {element}: less-trusted content reads no network"]]
                             + ["--expect-log", "Not reading \\\\?\\UNC\\localhost\\actionui-canary\\old.txt for element 903: "
                                                "less-trusted content reads no network",
                                "--expect-log", "Not reading \\\\.\\NUL for element 906: less-trusted content reads no network"],
}


def without_real_input(options):
    """The preview options with the real input ones (REAL_INPUT_OPTIONS, and their values) left out."""
    kept = []
    position = 0
    while position < len(options):
        count = REAL_INPUT_OPTIONS.get(options[position])
        if count is None:
            kept.append(options[position])
            position += 1
        else:
            position += 1 + count
    return kept


def sha256_of(path):
    """The file's SHA-256, as lowercase hex."""
    digest = hashlib.sha256()
    with open(path, "rb") as file:
        for block in iter(lambda: file.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def fetch_packages(work, findings):
    """Downloads and extracts WINUI_PACKAGES into work/packages/<id>/ (kept between runs). Every
    archive, downloaded or kept, must match its WINUI_PACKAGE_SHA256 value before it is used; one that
    does not is deleted and the fetch fails. Returns {id: folder}."""
    folders = {}
    packages = work / "packages"
    packages.mkdir(parents=True, exist_ok=True)
    for package_id, version in WINUI_PACKAGES.items():
        name = f"{package_id}.{version}"
        expected = WINUI_PACKAGE_SHA256.get(name)
        if expected is None:
            raise RuntimeError(f"no SHA-256 for {name} in WINUI_PACKAGE_SHA256")
        archive = packages / f"{name}.nupkg"
        folder = packages / name
        if archive.is_file():
            actual = sha256_of(archive)
            if actual != expected:
                archive.unlink()
                if folder.exists():
                    shutil.rmtree(folder)
                raise RuntimeError(f"the kept {archive.name} has SHA-256 {actual}, not {expected}; deleted")
        else:
            url = f"https://api.nuget.org/v3-flatcontainer/{package_id}/{version}/{name}.nupkg"
            partial = archive.with_suffix(".partial")
            urllib.request.urlretrieve(url, partial)
            actual = sha256_of(partial)
            if actual != expected:
                partial.unlink()
                raise RuntimeError(f"the downloaded {archive.name} has SHA-256 {actual}, not {expected}")
            partial.replace(archive)
            if folder.exists():
                shutil.rmtree(folder)
        if not folder.exists():
            # Extracted beside the folder and renamed, so an interrupted run leaves no half folder
            # for the next run to reuse.
            extracting = folder.with_name(folder.name + ".extracting")
            if extracting.exists():
                shutil.rmtree(extracting)
            with zipfile.ZipFile(archive) as zipped:
                zipped.extractall(extracting)
            extracting.replace(folder)
        folders[package_id] = folder
    findings.append("packages (SHA-256 checked): " + ", ".join(f"{key} {value}" for key, value in WINUI_PACKAGES.items()))
    return folders


def newest_winmd_files(folders):
    """Every .winmd under the packages' metadata folders and directly in lib/ (WebView2); where the
    same file name is in several version folders (metadata/10.0.17763.0/...), the one in the
    highest version."""
    def version_key(path):
        return [int(part) if part.isdigit() else -1 for part in path.parent.name.split(".")]
    chosen = {}
    for folder in folders.values():
        candidates = list((folder / "metadata").rglob("*.winmd")) if (folder / "metadata").is_dir() else []
        candidates += list((folder / "lib").glob("*.winmd")) if (folder / "lib").is_dir() else []
        for winmd in sorted(candidates):
            current = chosen.get(winmd.name)
            if current is None or version_key(winmd) > version_key(current):
                chosen[winmd.name] = winmd
    return sorted(chosen.values())


def msvc_environment(arch, results):
    """The environment of the newest Visual Studio's developer prompt for `arch`
    (vcvarsall.bat x64 or arm64), and the vcvarsall.bat path."""
    program_files_x86 = os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)")
    vswhere = Path(program_files_x86) / "Microsoft Visual Studio" / "Installer" / "vswhere.exe"
    install = capture([str(vswhere), "-latest", "-products", "*", "-property", "installationPath"])
    lines = install.splitlines()
    vcvars = Path(lines[-1].strip() if lines else "") / "VC" / "Auxiliary" / "Build" / "vcvarsall.bat"
    if not vcvars.is_file():
        raise RuntimeError(f"no vcvarsall.bat (vswhere said: {install!r})")
    script = results / "vcvars-environment.bat"
    script.write_text(f'@call "{vcvars}" {arch} >nul\r\n@set\r\n', encoding="ascii")
    completed = subprocess.run(["cmd", "/c", str(script)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                               text=True, timeout=300)
    environment = {}
    for line in completed.stdout.splitlines():
        if "=" in line and not line.startswith("="):
            key, value = line.split("=", 1)
            environment[key] = value
    if "INCLUDE" not in environment:
        raise RuntimeError(f"{vcvars} {arch} gave no INCLUDE")
    return environment, vcvars


def resolve_tool(name, env):
    """`name` looked up on env's Path: Windows looks a bare program name up on this process's PATH,
    not on the child's."""
    resolved = shutil.which(name, path=env.get("Path") or env.get("PATH") or "")
    return resolved if resolved else name


def generate_projection(folders, work, msvc, results, summary):
    """Runs cppwinrt.exe over the Windows SDK and the packages' metadata into work/generated,
    unless a projection from the same inputs is already there. Returns the folder or None."""
    generated = work / "generated"
    stamp = generated / "inputs.json"
    inputs = {"packages": WINUI_PACKAGES, "windows_sdk": msvc.get("WindowsSDKVersion", "")}
    if stamp.is_file() and json.loads(stamp.read_text(encoding="utf-8")) == inputs:
        summary["findings"].append("C++/WinRT projection: reused (same packages and Windows SDK)")
        return generated
    if generated.exists():
        shutil.rmtree(generated)
    winmds = newest_winmd_files(folders)
    command = [folders["microsoft.windows.cppwinrt"] / "bin" / "cppwinrt.exe", "-input", "sdk"]
    for winmd in winmds:
        command += ["-input", winmd]
    command += ["-output", generated]
    step = run_step("shim-cppwinrt", command, results, msvc, cwd=work, timeout=900)
    summary["steps"].append(step)
    if step["status"] != 0:
        return None
    stamp.write_text(json.dumps(inputs, indent=2) + "\n", encoding="utf-8")
    summary["findings"].append(f"C++/WinRT projection: generated from {len(winmds)} winmd files and the Windows SDK")
    return generated


def install_runtime(folders, arch, results):
    msix_folder = folders["microsoft.windowsappsdk.runtime"] / "tools" / "MSIX" / f"win10-{arch}"
    lines = ["$ErrorActionPreference = 'Stop'"]
    for name in WINUI_RUNTIME_MSIX:
        lines.append(f"Write-Output 'Add-AppxPackage {name}'")
        # A higher version already installed (0x80073D06: Windows updated the runtime) serves this one too: the
        # runtime keeps its interface within a major version.
        lines.append(f"try {{ Add-AppxPackage -Path '{msix_folder / name}' -ForceApplicationShutdown }} catch {{ "
                     "if ($_.Exception.HResult -eq -2147009274 -or \"$_\" -match '0x80073D06') "
                     "{ Write-Output '  a higher version is installed; kept' } else { throw } }")
    lines.append("Get-AppxPackage -Name '*WindowsAppRuntime*' | Format-Table -AutoSize Name, Version, Architecture")
    script = results / "install-runtime.ps1"
    script.write_text("\r\n".join(lines) + "\r\n", encoding="utf-8")
    return run_step("shim-runtime", ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script],
                    results, dict(os.environ), cwd=results, timeout=600)


# The WebView2 runtime's registration (its EdgeUpdate client), and Microsoft's installer for it (the
# evergreen bootstrapper). Windows 11 ships the runtime; Windows Server does not.
WEBVIEW2_RUNTIME_KEY = r"SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}"
WEBVIEW2_BOOTSTRAPPER = "https://go.microsoft.com/fwlink/p/?LinkId=2124703"


POWERSHELL = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32" / "WindowsPowerShell" / "v1.0" / "powershell.exe"


def microsoft_signature(path):
    """Whether Windows finds a valid Authenticode signature on `path` made by Microsoft Corporation.
    Returns (True or False, what Windows said: the status and the signer's name)."""
    # The path goes in through the environment, so no quoting of it reaches PowerShell. The signer's
    # name comes one part per line, with a value that holds a comma quoted, so the organization is
    # compared as a whole line: text such as "O=Microsoft Corporation" inside another part cannot match.
    script = ("$s = Get-AuthenticodeSignature -LiteralPath $env:ACTIONUI_SIGNED_FILE; "
              "Write-Output $s.Status; "
              "if ($s.SignerCertificate) { Write-Output $s.SignerCertificate.SubjectName.Decode("
              "[System.Security.Cryptography.X509Certificates.X500DistinguishedNameFlags]::UseNewLines) }")
    if not path.is_file():
        return False, "no such file"
    # Without PSModulePath: when this script runs under PowerShell 7 (as on CI), Windows PowerShell would
    # inherit 7's module folders and fail to load 7's copy of the module that has Get-AuthenticodeSignature.
    env = {key: value for key, value in os.environ.items() if key.upper() != "PSMODULEPATH"}
    env["ACTIONUI_SIGNED_FILE"] = str(path)
    try:
        completed = subprocess.run([str(POWERSHELL), "-NoProfile", "-NonInteractive", "-Command", script],
                                   env=env, capture_output=True, text=True, errors="replace", timeout=120)
    except (OSError, subprocess.TimeoutExpired) as error:
        return False, f"Get-AuthenticodeSignature did not run: {error}"
    lines = [line.strip() for line in completed.stdout.splitlines() if line.strip()]
    status = lines[0] if lines else ""
    name = lines[1:]
    signed = completed.returncode == 0 and status == "Valid" and "O=Microsoft Corporation" in name
    said = f"{status or 'no status'}, signer {', '.join(name) or 'none'}"
    if not signed and completed.stderr.strip():
        said += f" (PowerShell: {' '.join(completed.stderr.split())[:300]})"
    return signed, said


def webview2_runtime_version():
    """The installed WebView2 runtime's version, from the registry (per machine or per user), or None."""
    import winreg
    places = [(winreg.HKEY_LOCAL_MACHINE, winreg.KEY_WOW64_32KEY), (winreg.HKEY_LOCAL_MACHINE, winreg.KEY_WOW64_64KEY),
              (winreg.HKEY_CURRENT_USER, 0)]
    for root, view in places:
        try:
            with winreg.OpenKey(root, WEBVIEW2_RUNTIME_KEY, 0, winreg.KEY_READ | view) as key:
                version, _ = winreg.QueryValueEx(key, "pv")
        except OSError:
            continue
        if version and version != "0.0.0.0":
            return version
    return None


def ensure_webview2_runtime(work, results, findings):
    """Installs the WebView2 runtime when it is missing (the WebView previews need it). Returns the
    installer's step, or None when the runtime was there."""
    version = webview2_runtime_version()
    if version:
        findings.append(f"WebView2 runtime {version}")
        return None
    installer = work / "MicrosoftEdgeWebview2Setup.exe"
    started = time.monotonic()
    try:
        urllib.request.urlretrieve(WEBVIEW2_BOOTSTRAPPER, installer)
    except Exception as error:  # the download failed
        findings.append(f"no WebView2 runtime, and its installer did not download: {error}")
        return {"step": "webview2-runtime", "status": 1, "seconds": round(time.monotonic() - started, 1),
                "note": "download failed", "log": ""}
    # Run only when Microsoft signed it: the address is a redirect, and the file is a program run as is.
    signed, said = microsoft_signature(installer)
    findings.append(f"WebView2 installer signature: {said}")
    if not signed:
        installer.unlink(missing_ok=True)
        findings.append("no WebView2 runtime: its installer is not signed by Microsoft; not run")
        return {"step": "webview2-runtime", "status": 1, "seconds": round(time.monotonic() - started, 1),
                "note": "installer not signed by Microsoft", "log": ""}
    step = run_step("webview2-runtime", [installer, "/silent", "/install"], results, dict(os.environ), cwd=work,
                    timeout=600)
    findings.append(f"WebView2 runtime installed: {webview2_runtime_version() or 'not found after installing'}")
    return step


# The shim's precompiled header: ShimPrecompiled.h (the system and C++/WinRT headers), compiled from
# ShimPrecompiled.cpp; every other source uses it, forced in before its first line.
SHIM_PCH_HEADER = "ShimPrecompiled.h"
SHIM_PCH_SOURCE = "ShimPrecompiled.cpp"
# Headers of the shim's own, any of which a source may include (ShimInternal.h, ActionUIWinUIShim.h, and any
# header added later): a change to one compiles every source again.
SHIM_HEADER_FOLDERS = [SHIM_DIR / "src", SHIM_DIR / "include"]


def file_digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def local_includes(source):
    """The files a source includes by a quoted name that are in its own folder (Symbols.cpp's generated table)."""
    found = []
    for name in re.findall(r'^\s*#\s*include\s+"([^"]+)"', source.read_text(encoding="utf-8", errors="replace"), re.M):
        path = source.parent / name
        if path.is_file() and path.name not in (SHIM_PCH_HEADER, "ShimInternal.h"):
            found.append(path)
    return found


def build_shim_objects(objects, flags, msvc, results, summary):
    """Compiles the shim's sources into `objects`: the precompiled header when it or the flags changed, then each
    source whose text, local includes, the shared headers or the precompiled header changed (by content, not by
    date: a file edited while a run builds would look older than its object). Returns the compile step (status 0
    with nothing to do)."""
    objects.mkdir(parents=True, exist_ok=True)
    src = SHIM_DIR / "src"
    state_file = objects / "build-state.json"
    try:
        state = json.loads(state_file.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        state = {}
    if not isinstance(state, dict) or not isinstance(state.get("sources"), dict):
        state = {}
    # The packages name the C++/WinRT projection's inputs (generate_projection): its folder's path is in the flags,
    # its content is not.
    flags_key = hashlib.sha256(json.dumps([str(flag) for flag in flags] + [msvc.get("VCToolsVersion", ""),
                                          msvc.get("WindowsSDKVersion", ""), WINUI_PACKAGES],
                                          sort_keys=True).encode()).hexdigest()
    if state.get("flags") != flags_key:
        # Other flags or another compiler: nothing kept is of use.
        shutil.rmtree(objects)
        objects.mkdir(parents=True)
        state = {"flags": flags_key, "sources": {}}
    pch = objects / "ShimPrecompiled.pch"
    pch_key = hashlib.sha256((file_digest(src / SHIM_PCH_HEADER) + file_digest(src / SHIM_PCH_SOURCE)).encode()).hexdigest()
    if state.get("pch") != pch_key or not pch.is_file() or not (objects / "ShimPrecompiled.obj").is_file():
        # Forgotten before the compile, so a run that fails or is stopped part way leaves nothing taken as built.
        state.pop("pch", None)
        state_file.write_text(json.dumps(state), encoding="utf-8")
        command = [resolve_tool("cl", msvc), "/c"] + flags + [f"/Yc{SHIM_PCH_HEADER}", f"/Fp{pch}",
                                                              f"/Fo{objects}\\", src / SHIM_PCH_SOURCE]
        step = run_step("shim-pch", command, results, msvc, cwd=objects)
        summary["steps"].append(step)
        if step["status"] != 0:
            return step
        state["pch"] = pch_key
        state["sources"] = {}
        state_file.write_text(json.dumps(state), encoding="utf-8")
    shared_headers = [path for folder in SHIM_HEADER_FOLDERS for path in sorted(folder.glob("*.h"))]
    shared = hashlib.sha256("".join([pch_key] + [file_digest(path) for path in shared_headers]).encode()).hexdigest()
    sources = [path for path in sorted(src.glob("*.cpp")) if path.name != SHIM_PCH_SOURCE]
    keys = {}
    for source in sources:
        parts = [shared, file_digest(source)] + [file_digest(path) for path in local_includes(source)]
        keys[source.name] = hashlib.sha256("".join(parts).encode()).hexdigest()
    # Objects of sources that are gone would be linked in.
    for old in objects.glob("*.obj"):
        if old.stem != Path(SHIM_PCH_SOURCE).stem and not (src / (old.stem + ".cpp")).is_file():
            old.unlink()
    stale = [source for source in sources
             if state["sources"].get(source.name) != keys[source.name] or not (objects / (source.stem + ".obj")).is_file()]
    if not stale:
        step = {"step": "shim-build", "status": 0, "seconds": 0.0, "note": f"0 of {len(sources)} files: up to date",
                "log": ""}
        summary["steps"].append(step)
        return step
    # Forgotten before the compile (as the precompiled header): an object left by a failed or stopped compile
    # is never taken as built, even when the source goes back to the text it was recorded with.
    for source in stale:
        state["sources"].pop(source.name, None)
    state_file.write_text(json.dumps(state), encoding="utf-8")
    command = [resolve_tool("cl", msvc), "/c", "/MP"] + flags + [f"/Yu{SHIM_PCH_HEADER}", f"/FI{SHIM_PCH_HEADER}",
                                                                 f"/Fp{pch}", f"/Fo{objects}\\"] + stale
    step = run_step("shim-build", command, results, msvc, cwd=objects)
    step["note"] = f"{len(stale)} of {len(sources)} files {step['note']}".rstrip()
    summary["steps"].append(step)
    if step["status"] == 0:
        for source in stale:
            state["sources"][source.name] = keys[source.name]
        state_file.write_text(json.dumps(state), encoding="utf-8")
    return step


def check_shim(results, install, swift=False, quick=False, mcp_package=False, actionui_package=False, part="all"):
    """The shim and its C smoke test; with `swift`, then the Swift package (windowsPackage) and its
    smoke test, ActionUIWinUISmoke, linked against the shim just built (with `quick`, only the builds and
    the smoke and MCP tests; with `mcp_package` and `actionui_package`, also those packages: check_swift_smoke)."""
    arch = windows_arch()
    name = ("WinUI shim and renderer build and drive a window from C and Swift" if swift
            else "WinUI shim builds and drives a window from C")
    if quick:
        name += " (quick: no previews, no language or app checks)"
    elif swift and part != "all":
        name += f" ({part})"
    summary = {"name": name, "environment": environment_facts(), "steps": [], "findings": [], "passed": False}
    findings = summary["findings"]

    def finish(passed):
        summary["passed"] = passed
        write_summary(results, summary)
        return 0 if passed else 1

    def failed_step(step):
        summary["errors"] = first_errors(results / step["log"])
        return finish(False)

    if platform.system() != "Windows":
        findings.append("not Windows: the shim builds on Windows only")
        return finish(False)
    work = SHIM_WORK
    work.mkdir(parents=True, exist_ok=True)
    started = time.monotonic()
    try:
        folders = fetch_packages(work, findings)
    except Exception as error:  # a download or an archive failed
        findings.append(f"fetching the NuGet packages failed: {error}")
        return finish(False)
    summary["steps"].append({"step": "shim-fetch", "status": 0, "seconds": round(time.monotonic() - started, 1),
                             "note": f"{len(folders)} packages", "log": ""})
    try:
        msvc, vcvars = msvc_environment(arch, results)
    except Exception as error:
        findings.append(f"no MSVC environment: {error}")
        return finish(False)
    findings.append(f"MSVC {msvc.get('VCToolsVersion', '?')} ({vcvars} {arch}), Windows SDK "
                    f"{msvc.get('WindowsSDKVersion', '?').strip(chr(92))}")

    generated = generate_projection(folders, work, msvc, results, summary)
    if generated is None:
        return failed_step(summary["steps"][-1])

    # The symbol outlines compiled into the shim (Scripts/prepare-windows-symbols.py, which needs fontTools).
    step = run_step("symbols-fonttools", [sys.executable, "-m", "pip", "install", "--quiet", "fonttools"], results,
                    dict(os.environ))
    summary["steps"].append(step)
    if step["status"] != 0:
        return failed_step(step)
    step = run_step("symbols-prepare", [sys.executable, REPO_DIR / "Scripts" / "prepare-windows-symbols.py"], results,
                    dict(os.environ))
    summary["steps"].append(step)
    if step["status"] != 0:
        return failed_step(step)

    # Kept between runs (the objects and the precompiled header in out/obj): a run compiles only what changed.
    out = work / arch
    out.mkdir(parents=True, exist_ok=True)
    foundation = folders["microsoft.windowsappsdk.foundation"]
    includes = [f"/I{generated}", f"/I{SHIM_DIR / 'include'}", f"/I{SHIM_DIR / 'src'}"]
    includes += [f"/I{folder / 'include'}" for folder in folders.values() if (folder / "include").is_dir()]
    # The shim's resources (Shim/resources/Shim.rc: the blank cursor), compiled for the linker to put in the DLL.
    resources = out / "Shim.res"
    step = run_step("shim-resources", [resolve_tool("rc", msvc), "/nologo", f"/fo{resources}",
                                       SHIM_DIR / "resources" / "Shim.rc"], results, msvc, cwd=SHIM_DIR / "resources")
    summary["steps"].append(step)
    if step["status"] != 0:
        return failed_step(step)
    flags = ["/nologo", "/std:c++20", "/EHsc", "/permissive-", "/MD", "/O1", "/bigobj", "/utf-8", "/W3", "/WX",
             "/DNOMINMAX"] + includes
    step = build_shim_objects(out / "obj", flags, msvc, results, summary)
    if step["status"] != 0:
        return failed_step(step)
    command = [resolve_tool("link", msvc), "/nologo", "/DLL", f"/OUT:{out / 'ActionUIWinUIShim.dll'}",
               f"/IMPLIB:{out / 'ActionUIWinUIShim.lib'}"] + sorted((out / "obj").glob("*.obj")) + [resources,
               "windowsapp.lib", "user32.lib", "ole32.lib", "shell32.lib",
               foundation / "lib" / "native" / arch / "Microsoft.WindowsAppRuntime.Bootstrap.lib"]
    step = run_step("shim-link", command, results, msvc, cwd=out)
    summary["steps"].append(step)
    if step["status"] != 0:
        return failed_step(step)

    tests = SHIM_DIR / "Tests"
    command = [resolve_tool("cl", msvc), "/nologo", "/std:c11", "/W4", "/WX", "/utf-8", f"/I{SHIM_DIR / 'include'}",
               tests / "ShimSmokeTest.c", f"/Fe{out / 'ShimSmokeTest.exe'}", f"/Fo{out}\\",
               "/link", out / "ActionUIWinUIShim.lib", "/MANIFEST:EMBED",
               f"/MANIFESTINPUT:{tests / 'ShimSmokeTest.exe.manifest'}"]
    step = run_step("smoke-build", command, results, msvc, cwd=out)
    summary["steps"].append(step)
    if step["status"] != 0:
        return failed_step(step)
    bootstrap = foundation / "runtimes" / f"win-{arch}" / "native" / "Microsoft.WindowsAppRuntime.Bootstrap.dll"
    # WinUI's WebView2 loads WebView2's WinRT component (the loader linked in) from the program's
    # folder, where an app's build puts it.
    webview_core = folders["microsoft.web.webview2"] / "runtimes" / f"win-{arch}" / "native_uap" / WEBVIEW2_CORE
    # The two Microsoft DLLs every program and the library package carry: copied only when Microsoft
    # signed them.
    for dll in [bootstrap, webview_core]:
        signed, said = microsoft_signature(dll)
        findings.append(f"{dll.name} signature: {said}")
        if not signed:
            findings.append(f"{dll.name} ({dll}) is not signed by Microsoft or is missing; not copied")
            return finish(False)
        shutil.copy2(dll, out / dll.name)

    if install:
        step = install_runtime(folders, arch, results)
        summary["steps"].append(step)
        if step["status"] != 0:
            return failed_step(step)
        # Not fatal: without it only the WebView previews fail, and say why.
        step = ensure_webview2_runtime(work, results, findings)
        if step is not None:
            summary["steps"].append(step)

    png = results / "shim-smoke.png"
    step = run_step("smoke-test", [out / "ShimSmokeTest.exe", png], results, dict(os.environ), cwd=out,
                    timeout=SMOKE_TIMEOUT_SECONDS)
    summary["steps"].append(step)
    findings += [line for line in (results / step["log"]).read_text(encoding="utf-8", errors="replace").splitlines()
                 if line.startswith("smoke:")]
    findings.append(f"ActionUIWinUIShim.dll: {(out / 'ActionUIWinUIShim.dll').stat().st_size} bytes")
    if not (step["status"] == 0 and png.is_file() and png.stat().st_size > 0):
        return finish(False)
    if not swift:
        return finish(True)
    # What a C++ host that runs its own WinUI application builds with: the projection's and the packages'
    # headers, the bootstrapper's import library.
    host_build = {"includes": includes,
                  "libraries": ["windowsapp.lib", "user32.lib", "ole32.lib",
                                foundation / "lib" / "native" / arch / "Microsoft.WindowsAppRuntime.Bootstrap.lib"],
                  # For every package's notices.
                  "licenses": third_party_licenses(folders)}
    return finish(check_swift_smoke(out, bootstrap, results, summary, msvc, host_build, quick, mcp_package,
                                    actionui_package, part))


def check_viewer(shim_out, bin_path, results, summary, env):
    """Builds Apps/ActionUIViewer's Windows program (its own package, as on Linux) with the shim's import
    library, puts the shim's DLL, the bootstrapper, WebView2's Core DLL and the programs' manifest beside it,
    and runs it: a preview test file saved with --screenshot (exit 0, a PNG), and a file that cannot be
    loaded (exit 65, its error window saved), each as a path and from a web server on this computer. True when
    all answered so."""
    scratch = ["--scratch-path", str(REPO_DIR / ".build" / "ci-windows-viewer"), "--manifest-cache", "none"]
    package = ["--package-path", str(REPO_DIR / "Apps" / "ActionUIViewer")]
    step = run_step("viewer-build", ["swift", "build"] + package + scratch + ["-Xswiftc", f"-L{shim_out}"], results, env)
    summary["steps"].append(step)
    if step["status"] != 0:
        summary["errors"] = first_errors(results / step["log"])
        return False
    if fails_on_warnings(step, results, summary):
        return False
    shown = capture(["swift", "build"] + package + scratch + ["--show-bin-path"]).splitlines()
    viewer_bin = Path(shown[-1].strip()) if shown else Path()
    viewer = viewer_bin / "ActionUIViewer.exe"
    if not viewer.is_file():
        summary["findings"].append(f"viewer: no ActionUIViewer.exe in {viewer_bin}")
        return False
    for name in ["ActionUIWinUIShim.dll", "Microsoft.WindowsAppRuntime.Bootstrap.dll", WEBVIEW2_CORE]:
        shutil.copy2(bin_path / name, viewer_bin / name)
    shutil.copy2(REPO_DIR / "ActionUIWinUI" / "Apps" / "Smoke" / "ActionUIWinUISmoke.exe.manifest",
                 viewer_bin / "ActionUIViewer.exe.manifest")
    passed = True
    ui_file = REPO_DIR / "ActionUIWinUI" / "Apps" / "Preview" / "TestFiles" / "Controls.json"
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0),
                                             functools.partial(QuietFiles, directory=str(ui_file.parent)))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    address = f"http://127.0.0.1:{server.server_port}"
    runs = [("viewer-controls", ui_file, 0), ("viewer-missing", results / "no-such-file.json", 65),
            ("viewer-web", f"{address}/{ui_file.name}", 0), ("viewer-web-missing", f"{address}/no-such-file.json", 65)]
    for name, source, expected in runs:
        png = results / f"{name}.png"
        step = run_step(name, [viewer, source, "--screenshot", png], results, env, cwd=viewer_bin,
                        timeout=SMOKE_TIMEOUT_SECONDS)
        summary["steps"].append(step)
        answered = step["status"] == expected and png.is_file() and png.stat().st_size > 0
        if name == "viewer-missing":
            # The window says it in a short sentence with the file's name, not the raw error and its path.
            sentence = 'shows: The file "no-such-file.json" was not found.'
            if sentence not in (results / step["log"]).read_text(encoding="utf-8", errors="replace"):
                summary["findings"].append(f"{name}: the window did not show the expected sentence")
                answered = False
        summary["findings"].append(f"{name}: exit {step['status']}, "
                                   f"{'a PNG' if png.is_file() else 'no PNG'} ({'as expected' if answered else 'NOT as expected'})")
        # The exit code is the answer, not the step's failure.
        step["status"] = 0 if answered else (step["status"] or 1)
        passed = passed and answered
    server.shutdown()
    server.server_close()
    return passed


def check_demo(shim_out, bin_path, results, summary, env, msvc, licenses):
    """Builds ActionUIWinUI/Apps/Demo's program, the test app's counterpart (its own package, as on Linux), with
    the shim's import library, makes its folder (make_demo_package: the program, the DLLs it loads, and its resources
    and assets where a Windows app keeps them), and runs it from that folder, with only the folder and Windows' own
    on PATH and an empty current folder, as the Linux demo's tests do: the launcher, JSON files with and without an
    action (which must change the window; an alert, a confirmation dialog, a modal and a toast must show), add-on
    elements (RichText must be registered: its Markdown changes the window), JSON that cannot be loaded, and bad
    arguments. True when each run answered as expected."""
    scratch = ["--scratch-path", str(REPO_DIR / ".build" / "ci-windows-demo"), "--manifest-cache", "none"]
    package = ["--package-path", str(REPO_DIR / "ActionUIWinUI" / "Apps" / "Demo")]
    step = run_step("demo-build", ["swift", "build"] + package + scratch + ["-Xswiftc", f"-L{shim_out}"], results, env)
    summary["steps"].append(step)
    if step["status"] != 0:
        summary["errors"] = first_errors(results / step["log"])
        return False
    if fails_on_warnings(step, results, summary):
        return False
    shown = capture(["swift", "build"] + package + scratch + ["--show-bin-path"]).splitlines()
    demo_bin = Path(shown[-1].strip()) if shown else Path()
    built = demo_bin / "ActionUIWinUIDemo.exe"
    if not built.is_file():
        summary["findings"].append(f"demo: no ActionUIWinUIDemo.exe in {demo_bin}")
        return False
    folder = make_demo_package(built, bin_path, summary, msvc, licenses)
    if folder is None:
        return False
    demo = folder / "ActionUIWinUIDemo.exe"
    # The folder's own DLLs, not the toolchain's: the Swift runtime is not on PATH.
    system_root = os.environ.get("SystemRoot", r"C:\Windows")
    run_env = {key: value for key, value in env.items() if key.upper() != "PATH"}
    run_env["PATH"] = f"{folder};{system_root}\\System32;{system_root}"
    run_folder = results / "demo-run"
    shutil.rmtree(run_folder, ignore_errors=True)
    run_folder.mkdir(parents=True)
    bad = results / "demo-bad"
    bad.mkdir(exist_ok=True)
    (bad / "Bad.json").write_text("{", encoding="utf-8")
    empty = results / "demo-empty"
    empty.mkdir(exist_ok=True)
    # One file name in two folders, so the window title is the same and only the JSON differs: without the add-on,
    # both show the same placeholder.
    samples = {}
    for name, markdown in [("demo-richtext-empty", ""), ("demo-richtext-text", "# A heading")]:
        samples[name] = results / name
        samples[name].mkdir(exist_ok=True)
        (samples[name] / "Sample.json").write_text(
            '{"type": "RichText", "id": 1, "properties": {"markdown": "' + markdown + '", "frame": {"width": 320, "height": 200}}}',
            encoding="utf-8")
    # (name, arguments, expected exit status, whether a PNG is expected)
    # Without --resources the demo finds its JSON files in its folder's Resources folder and its images in the Assets
    # folder beside the program (demo-button shows the Orb asset).
    runs = [
        ("demo-launcher", [], 0, True),
        ("demo-button", ["--open", "Button"], 0, True),
        ("demo-list-empty", ["--open", "List"], 0, True),
        ("demo-list", ["--open", "List", "--action", "list.demo.load"], 0, True),
        ("demo-richtext", ["--open", "RichText"], 0, True),
        ("demo-richtext-empty", ["--resources", samples["demo-richtext-empty"], "--open", "Sample"], 0, True),
        ("demo-richtext-text", ["--resources", samples["demo-richtext-text"], "--open", "Sample"], 0, True),
        ("demo-diff", ["--open", "Diff"], 0, True),
        ("demo-chat", ["--open", "Chat"], 0, True),
        ("demo-chat-agentic", ["--open", "Chat.agentic"], 0, True),
        # The demo's HostSurface client draws into the surface (a color and no trail at first).
        ("demo-hostsurface", ["--open", "HostSurface"], 0, True),
        # listStyle and the row styling: the rows' background, lines, insets and the card.
        ("demo-list-styling", ["--open", "List.styling"], 0, True),
        # tint: a tinted bordered button's title in the tint, a prominent one filled with it.
        ("demo-tint", ["--open", "View.tint"], 0, True),
        ("demo-alert-none", ["--open", "Alert"], 0, True),
        ("demo-alert", ["--open", "Alert", "--action", "demo.showAlert"], 0, True),
        ("demo-alert-confirmation", ["--open", "Alert", "--action", "demo.showConfirmation"], 0, True),
        ("demo-sheet-none", ["--open", "Sheet"], 0, True),
        ("demo-modal", ["--open", "Sheet", "--action", "sheet.demo.presentModal.sheet"], 0, True),
        ("demo-toast-none", ["--open", "Toast"], 0, True),
        ("demo-toast", ["--open", "Toast", "--action", "demo.showToastUndo"], 0, True),
        ("demo-bad", ["--resources", bad, "--open", "Bad"], 65, True),
        ("demo-unknown", ["--open", "NoSuchSample"], 66, False),
        ("demo-empty", ["--resources", empty], 66, False),
        ("demo-arguments", ["--frobnicate"], 64, False),
        ("demo-action-alone", ["--action", "list.demo.load"], 64, False),
    ]
    passed = True
    for name, arguments, expected, wants_png in runs:
        png = results / f"{name}.png"
        png.unlink(missing_ok=True)
        step = run_step(name, [demo] + arguments + (["--screenshot", png] if wants_png else []), results, run_env,
                        cwd=run_folder, timeout=SMOKE_TIMEOUT_SECONDS)
        summary["steps"].append(step)
        answered = step["status"] == expected and (not wants_png or (png.is_file() and png.stat().st_size > 0))
        summary["findings"].append(f"demo {name}: exit {step['status']}"
                                   + (f", {'a PNG' if png.is_file() else 'no PNG'}" if wants_png else "")
                                   + f" ({'as expected' if answered else 'NOT as expected'})")
        # The exit code is the answer, not the step's failure.
        step["status"] = 0 if answered else (step["status"] or 1)
        passed = passed and answered
    # The screenshots of one window are the same from run to run, so a change shows the action or the add-on worked.
    for first, second, meaning in [("demo-list-empty", "demo-list", "list.demo.load changed nothing"),
                                   ("demo-richtext-empty", "demo-richtext-text",
                                    "the Markdown made no difference: RichText is not registered"),
                                   ("demo-alert-none", "demo-alert", "presentAlert showed no dialog"),
                                   ("demo-alert-none", "demo-alert-confirmation",
                                    "presentConfirmationDialog showed no dialog"),
                                   ("demo-sheet-none", "demo-modal", "presentModal showed no sheet"),
                                   ("demo-toast-none", "demo-toast", "presentToast showed no toast")]:
        first_png, second_png = results / f"{first}.png", results / f"{second}.png"
        if first_png.is_file() and second_png.is_file() and first_png.read_bytes() == second_png.read_bytes():
            summary["findings"].append(f"demo: {first}.png and {second}.png are the same: {meaning}")
            passed = False
    return passed


def make_demo_package(demo, bin_path, summary, msvc, licenses):
    """The demo as a Windows app's folder, which runs on a machine without the Swift toolchain, and its zip:

        actionui-demo-windows-<arch>/
          ActionUIWinUIDemo.exe and its manifest, and every DLL it loads that Windows does not have: the WinUI shim,
                          the Windows App SDK bootstrapper, the Swift runtime; and WebView2's WinRT component
          Resources/      the test app's JSON files and those of the add-ons that work on Windows (the program's
                          Resources folder, where ActionUI looks for an app's resources)
          Assets/         the test app's asset images, each named after its asset (Orb.imageset/orb.png: Orb.png), at
                          the top level, Windows' counterpart of the asset catalog
          LICENSE.txt, LICENSE-MaterialSymbols.txt, LICENSE-FluentSystemIcons.txt (the symbol outlines in the shim),
          LICENSE-WebView2.txt, LICENSE-WindowsAppSDK.txt, LICENSE-CppWinRT.txt, LICENSE-Swift.txt (third_party_licenses),
          LICENSE-RichText.txt, LICENSE-AsyncImageCache.txt, LICENSE-DiffView.txt, LICENSE-ChatView.txt
          SHA256SUMS.txt  every other file's SHA-256
        actionui-demo-windows-<arch>.zip and .zip.sha256

    The program is the debug build the checks run. The folder can be copied or unpacked anywhere; it needs the
    Windows App Runtime on the machine, and WebView2's runtime for web pages. Returns the folder, or None (with
    findings)."""
    findings = summary["findings"]
    swift_runtime = swift_runtime_folder(msvc)
    if swift_runtime is None:
        findings.append("demo package: no folder on PATH holds swiftCore.dll")
        return None
    # DLLs from three places only: the demo's build folder, the shim's (the shim, the bootstrapper and WebView2's
    # component, checked there) and the Swift runtime's. Earlier runs copied those three beside the program, and the
    # build folder is searched first: a copy left there would be shipped in place of this run's.
    for stale in ["ActionUIWinUIShim.dll", "Microsoft.WindowsAppRuntime.Bootstrap.dll", WEBVIEW2_CORE]:
        (demo.parent / stale).unlink(missing_ok=True)
    dlls, missing = dll_closure(demo, [demo.parent, bin_path, swift_runtime], msvc)
    system32 = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32"
    unknown = [name for name in missing if name not in WINDOWS_APP_RUNTIME_DLLS and not (system32 / name).is_file()]
    if unknown:
        findings.append("demo package: not in the build, the Swift runtime, Windows or the Windows App Runtime: "
                        f"{', '.join(unknown)}")
        return None
    checkouts = REPO_DIR / ".build" / "ci-windows-demo" / "checkouts"
    absent = [name for name in ADD_ON_LINKED_PACKAGES if not (checkouts / name / "LICENSE").is_file()]
    if absent:
        findings.append(f"demo package: no license of {', '.join(absent)} in {checkouts}")
        return None
    name = f"actionui-demo-windows-{windows_arch()}"
    output = REPO_DIR / ".build" / "ci-windows-package"
    package = output / name
    archive = output / f"{name}.zip"
    if not remove_package(package, archive, "demo package", findings):
        return None
    package.mkdir(parents=True)
    # The program is among the DLLs' closure (its first entry).
    for path in dlls + [bin_path / WEBVIEW2_CORE]:
        shutil.copy2(path, package / path.name)
    shutil.copy2(REPO_DIR / "ActionUIWinUI" / "Apps" / "Smoke" / "ActionUIWinUISmoke.exe.manifest",
                 package / "ActionUIWinUIDemo.exe.manifest")
    copy_demo_resources(package)
    shutil.copy2(REPO_DIR / "LICENSE.txt", package / "LICENSE.txt")
    if not copy_licenses(licenses, package, "demo package", findings):
        return None
    for linked in ADD_ON_LINKED_PACKAGES:
        # The text only: SwiftPM's checkouts are read-only, and a read-only copy could not be replaced.
        shutil.copyfile(checkouts / linked / "LICENSE", package / f"LICENSE-{linked}.txt")
    if not write_symbol_licenses(package, "demo package", summary):
        return None
    names = sorted(path.name for path in package.iterdir() if path.is_file())
    findings.append(f"demo package: {len(names)} files beside Resources and Assets: {', '.join(names)}")
    write_checksums(package, "demo package", summary)
    zip_package(package, archive, "demo package", findings)
    return package


def copy_demo_resources(folder):
    """The demo's JSON files into folder/Resources and its images into folder/Assets, `folder` being the program's:
    the test app's JSON files and those of the add-ons that work on Windows, and the first image of each of the test
    app's image sets, named after its asset (Windows' counterpart of the asset catalog)."""
    resources = folder / "Resources"
    shutil.copytree(REPO_DIR / "ActionUISwiftTestApp" / "Resources", resources)
    # The JSON files of the add-ons that work on Windows, as the Linux bundle has them: the others show only a
    # placeholder.
    add_on_resources = REPO_DIR / "Add-ons" / "ActionUIAddOnTestApp" / "Resources"
    for file in ["RichText.json", "RichText.remoteImages.json", "CachedImage.json", "Diff.json", "DiffSampleOld.txt",
                 "DiffSampleNew.txt", "QuickLook.files.json", "QuickLookSample.md", "QuickLookSample.csv", "HostSurface.json",
                 "Chat.json", "Chat.markdown.json", "Chat.modifierReturn.json", "Chat.agentic.json", "Chat.remoteImages.json"]:
        shutil.copy2(add_on_resources / file, resources / file)
    # The first image of each image set, named after its asset (Image assetName, Button assetImage).
    assets = folder / "Assets"
    assets.mkdir()
    for imageset in sorted((REPO_DIR / "ActionUISwiftTestApp" / "Assets.xcassets").glob("*.imageset")):
        images = sorted(path for path in imageset.iterdir() if path.suffix.lower() in (".png", ".svg", ".jpg", ".jpeg"))
        if images:
            shutil.copy2(images[0], assets / (imageset.stem + images[0].suffix.lower()))


def remove_package(package, archive, what, findings):
    """Removes an earlier package folder, read-only files included (os.remove refuses those on Windows), and its zip
    and checksum: a file left from it would be shipped again. True when nothing of it is left."""
    try:
        if package.exists():
            for path in package.rglob("*"):
                os.chmod(path, stat.S_IWRITE | stat.S_IREAD)
            shutil.rmtree(package)
        for old in [archive, archive.with_name(archive.name + ".sha256")]:
            old.unlink(missing_ok=True)
    except OSError as error:
        findings.append(f"{what}: the earlier package could not be removed (a program from it may be running): {error}")
        return False
    return True


def zip_package(package, archive, what, findings):
    """`package` zipped into `archive`, the folder inside it as the Linux tarballs have it, with `archive`.sha256
    beside it. Returns the zip's SHA-256."""
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as packed:
        for path in sorted(package.rglob("*")):
            if path.is_file():
                packed.write(path, f"{package.name}/{path.relative_to(package).as_posix()}")
    digest = sha256_of(archive)
    archive.with_name(archive.name + ".sha256").write_bytes(f"{digest}  {archive.name}\n".encode("utf-8"))
    findings.append(f"{what}: {archive} ({archive.stat().st_size} bytes), SHA-256 {digest}")
    return digest


# MARK: - Installing a package

# The scripts every package for users carries (ActionUIWinUI/Install): Install.cmd runs Install.ps1, which installs
# the package for the user from its install.json; Uninstall.ps1, installed with it, removes it; ActionUIInstall.psm1
# is what the two share. Install.cmd is at the top of the package and the rest in its setup folder: Explorer hides
# extensions, and a second "Install" beside it, a script Windows refuses by default, is the one a user may open.
INSTALL_FOLDER = REPO_DIR / "ActionUIWinUI" / "Install"
INSTALL_SCRIPTS = ["Install.cmd", "setup/Install.ps1", "setup/Uninstall.ps1", "setup/ActionUIInstall.psm1"]
# Microsoft's installer of the Windows App Runtime, the latest of the pinned version's major.minor channel, which
# Install.ps1 offers when the runtime is missing.
WINDOWS_APP_RUNTIME_INSTALLER = "https://aka.ms/windowsappsdk/{channel}/latest/windowsappruntimeinstall-{arch}.exe"
# Where Settings lists the current user's installed apps (Install.ps1 adds the package's entry there).
UNINSTALL_KEY = r"Software\Microsoft\Windows\CurrentVersion\Uninstall"
# The Visual C++ runtime DLLs the programs import (vcruntime140.dll, msvcp140.dll, ...), which a Windows that never
# had Visual Studio or a program that installed them lacks: each package carries them beside its programs, from
# Visual Studio's redistributable folder, as Microsoft allows (app-local deployment).
CRT_PREFIXES = ("vcruntime", "msvcp", "concrt")


def add_installer(package, description, contents):
    """The install scripts, setup/install.json and README.txt in `package`: `description` (id, name, folder, version,
    path, shortcuts, icon, notes) with the architecture, the publisher and the Windows App Runtime the programs need added;
    `contents`, lines telling what the package holds, start the README."""
    (package / "setup").mkdir()
    for name in INSTALL_SCRIPTS:
        shutil.copy2(INSTALL_FOLDER / Path(name).name, package / name)
    readme = [f"{description['name']} {description['version']} for Windows ({windows_arch()})", ""] + contents + [
        "",
        "To install it for yourself (no administrator rights needed), double-click Install.cmd. It copies the",
        f"programs to %LOCALAPPDATA%\\Programs\\{description['folder']}, puts their folder on your PATH, and adds an entry",
        "to Settings > Apps > Installed apps, from which you can uninstall it. To update, run the new version's",
        "Install.cmd: it replaces the installed version, also one that was unpacked there by hand.",
        "Options (a folder of your own, no PATH change) go after Install.cmd in a terminal. To list them:",
        "powershell -NoProfile -ExecutionPolicy Bypass -Command \"Get-Help .\\setup\\Install.ps1 -Detailed\"",
        "",
        "The programs need the Windows App Runtime "
        + WINUI_PACKAGES["microsoft.windowsappsdk.runtime"].rsplit(".", 1)[0]
        + " (Install.cmd offers Microsoft's installer when it is",
        "missing), and Microsoft Edge WebView2 Runtime for web pages, which Windows 11 has.",
        "",
        "The folder also runs where it is, without installing.",
        "",
        "If Windows warns about the programs or stops them",
        "-------------------------------------------------",
        "The programs, DLLs and scripts are not code-signed, so Windows cannot tell who made them. What to do",
        "depends on what it shows:",
        '- "Windows protected your PC": click More info, then Run anyway.',
        '- "The publisher could not be verified": click Run.',
        "- To avoid both, unblock the zip before you extract it: right-click it, Properties, check Unblock, OK. If",
        "  it is already extracted, delete the extracted folder, unblock the zip and extract it again.",
        "- The installed copies start without asking; programs run from this folder may ask.",
        "- Smart App Control blocked it: Windows has no exception for a single program. The programs run only with",
        "  Smart App Control off, for the whole PC (Windows Security, App & browser control). That lowers the PC's",
        "  protection, so decide whether it is worth it for you.",
        "- On a PC managed by a company or school, unsigned programs may be blocked. Ask its administrator.",
        '- "Running scripts is disabled on this system": a .ps1 file was started by itself. Double-click Install.cmd',
        "  instead.",
        "",
        "SHA256SUMS.txt, which Install.cmd checks, finds a damaged or partly unpacked package, not a deliberately",
        "changed one. Compare the zip with the .zip.sha256 published beside it, in PowerShell:",
        "    (Get-FileHash -Algorithm SHA256 <the zip>).Hash.ToLower()",
    ]
    # Windows line endings: Notepad shows them either way, other viewers only these.
    (package / "README.txt").write_bytes(("\r\n".join(readme) + "\r\n").encode("utf-8"))
    runtime = WINUI_PACKAGES["microsoft.windowsappsdk.runtime"]
    parts = runtime.split(".")
    full = dict(description)
    full.update({
        "architecture": windows_arch(),
        "publisher": "Abracode",
        # The framework package's version, four parts (2.7.0: 2.7.0.0).
        "windowsAppRuntime": ".".join((parts + ["0", "0", "0"])[:4]),
        "windowsAppRuntimeInstaller": WINDOWS_APP_RUNTIME_INSTALLER.format(channel=f"{parts[0]}.{parts[1]}",
                                                                           arch=windows_arch()),
    })
    (package / "setup" / "install.json").write_bytes((json.dumps(full, indent=2) + "\n").encode("utf-8"))


def copy_crt(programs, folder, msvc, what, findings):
    """The Visual C++ runtime DLLs `programs` (paths) import, directly or through one another, copied into `folder`
    from the Visual Studio redistributable folder of the build's architecture. False (with a finding) when one is
    not there."""
    redist = msvc.get("VCToolsRedistDir")
    crt = sorted(Path(redist, windows_arch()).glob("Microsoft.VC*.CRT")) if redist else []
    if not crt:
        findings.append(f"{what}: no Visual C++ runtime to carry (no Microsoft.VC*.CRT in {redist}\\{windows_arch()})")
        return False
    available = {path.name.lower(): path for path in crt[-1].iterdir() if path.suffix.lower() == ".dll"}
    copied = {}
    pending = list(programs)
    while pending:
        for name in dll_dependencies(pending.pop(), msvc):
            key = name.lower()
            if not key.startswith(CRT_PREFIXES) or key in copied:
                continue
            if key not in available:
                findings.append(f"{what}: {name} is not in {crt[-1]}")
                return False
            copied[key] = folder / available[key].name
            shutil.copy2(available[key], copied[key])
            pending.append(available[key])
    findings.append(f"{what}: the Visual C++ runtime from {crt[-1]}: {', '.join(sorted(path.name for path in copied.values()))}")
    return True


def user_path():
    """The current user's PATH as stored (its %NAMES% not expanded) and its registry type, or (None, None)."""
    import winreg
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, "Environment") as key:
            return winreg.QueryValueEx(key, "Path")
    except OSError:
        return None, None


def settings_entry_exists(entry_id):
    import winreg
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, f"{UNINSTALL_KEY}\\{entry_id}"):
            return True
    except OSError:
        return False


def settings_entry_location(entry_id):
    """The InstallLocation of the current user's Settings entry `entry_id`, or None."""
    import winreg
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, f"{UNINSTALL_KEY}\\{entry_id}") as key:
            return str(winreg.QueryValueEx(key, "InstallLocation")[0])
    except OSError:
        return None


# The NTFS stream Windows marks a downloaded file with (Mark of the Web).
ZONE_STREAM = "Zone.Identifier"


def has_zone_mark(path):
    """Whether the file `path` carries the downloaded-from-the-internet mark."""
    try:
        with open(f"{path}:{ZONE_STREAM}", "rb"):
            return True
    except OSError:
        return False


def check_install(package, what, probe, results, summary, accepted=(0,)):
    """Installs `package` with its Install.ps1 for the user running the checks, as a user does but into
    results/install-<package>/, runs `probe` (a program's path in the installation and its arguments; it must exit
    with a status in `accepted`) from there with only the installation's PATH folders and Windows' own on PATH, and
    uninstalls it with the installed Uninstall.ps1: the user's PATH must then be as it was, the Settings entry and the
    folder gone. It installs from a copy whose files carry the downloaded-from-the-internet mark, which the installed
    files must not. The folder it installs in holds an earlier version unpacked by hand, as the packages without an
    installer were installed: it must be gone afterwards. First, a copy of the package with one file changed must not install: this one is started with
    Install.cmd, as a double-click does, under Windows' default script policy, which refuses a .ps1 file.

    An installation an earlier check left (it stopped before uninstalling; its folder is named install-<package>) is
    removed first: with its Uninstall.ps1, or, when its results folder is gone (each VM run starts a new one), its
    Settings entry and PATH entries directly. Not run (a finding) where this user has an installation of the package
    of their own: its Settings entry is the one Install.ps1 would replace. True when each step went as expected."""
    findings = summary["findings"]
    description = json.loads((package / "setup" / "install.json").read_text(encoding="utf-8"))
    run = [POWERSHELL, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File"]
    # Without PSModulePath, as in microsoft_signature: under PowerShell 7 (as on CI), Windows PowerShell would inherit
    # 7's module folders and fail to load 7's copies of the modules the scripts use.
    ps_env = {key: value for key, value in os.environ.items() if key.upper() != "PSMODULEPATH"}
    left = settings_entry_location(description["id"])
    if left is not None and Path(left).name.lower() == f"install-{package.name}".lower():
        if (Path(left) / "setup" / "Uninstall.ps1").is_file():
            step = run_step(f"uninstall-left-{package.name}", run + [Path(left) / "setup" / "Uninstall.ps1"], results,
                            ps_env, cwd=results, timeout=300)
        else:
            # The installation's record is gone with its folder: its PATH folders are the package's, under that folder.
            quoted = [str(Path(left) / folder).replace("'", "''") for folder in description.get("path", [])]
            commands = [f"Import-Module '{str(INSTALL_FOLDER / 'ActionUIInstall.psm1').replace(chr(39), chr(39) * 2)}'"]
            commands += [f"Remove-UserPathEntry '{folder}'" for folder in quoted]
            commands.append(f"Remove-Item -LiteralPath 'HKCU:\\{UNINSTALL_KEY}\\{description['id']}' -Recurse -Force")
            step = run_step(f"remove-left-{package.name}", [POWERSHELL, "-NoProfile", "-NonInteractive",
                                                            "-ExecutionPolicy", "Bypass", "-Command", "; ".join(commands)],
                            results, ps_env, cwd=results, timeout=120)
        summary["steps"].append(step)
        findings.append(f"{what}: removed an installation an earlier check left in {left}: status {step['status']}")
    if settings_entry_exists(description["id"]):
        findings.append(f"{what}: install check not run: this user has {description['name']} installed")
        return True
    passed = True

    # A changed file: refused before anything is installed.
    changed = results / f"install-changed-{package.name}"
    shutil.rmtree(changed, ignore_errors=True)
    shutil.copytree(package, changed)
    with open(changed / "LICENSE.txt", "ab") as license_file:
        license_file.write(b"\n")
    refused_into = results / f"install-refused-{package.name}"
    shutil.rmtree(refused_into, ignore_errors=True)
    # The default policy (a CI machine may have another), which Windows PowerShell reads from this variable. The
    # script's own message tells that it ran; its standard input is empty, so Install.cmd's pause does not wait.
    default_policy = dict(ps_env, PSExecutionPolicyPreference="Restricted")
    step = run_step(f"install-changed-{package.name}", [changed / "Install.cmd", "-Destination", refused_into],
                    results, default_policy, cwd=results, timeout=300, stdin=subprocess.DEVNULL)
    summary["steps"].append(step)
    said = "SHA-256 differs" in (results / step["log"]).read_text(encoding="utf-8", errors="replace")
    refused = (step["status"] == 1 and said and not refused_into.exists()
               and not settings_entry_exists(description["id"]))
    findings.append(f"{what}: Install.cmd, a package with a changed file: "
                    f"{'refused' if refused else 'NOT refused, or Install.ps1 did not run'}")
    step["status"] = 0 if refused else (step["status"] or 1)
    passed = passed and refused
    shutil.rmtree(changed, ignore_errors=True)

    # Installed from a copy marked as downloaded, as Explorer marks every file it takes out of a downloaded zip: the
    # installed files must not carry the mark.
    marked = results / f"install-marked-{package.name}"
    shutil.rmtree(marked, ignore_errors=True)
    shutil.copytree(package, marked)
    for file in marked.rglob("*"):
        if file.is_file():
            with open(f"{file}:{ZONE_STREAM}", "w", encoding="ascii", newline="\r\n") as stream:
                stream.write("[ZoneTransfer]\nZoneId=3\n")
    path_before = user_path()
    destination = results / f"install-{package.name}"
    shutil.rmtree(destination, ignore_errors=True)
    # A version from before the installer, unpacked by hand: the package's program and its list, no install scripts.
    by_hand = destination / f"{package.name}-by-hand"
    program = description["icon"].replace("\\", "/")
    (by_hand / program).parent.mkdir(parents=True)
    (by_hand / program).write_bytes(b"an earlier version")
    (by_hand / "SHA256SUMS.txt").write_text(f"{hashlib.sha256(b'an earlier version').hexdigest()}  {program}\n",
                                            encoding="utf-8", newline="\n")
    step = run_step(f"install-{package.name}", run + [marked / "setup" / "Install.ps1", "-Destination", destination],
                    results, ps_env, cwd=results, timeout=600)
    summary["steps"].append(step)
    installed = step["status"] == 0 and (destination / "install-record.json").is_file()
    record = json.loads((destination / "install-record.json").read_text(encoding="utf-8")) if installed else {}
    added = record.get("path") or []
    findings.append(f"{what}: installed {len(record.get('files', []))} files, PATH entries added: {added or 'none'}, "
                    f"Settings entry: {'yes' if settings_entry_exists(description['id']) else 'NO'}"
                    if installed else f"{what}: Install.ps1 failed (status {step['status']})")
    findings.append(f"{what}: an earlier version unpacked by hand in the same folder: "
                    f"{'NOT removed' if by_hand.exists() else 'removed'}")
    passed = passed and installed and settings_entry_exists(description["id"]) and not by_hand.exists()
    if installed:
        still = [name for name in record.get("files", []) if has_zone_mark(destination / name)]
        findings.append(f"{what}: installed files marked as downloaded: {still[:5] if still else 'none'}"
                        + (f" and {len(still) - 5} more" if len(still) > 5 else ""))
        source_kept = has_zone_mark(marked / "LICENSE.txt")
        if not source_kept:
            findings.append(f"{what}: the package's own LICENSE.txt LOST its mark")
        passed = passed and not still and source_kept
    if installed:
        system_root = os.environ.get("SystemRoot", r"C:\Windows")
        probe_env = dict(os.environ, PATH=";".join(added + [f"{system_root}\\System32", system_root]))
        step = run_step(f"installed-{package.name}", [destination / probe[0]] + probe[1:], results, probe_env,
                        cwd=results, timeout=120)
        summary["steps"].append(step)
        findings.append(f"{what}: the installed {probe[0]} {' '.join(probe[1:])}: status {step['status']}")
        answered = step["status"] in accepted
        # The exit code is the answer, not the step's failure.
        step["status"] = 0 if answered else (step["status"] or 1)
        passed = passed and answered
    if (destination / "setup" / "Uninstall.ps1").is_file():
        step = run_step(f"uninstall-{package.name}", run + [destination / "setup" / "Uninstall.ps1"], results, ps_env,
                        cwd=results, timeout=300)
        summary["steps"].append(step)
        restored = user_path() == path_before
        shortcuts = [link for link in record.get("shortcuts", []) if Path(link).exists()]
        clean = (step["status"] == 0 and restored and not destination.exists() and not shortcuts
                 and not settings_entry_exists(description["id"]))
        findings.append(f"{what}: uninstalled: PATH {'as before' if restored else 'NOT as before'}, folder "
                        f"{'gone' if not destination.exists() else 'LEFT'}, Settings entry "
                        f"{'gone' if not settings_entry_exists(description['id']) else 'LEFT'}"
                        + (f", shortcuts LEFT: {shortcuts}" if shortcuts else ""))
        step["status"] = 0 if clean else (step["status"] or 1)
        passed = passed and clean
    shutil.rmtree(marked, ignore_errors=True)
    return passed


# MARK: - The Windows library package and the language bindings

# The pinned commits of the symbol fonts the shim's outlines come from, and where their licenses are.
MATERIAL_COMMIT_FILE = REPO_DIR / "ActionUIAndroid" / "library" / "material-symbols-font.commit"
FLUENT_COMMIT_FILE = REPO_DIR / "Tools" / "fluent_symbols" / "fluent-icons-font.commit"
MATERIAL_LICENSE_URL = "https://raw.githubusercontent.com/google/material-design-icons/{commit}/LICENSE"
FLUENT_LICENSE_URL = "https://raw.githubusercontent.com/microsoft/fluentui-system-icons/{commit}/LICENSE"
# DLLs a program gets from Windows or the Visual C++ runtime it already has: never copied.
SYSTEM_DLL_PREFIXES = ("api-ms-win-", "ext-ms-", "vcruntime", "msvcp", "concrt", "ucrtbase", "dbghelp")
# DLLs the Windows App Runtime's framework package provides once installed (lowercase): never copied.
WINDOWS_APP_RUNTIME_DLLS = {"microsoft.windowsappruntime.dll"}


def dll_dependencies(dll, msvc):
    """The DLL names `dll` imports, its delay-loaded ones too (dumpbin /dependents)."""
    completed = subprocess.run([resolve_tool("dumpbin", msvc), "/nologo", "/dependents", str(dll)], env=msvc,
                               capture_output=True, text=True, errors="replace")
    return re.findall(r"^\s+(\S+\.dll)\s*$", completed.stdout, flags=re.MULTILINE | re.IGNORECASE)


def swift_runtime_folder(msvc):
    """The first folder on msvc's Path that holds swiftCore.dll (where the built programs find the Swift
    runtime), or None."""
    for entry in (msvc.get("Path") or msvc.get("PATH") or "").split(";"):
        if entry and (Path(entry) / "swiftCore.dll").is_file():
            return Path(entry)
    return None


def dll_closure(start, folders, msvc):
    """`start` and every DLL it loads, directly or not, found in `folders` (in order) and not part of
    Windows: what a program must carry beside ActionUI.dll. Returns (paths, names not found)."""
    windows = Path(os.environ.get("SystemRoot", r"C:\Windows")).resolve()
    found = {start.name.lower(): start}
    missing = set()
    pending = [start]
    while pending:
        for name in dll_dependencies(pending.pop(), msvc):
            key = name.lower()
            if key in found or key in missing or key.startswith(SYSTEM_DLL_PREFIXES):
                continue
            path = next((folder / name for folder in folders if (folder / name).is_file()), None)
            if path is None:
                missing.add(key)
                continue
            if windows in path.resolve().parents:
                missing.add(key)
                continue
            found[key] = path
            pending.append(path)
    return list(found.values()), sorted(missing)


def symbol_license(title, commit_file, url, lead):
    """A symbol font's notice: what the icons are, from which commit, then its license text."""
    commit = commit_file.read_text(encoding="utf-8").strip()
    # Three tries, 5 seconds apart: a network that drops a TLS connection now and then ("UNEXPECTED_EOF_WHILE_READING",
    # seen on a network away from home) should not fail the package.
    for attempt in range(3):
        try:
            with urllib.request.urlopen(url.format(commit=commit), timeout=120) as response:
                text = response.read().decode("utf-8")
            break
        except (OSError, urllib.error.URLError):
            if attempt == 2:
                raise
            time.sleep(5)
    return f"{title}\n\n{lead.format(commit=commit)}\n\n{text}"


def third_party_licenses(folders):
    """The licenses of what every Windows package carries besides ActionUI and the linked Swift packages, as (source,
    name in the package): WebView2's WinRT component (Microsoft.Web.WebView2.Core.dll), the Windows App SDK's
    bootstrapper (Microsoft.WindowsAppRuntime.Bootstrap.dll, under Microsoft's terms), the C++/WinRT projection
    compiled into the shim (MIT), and the Swift runtime DLLs (Apache 2.0 with the Runtime Library Exception). The
    NuGet packages' files are the ones their .nuspec names as the license. The Visual C++ runtime DLLs need no notice."""
    return [(folders["microsoft.web.webview2"] / "LICENSE.txt", "LICENSE-WebView2.txt"),
            (folders["microsoft.windowsappsdk.foundation"] / "license.txt", "LICENSE-WindowsAppSDK.txt"),
            (folders["microsoft.windows.cppwinrt"] / "LICENSE", "LICENSE-CppWinRT.txt"),
            (REPO_DIR / "Licenses" / "LICENSE-Swift.txt", "LICENSE-Swift.txt")]


def copy_licenses(licenses, package, what, findings):
    """Each (source, name) of `licenses` into `package`. True when every source was there; else a finding names
    `what` and the missing files."""
    absent = [str(source) for source, _ in licenses if not source.is_file()]
    if absent:
        findings.append(f"{what}: no license file at {', '.join(absent)}")
        return False
    for source, name in licenses:
        # The text only: a read-only source would make a read-only copy that could not be replaced.
        shutil.copyfile(source, package / name)
    return True


def write_symbol_licenses(package, what, summary):
    """The notices of the symbol outlines in the shim, LICENSE-MaterialSymbols.txt and LICENSE-FluentSystemIcons.txt,
    into `package`. True when both were written; else a finding names `what`."""
    try:
        (package / "LICENSE-MaterialSymbols.txt").write_text(symbol_license(
            "Material Symbols", MATERIAL_COMMIT_FILE, MATERIAL_LICENSE_URL,
            "The symbol icons in ActionUIWinUIShim.dll are glyphs of the Material Symbols Rounded font by Google\n"
            "(https://github.com/google/material-design-icons, commit {commit}), converted to outlines when the\n"
            "software was built. They are used under the Apache License 2.0:"), encoding="utf-8")
        (package / "LICENSE-FluentSystemIcons.txt").write_text(symbol_license(
            "Fluent System Icons", FLUENT_COMMIT_FILE, FLUENT_LICENSE_URL,
            "Some symbol icons in ActionUIWinUIShim.dll are glyphs of the Fluent System Icons by Microsoft\n"
            "(https://github.com/microsoft/fluentui-system-icons, commit {commit}), converted to outlines when the\n"
            "software was built. They are used under the MIT License:"), encoding="utf-8")
    except (OSError, urllib.error.URLError) as error:
        summary["findings"].append(f"{what}: a symbol license could not be fetched: {error}")
        return False
    return True


def write_checksums(package, what, summary):
    """SHA256SUMS.txt in `package`: every other file's SHA-256, in sha256sum's format, so a copy of the package can
    be compared with this build. Returns the file's own SHA-256."""
    files = sorted(path for path in package.rglob("*") if path.is_file() and path.name != "SHA256SUMS.txt")
    lines = [f"{sha256_of(path)}  {path.relative_to(package).as_posix()}" for path in files]
    sums = package / "SHA256SUMS.txt"
    # Bytes, not text: text mode on Windows writes CRLF, and sha256sum -c then looks for "name\r".
    sums.write_bytes(("\n".join(lines) + "\n").encode("utf-8"))
    summary["findings"].append(f"{what}: SHA256SUMS.txt lists {len(lines)} files; its own SHA-256 {sha256_of(sums)}")
    return sha256_of(sums)


def make_library_package(bin_path, results, summary, msvc, licenses):
    """The Windows library package, the counterpart of Scripts/make-linux-library-package.sh's: what
    the language bindings (Python, Node.js, Rust) and C programs build against and ship.

        actionui-windows-<arch>/
          bin/       ActionUI.dll and every DLL it loads that Windows does not have: the WinUI shim,
                     the Windows App SDK bootstrapper, the Swift runtime; and WebView2's WinRT
                     component, which the shim loads from beside itself when a WebView is made
          lib/       ActionUI.lib, ActionUI.dll's import library
          include/   ActionUICAdapter/ActionUIC.h, ActionUIAppKitApplication/ActionUIApp.h,
                     ActionUIHostSurface/ActionUIHostSurface.h
          LICENSE.txt, LICENSE-MaterialSymbols.txt, LICENSE-FluentSystemIcons.txt (the symbol outlines in
          the shim), LICENSE-WebView2.txt, LICENSE-WindowsAppSDK.txt, LICENSE-CppWinRT.txt, LICENSE-Swift.txt
          (third_party_licenses), LICENSE-RichText.txt, LICENSE-AsyncImageCache.txt, LICENSE-DiffView.txt, LICENSE-ChatView.txt (the
          packages the add-ons in ActionUI.dll link)
          SHA256SUMS.txt: every other file's SHA-256

    A program copies bin/ beside itself (Windows finds a program's DLLs in its own folder). Returns the
    folder, or None (with findings) when something is missing."""
    package = REPO_DIR / ".build" / "ci-windows-package" / f"actionui-windows-{windows_arch()}"
    shutil.rmtree(package, ignore_errors=True)
    for folder in ["bin", "lib", "include/ActionUICAdapter", "include/ActionUIAppKitApplication",
                   "include/ActionUIHostSurface"]:
        (package / folder).mkdir(parents=True, exist_ok=True)
    # DLLs come from two places only: the build's folder and the Swift runtime's. Any other folder on
    # PATH could hold a DLL of the same name that would be shipped without anyone noticing.
    swift_runtime = swift_runtime_folder(msvc)
    if swift_runtime is None:
        summary["findings"].append("library package: no folder on PATH holds swiftCore.dll")
        return None
    summary["findings"].append(f"library package: the Swift runtime from {swift_runtime}")
    dlls, missing = dll_closure(bin_path / "ActionUI.dll", [bin_path, swift_runtime], msvc)
    # Every name not found must come from Windows or from the Windows App Runtime the program installs.
    system32 = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32"
    unknown = [name for name in missing if name not in WINDOWS_APP_RUNTIME_DLLS and not (system32 / name).is_file()]
    if unknown:
        summary["findings"].append("library package: not in the build, the Swift runtime, Windows or the Windows "
                                   f"App Runtime: {', '.join(unknown)}")
        return None
    sources = []
    for dll in dlls + [bin_path / WEBVIEW2_CORE]:
        shutil.copy2(dll, package / "bin" / dll.name)
        sources.append({"file": f"bin/{dll.name}", "source": str(dll), "sha256": sha256_of(dll)})
    summary["package_dlls"] = sources
    shutil.copy2(bin_path / "ActionUI.lib", package / "lib" / "ActionUI.lib")
    for source, destination in [
            (REPO_DIR / "ActionUICAdapter" / "include" / "ActionUIC.h", "include/ActionUICAdapter/ActionUIC.h"),
            (REPO_DIR / "ActionUIAppKitApplication" / "include" / "ActionUIApp.h", "include/ActionUIAppKitApplication/ActionUIApp.h"),
            (REPO_DIR / "Add-ons" / "ActionUIHostSurface" / "Sources" / "CActionUIHostSurface" / "include" / "ActionUIHostSurface.h",
             "include/ActionUIHostSurface/ActionUIHostSurface.h"),
            (REPO_DIR / "LICENSE.txt", "LICENSE.txt")]:
        shutil.copy2(source, package / destination)
    if not copy_licenses(licenses, package, "library package", summary["findings"]):
        return None
    # ActionUI.dll links the add-ons, and with them RichText, AsyncImageCache, DiffView and ChatView: their licenses, from
    # the versions the library was built with.
    checkouts = REPO_DIR / ".build" / "ci-windows-library" / "checkouts"
    linked = [(checkouts / name / "LICENSE", f"LICENSE-{name}.txt") for name in ADD_ON_LINKED_PACKAGES]
    if not copy_licenses(linked, package, "library package", summary["findings"]):
        return None
    if not write_symbol_licenses(package, "library package", summary):
        return None
    names = sorted(dll.name for dll in (package / "bin").iterdir())
    summary["findings"].append(f"library package: {len(names)} DLLs in bin: {', '.join(names)}")
    if missing:
        summary["findings"].append(f"library package: from Windows or the Windows App Runtime (not copied): {', '.join(missing)}")
    write_checksums(package, "library package", summary)
    return package


def check_python(package, results, summary, msvc):
    """Builds the Python extension (ActionUIPython) against the library package with the Microsoft
    compiler, in a virtual environment, and runs its tests that need no person and nothing Windows does
    not have yet (the menu bar is left out, and the file panels' test, which waits for a person). True when every one passed;
    an interpreter of another architecture than the runner's is reported and not run."""
    work = REPO_DIR / ".build" / "ci-windows-python"
    shutil.rmtree(work, ignore_errors=True)
    source = work / "src"
    source.mkdir(parents=True)
    for item in (REPO_DIR / "ActionUIPython").iterdir():
        if item.is_file() and (item.suffix in (".py", ".c", ".toml") or item.name == "LICENSE.txt"):
            shutil.copy2(item, source / item.name)
    # test_app_lifecycle's UI description, at the path it expects beside the folder (../ActionUIObjCTestApp).
    fixture = REPO_DIR / "ActionUIObjCTestApp" / "DefaultWindowContentView.json"
    (work / fixture.parent.name).mkdir()
    shutil.copy2(fixture, work / fixture.parent.name / fixture.name)
    venv = work / "venv"
    step = run_step("python-venv", [sys.executable, "-m", "venv", venv], results, dict(os.environ))
    summary["steps"].append(step)
    python = venv / "Scripts" / "python.exe"
    if step["status"] != 0 or not python.is_file():
        return False
    # The interpreter's own architecture: platform.machine() names the machine's (an x64 Python under
    # emulation on Arm64 says ARM64).
    machine = capture([python, "-c", "import sysconfig; print(sysconfig.get_platform())"]).strip().lower()
    expected = {"x64": "win-amd64", "arm64": "win-arm64"}[windows_arch()]
    if machine != expected:
        summary["findings"].append(f"python: not run: the interpreter is {machine}, the build {expected}")
        return True
    step = run_step("python-setuptools", [python, "-m", "pip", "install", "--quiet", "setuptools"], results,
                    dict(os.environ))
    summary["steps"].append(step)
    if step["status"] != 0:
        return False
    # The Visual Studio environment's compiler, not one setuptools looks for itself.
    # CL: options cl adds to every compile, here warnings as errors.
    env = dict(msvc, DISTUTILS_USE_SDK="1", MSSdk="1", ACTIONUI_LIBRARY_DIR=str(package),
               PYTHONUTF8="1", PYTHONIOENCODING="utf-8", CL="/WX")
    step = run_step("python-build", [python, "setup.py", "build_ext", "--inplace"], results, env, cwd=source)
    summary["steps"].append(step)
    if step["status"] != 0:
        summary["errors"] = first_errors(results / step["log"])
        return False
    passed = True
    for test in PYTHON_TESTS:
        step = run_step(f"python-{test}", [python, source / f"{test}.py"], results, env, cwd=source,
                        timeout=SMOKE_TIMEOUT_SECONDS)
        summary["steps"].append(step)
        # A test that reports from the application's end (willTerminate) exits 0 without a word when that
        # never comes: its "PASSED" line is required too.
        reported = (test not in PYTHON_TESTS_REPORTING_PASSED
                    or "PASSED" in (results / step["log"]).read_text(encoding="utf-8", errors="replace"))
        succeeded = step["status"] == 0 and reported
        outcome = "passed" if succeeded else ("FAILED, no PASSED line" if step["status"] == 0 else f"FAILED, exit {step['status']}")
        summary["findings"].append(f"python {test}: {outcome}")
        passed = passed and succeeded
    # A WebView from Python run as a user runs a script, from another folder with only Windows' own folders
    # on PATH (no Swift runtime, no compiler): WebView2's Core DLL, which WinUI loads by name, is found
    # beside the shim (the extension's folder), not by the search a DLL loaded by name gets.
    elsewhere = work / "elsewhere"
    elsewhere.mkdir()
    system_root = os.environ.get("SystemRoot", r"C:\Windows")
    plain = dict(os.environ, PATH=f"{system_root}\\System32;{system_root}", PYTHONPATH=str(source),
                 PYTHONUTF8="1", PYTHONIOENCODING="utf-8")
    script = REPO_DIR / "ActionUIWinUI" / "Apps" / "PythonCheck" / "webview_elsewhere.py"
    step = run_step("python-webview-elsewhere", [python, script], results, plain, cwd=elsewhere,
                    timeout=SMOKE_TIMEOUT_SECONDS)
    summary["steps"].append(step)
    summary["findings"] += [line for line in (results / step["log"]).read_text(encoding="utf-8", errors="replace")
                            .splitlines() if line.startswith("python-elsewhere:")]
    succeeded = step["status"] == 0
    summary["findings"].append(f"python webview_elsewhere: {'passed' if succeeded else 'FAILED, exit ' + str(step['status'])}")
    # The same with the package's DLLs but WebView2's Core DLL, and a copy of that DLL planted in the
    # current folder and in a folder on PATH: no web view, a clear log line, and the planted copy never
    # loaded. The shim never searches the current folder or PATH for it.
    if not (source / WEBVIEW2_CORE).is_file():
        summary["findings"].append(f"python webview_without_core: not run: no {WEBVIEW2_CORE} beside the extension")
        return False
    without_core = work / "without-core"
    shutil.copytree(source, without_core, ignore=shutil.ignore_patterns(WEBVIEW2_CORE, "__pycache__", "build"))
    planted = work / "planted"
    planted.mkdir()
    shutil.copy2(source / WEBVIEW2_CORE, planted / WEBVIEW2_CORE)
    stripped = dict(plain, PYTHONPATH=str(without_core), PATH=f"{plain['PATH']};{planted}")
    step = run_step("python-webview-without-core", [python, script, "--without-core"], results, stripped, cwd=planted,
                    timeout=SMOKE_TIMEOUT_SECONDS)
    summary["steps"].append(step)
    summary["findings"] += [line for line in (results / step["log"]).read_text(encoding="utf-8", errors="replace")
                            .splitlines() if line.startswith("python-elsewhere:")]
    without_ok = step["status"] == 0
    summary["findings"].append(f"python webview_without_core: {'passed' if without_ok else 'FAILED, exit ' + str(step['status'])}")
    return passed and succeeded and without_ok


def fetch_node_build_files(work, version, arch):
    """Node's headers (extracted into work/headers) and work/node.lib for `version`, as node-gyp fetches
    them, each used only when it matches the release's SHASUMS256.txt. Returns None, or what went wrong."""
    base = f"https://nodejs.org/download/release/{version}"
    headers_name = f"node-{version}-headers.tar.gz"
    lib_name = f"win-{arch}/node.lib"
    try:
        with urllib.request.urlopen(f"{base}/SHASUMS256.txt", timeout=120) as response:
            listed = response.read().decode("utf-8", errors="replace")
        expected = {}
        for line in listed.splitlines():
            parts = line.split()
            if len(parts) == 2:
                expected[parts[1]] = parts[0].lower()
        for name in [headers_name, lib_name]:
            if name not in expected:
                return f"{name} is not in the release's SHASUMS256.txt"
        archive = work / "headers.tar.gz"
        library = work / "node.lib"
        for name, path in [(headers_name, archive), (lib_name, library)]:
            with urllib.request.urlopen(f"{base}/{name}", timeout=120) as response:
                path.write_bytes(response.read())
            actual = sha256_of(path)
            if actual != expected[name]:
                path.unlink()
                return f"{name} has SHA-256 {actual}, not {expected[name]} as SHASUMS256.txt lists"
        with tarfile.open(archive) as tar:
            tar.extractall(work / "headers", filter="data")
    except (OSError, urllib.error.URLError, http.client.HTTPException, tarfile.TarError) as error:
        return f"Node's headers or node.lib could not be fetched: {error}"
    return None


def check_node(package, results, summary, msvc):
    """Builds the Node.js addon (ActionUINodeJS/src/actionui_node.c and its Windows pump, actionui_uv_pump_windows.c) against the library package with clang-cl
    (the C uses GCC's cleanup attribute, which Microsoft's C compiler lacks; the Swift toolchain ships clang-cl),
    Node's headers and import library for the runner's Node version (fetched from nodejs.org), and runs its tests
    that need no person and nothing Windows does not have yet. True when every one passed; no Node, or one of
    another architecture, is reported and not run."""
    node = shutil.which("node")
    if node is None:
        summary["findings"].append("node: not run: no node on PATH")
        return True
    version = capture([node, "-p", "process.version"]).strip()
    arch = capture([node, "-p", "process.arch"]).strip()
    if arch != windows_arch():
        summary["findings"].append(f"node: not run: node {version} is {arch}, the build {windows_arch()}")
        return True
    work = REPO_DIR / ".build" / "ci-windows-node"
    shutil.rmtree(work, ignore_errors=True)
    source = work / "src"
    shutil.copytree(REPO_DIR / "ActionUINodeJS" / "src", source / "src")
    for item in (REPO_DIR / "ActionUINodeJS").iterdir():
        if item.is_file() and item.suffix in (".js", ".json"):
            shutil.copy2(item, source / item.name)
    # test_app_lifecycle's UI description, at the path it expects beside the folder (../ActionUIObjCTestApp).
    fixture = REPO_DIR / "ActionUIObjCTestApp" / "DefaultWindowContentView.json"
    (work / fixture.parent.name).mkdir()
    shutil.copy2(fixture, work / fixture.parent.name / fixture.name)
    headers = work / "headers"
    problem = fetch_node_build_files(work, version, arch)
    if problem is not None:
        summary["findings"].append(f"node: {problem}")
        return False
    summary["findings"].append(f"node: headers and node.lib for {version} match the release's SHASUMS256.txt")
    include = next(headers.glob("*/include/node"), None)
    if include is None:
        summary["findings"].append("node: no include/node in Node's headers")
        return False
    # node-gyp-build, the loader index.js uses (no build scripts run).
    npm = shutil.which("npm.cmd") or shutil.which("npm")
    step = run_step("node-npm", [npm or "npm", "install", "--omit=dev", "--ignore-scripts", "--no-audit", "--no-fund"],
                    results, dict(os.environ), cwd=source)
    summary["steps"].append(step)
    if step["status"] != 0:
        return False
    release = source / "build" / "Release"
    release.mkdir(parents=True)
    objects = work / "obj"
    objects.mkdir()
    command = [resolve_tool("clang-cl", msvc), "/nologo", "/LD", "/MD", "/O2", "/std:c11", "/utf-8", "/W3", "/WX",
               f"/I{include}", f"/I{package / 'include'}", source / "src" / "actionui_node.c",
               source / "src" / "actionui_uv_pump_windows.c", f"/Fe{release / 'actionui.node'}", f"/Fo{objects}\\", "/link", work / "node.lib",
               package / "lib" / "ActionUI.lib"]
    step = run_step("node-build", command, results, msvc, cwd=work)
    summary["steps"].append(step)
    if step["status"] != 0:
        summary["errors"] = first_errors(results / step["log"])
        return False
    # The addon's DLLs beside it: Node loads an addon with its folder searched for them.
    for dll in (package / "bin").iterdir():
        shutil.copy2(dll, release / dll.name)
    env = dict(os.environ)
    passed = True
    for test in NODE_TESTS:
        step = run_step(f"node-{test}", [node, source / f"{test}.js"], results, env, cwd=source,
                        timeout=SMOKE_TIMEOUT_SECONDS)
        summary["steps"].append(step)
        reported = (test not in NODE_TESTS_REPORTING_PASSED
                    or "PASSED" in (results / step["log"]).read_text(encoding="utf-8", errors="replace"))
        succeeded = step["status"] == 0 and reported
        outcome = "passed" if succeeded else ("FAILED, no PASSED line" if step["status"] == 0 else f"FAILED, exit {step['status']}")
        summary["findings"].append(f"node {test}: {outcome}")
        passed = passed and succeeded
    return passed


def check_rust(package, results, summary, msvc):
    """Builds the Rust crates (ActionUIRust: actionui-sys, actionui and its examples) against the library package
    with the MSVC linker, runs their tests that need no window, the HostSurface unit tests with wgpu, and the
    trust policy and HostSurface window tests, which run the application (ACTIONUI_GUI_TESTS; window_lifecycle needs the menu bar and the remote server, not
    on Windows yet). True when all passed; no cargo, or a toolchain of another architecture, is reported and not run."""
    cargo = shutil.which("cargo")
    if cargo is None:
        summary["findings"].append("rust: not run: no cargo on PATH")
        return True
    host = next((line.split(":", 1)[1].strip() for line in capture(["rustc", "-vV"]).splitlines()
                 if line.startswith("host:")), "")
    expected = {"x64": "x86_64-pc-windows-msvc", "arm64": "aarch64-pc-windows-msvc"}[windows_arch()]
    if host != expected:
        summary["findings"].append(f"rust: not run: the toolchain's host is {host or 'unknown'}, the build {expected}")
        return True
    workspace = REPO_DIR / "ActionUIRust"
    # RUSTFLAGS -D warnings: the crates' own warnings fail the build (cargo caps those of crates.io dependencies).
    env = dict(msvc, ACTIONUI_LIBRARY_DIR=str(package), RUSTFLAGS="-D warnings",
               CARGO_TARGET_DIR=str(REPO_DIR / ".build" / "ci-windows-rust" / "target"))
    passed = True
    for name, command, extra in [
            ("rust-build", [cargo, "build", "--workspace", "--examples"], {}),
            ("rust-test", [cargo, "test", "--workspace", "--all-targets"], {}),
            ("rust-trust-policy", [cargo, "test", "-p", "actionui", "--test", "trust_policy"], {"ACTIONUI_GUI_TESTS": "1"}),
            # With wgpu (and so host-surface): the unit tests, the frame sink's GPU tests among them (Direct3D 12,
            # on WARP without a GPU), the HostSurface window test, and the wgpu sketch example.
            ("rust-host-surface", [cargo, "test", "-p", "actionui", "--features", "wgpu", "--lib", "--test",
                                   "host_surface_window"], {"ACTIONUI_GUI_TESTS": "1"}),
            ("rust-wgpu-example", [cargo, "build", "-p", "actionui", "--features", "wgpu", "--example", "host_surface"], {})]:
        step = run_step(name, command, results, dict(env, **extra), cwd=workspace, timeout=STEP_TIMEOUT_SECONDS)
        summary["steps"].append(step)
        summary["findings"].append(f"{name}: {'passed' if step['status'] == 0 else 'FAILED, exit ' + str(step['status'])}")
        if step["status"] != 0:
            summary["errors"] = first_errors(results / step["log"])
            passed = False
            if name == "rust-build":
                break
    return passed


# The Node.js tests CI runs on Windows: not test_menu_bar (it reads AppKit's menu; the C app check covers the menu
# bar on Windows).
NODE_TESTS = ["test_native", "test_native_api_surface", "test_insert_api", "test_action_id_lookup", "test_app_api",
              "test_configuration", "test_app_lifecycle", "test_trust_policy", "test_uv_run_integration",
              "test_worker_guard", "test_host_surface"]
# The tests that print a "PASSED" line when every check of theirs passed (the others exit 1 on a failure).
NODE_TESTS_REPORTING_PASSED = {"test_configuration", "test_app_lifecycle", "test_trust_policy", "test_uv_run_integration",
                               "test_host_surface"}


# The Python tests CI runs on Windows: not test_file_panels (it waits for a person) and test_menu_bar (it reads
# AppKit's menu; the C app check covers the menu bar on Windows). test_app_api checks the remote server's Windows form there (a named pipe, nothing exported).
PYTHON_TESTS = ["test_native", "test_native_api_surface", "test_insert_api", "test_scalar_context",
                "test_modal_api", "test_app_api", "test_configuration", "test_app_lifecycle", "test_trust_policy",
                "test_worker_thread_calls", "test_host_surface"]
# The tests that print a "PASSED" line when every check of theirs passed.
PYTHON_TESTS_REPORTING_PASSED = {"test_configuration", "test_app_lifecycle", "test_trust_policy", "test_worker_thread_calls",
                                 "test_host_surface"}


def check_c_adapter(bin_path, results, summary, msvc, env):
    """Builds ActionUIWinUI/Apps/CAdapterCheck/main.c with MSVC against ActionUI.dll's import
    library, as a C host does, and runs it beside the DLL. True when every check passed."""
    library = bin_path / "ActionUI.lib"
    if not library.is_file() or not (bin_path / "ActionUI.dll").is_file():
        summary["findings"].append(f"no ActionUI.dll and .lib in {bin_path}")
        return False
    checker = bin_path / "ActionUICAdapterCheck.exe"
    source = REPO_DIR / "ActionUIWinUI" / "Apps" / "CAdapterCheck" / "main.c"
    command = [resolve_tool("cl", msvc), "/nologo", "/std:c11", "/W3", "/WX", "/MD", "/utf-8",
               f"/I{REPO_DIR / 'ActionUICAdapter' / 'include'}", source, f"/Fe{checker}", f"/Fo{bin_path}\\",
               "/link", library]
    step = run_step("c-adapter-build", command, results, msvc, cwd=bin_path)
    summary["steps"].append(step)
    if step["status"] != 0:
        summary["errors"] = first_errors(results / step["log"])
        return False
    step = run_step("c-adapter-check", [checker], results, env, cwd=bin_path, timeout=SMOKE_TIMEOUT_SECONDS)
    summary["steps"].append(step)
    summary["findings"] += [line for line in (results / step["log"]).read_text(encoding="utf-8", errors="replace")
                            .splitlines() if line.startswith("c-adapter:")]
    return step["status"] == 0


def check_c_app(bin_path, results, summary, msvc, env):
    """Builds ActionUIWinUI/Apps/CAppCheck/main.c against ActionUI.dll's import library and runs
    it: ActionUI's application from C (ActionUIApp.h): windows from JSON, a file and a server presented
    and closed (by the host, then as the user, with shouldTerminate), the handlers and values through the
    C adapter checked, alerts answered through UI Automation. True when every check passed."""
    library = bin_path / "ActionUI.lib"
    if not library.is_file():
        summary["findings"].append(f"no ActionUI.lib in {bin_path}")
        return False
    folder = REPO_DIR / "ActionUIWinUI" / "Apps" / "CAppCheck"
    checker = bin_path / "ActionUIAppCheck.exe"
    command = [resolve_tool("cl", msvc), "/nologo", "/std:c11", "/W3", "/WX", "/MD", "/utf-8",
               f"/I{REPO_DIR / 'ActionUICAdapter' / 'include'}", f"/I{REPO_DIR / 'ActionUIAppKitApplication' / 'include'}",
               folder / "main.c", f"/Fe{checker}", f"/Fo{bin_path}\\", "/link", library, "user32.lib", "ole32.lib",
               "oleaut32.lib"]
    step = run_step("c-app-build", command, results, msvc, cwd=bin_path)
    summary["steps"].append(step)
    if step["status"] != 0:
        summary["errors"] = first_errors(results / step["log"])
        return False
    # The manifest the other programs have (supported OS, per-monitor DPI).
    shutil.copy2(REPO_DIR / "ActionUIWinUI" / "Apps" / "Smoke" / "ActionUIWinUISmoke.exe.manifest",
                 bin_path / "ActionUIAppCheck.exe.manifest")
    remote = "https://raw.githubusercontent.com/abra-code/ActionUI/WinUI-CI/ActionUIWinUI/Apps/Preview/TestFiles/Loadable/Remote.json"
    step = run_step("c-app-check", [checker, folder / "Window.json", remote], results, env, cwd=bin_path,
                    timeout=SMOKE_TIMEOUT_SECONDS)
    summary["steps"].append(step)
    summary["findings"] += [line for line in (results / step["log"]).read_text(encoding="utf-8", errors="replace")
                            .splitlines() if line.startswith("c-app:")]
    return step["status"] == 0


def check_host_app(bin_path, results, summary, msvc, env, host_build):
    """Builds ActionUIWinUI/Apps/HostAppCheck/main.cpp, a host that runs its own WinUI application, with
    the headers the shim builds with, against ActionUI.dll's import library, and runs it: ActionUI JSON
    in the host's window, ActionUI's own application refused, a worker's call run under the host's loop.
    True when every check passed."""
    library = bin_path / "ActionUI.lib"
    if not library.is_file():
        summary["findings"].append(f"no ActionUI.lib in {bin_path}")
        return False
    folder = REPO_DIR / "ActionUIWinUI" / "Apps" / "HostAppCheck"
    checker = bin_path / "ActionUIHostAppCheck.exe"
    manifest = REPO_DIR / "ActionUIWinUI" / "Apps" / "Smoke" / "ActionUIWinUISmoke.exe.manifest"
    command = [resolve_tool("cl", msvc), "/nologo", "/std:c++20", "/EHsc", "/permissive-", "/MD", "/utf-8", "/W3", "/WX",
               "/bigobj", "/DNOMINMAX"] + host_build["includes"] + [
               f"/I{REPO_DIR / 'ActionUICAdapter' / 'include'}", f"/I{REPO_DIR / 'ActionUIAppKitApplication' / 'include'}",
               folder / "main.cpp", f"/Fe{checker}", f"/Fo{bin_path}\\",
               "/link", library, "/MANIFEST:EMBED", f"/MANIFESTINPUT:{manifest}"] + host_build["libraries"]
    step = run_step("host-app-build", command, results, msvc, cwd=bin_path)
    summary["steps"].append(step)
    if step["status"] != 0:
        summary["errors"] = first_errors(results / step["log"])
        return False
    step = run_step("host-app-check", [checker], results, env, cwd=bin_path, timeout=SMOKE_TIMEOUT_SECONDS)
    summary["steps"].append(step)
    summary["findings"] += [line for line in (results / step["log"]).read_text(encoding="utf-8", errors="replace")
                            .splitlines() if line.startswith("host-app:")]
    return step["status"] == 0


# The headers that declare ActionUI.dll's C functions.
LIBRARY_HEADERS = [REPO_DIR / "ActionUICAdapter" / "include" / "ActionUIC.h",
                   REPO_DIR / "ActionUIAppKitApplication" / "include" / "ActionUIApp.h",
                   REPO_DIR / "Add-ons" / "ActionUIHostSurface" / "Sources" / "CActionUIHostSurface" / "include" /
                   "ActionUIHostSurface.h"]


# ActionUI.dll's export list (ActionUIWinUI/Library/Package.swift links with it).
LIBRARY_DEFINITION = REPO_DIR / "ActionUIWinUI" / "Library" / "ActionUI.def"


def check_library_exports(summary, msvc):
    """Whether LIBRARY_DEFINITION names exactly the functions LIBRARY_HEADERS declare for Windows, as MSVC's
    preprocessor reads them (they declare some functions only for Apple or Linux; every one is named
    actionUI..., or ActionUI<AddOn>_register). A function declared and not listed would be missing from ActionUI.dll; one listed and not
    declared would be exported for no header. Findings name the differences."""
    declared = []
    for header in LIBRARY_HEADERS:
        try:
            completed = subprocess.run([resolve_tool("cl", msvc), "/nologo", "/EP", "/TC", str(header)], env=msvc,
                                       capture_output=True, text=True, timeout=120)
        except (FileNotFoundError, subprocess.TimeoutExpired) as error:
            summary["findings"].append(f"library exports: could not preprocess {header.name}: {error}")
            return False
        if completed.returncode != 0:
            summary["findings"].append(f"library exports: could not preprocess {header.name}: "
                                       f"{completed.stdout.strip()[-500:]} {completed.stderr.strip()[-500:]}")
            return False
        for name in re.findall(r"\b(actionUI[A-Za-z0-9_]*|ActionUI[A-Za-z0-9]*_register)\s*\(", completed.stdout):
            if name not in declared:
                declared.append(name)
    listed = []
    in_exports = False
    for line in LIBRARY_DEFINITION.read_text(encoding="utf-8").splitlines():
        words = line.split(";", 1)[0].split()
        if not words:
            continue
        if words[0] == "EXPORTS":
            in_exports = True
        elif in_exports:
            listed.append(words[0])
    missing = [name for name in declared if name not in listed]
    extra = [name for name in listed if name not in declared]
    if not declared or missing or extra:
        summary["findings"].append(f"library exports: {LIBRARY_DEFINITION.name} does not match the C headers: "
                                   f"declared, not listed: {', '.join(missing) or 'none'}; "
                                   f"listed, not declared: {', '.join(extra) or 'none'}")
        return False
    summary["findings"].append(f"library exports: {LIBRARY_DEFINITION.name} lists the {len(declared)} C functions of "
                               f"{', '.join(header.name for header in LIBRARY_HEADERS)}")
    return True


def build_library(shim_out, bin_path, results, summary, msvc, env):
    """Builds ActionUI.dll and its import library from their own package (ActionUIWinUI/Library: ActionUI,
    the C adapter, the application functions and the add-ons), exporting the functions LIBRARY_DEFINITION
    names once check_library_exports agrees, and the preview tool with the same add-ons
    (ActionUIWinUIAddOnPreview) and the checks of their views (ActionUIWinUIViewCheck); copies the four into
    bin_path, beside the programs that load the DLL and the shim. True when built."""
    if not check_library_exports(summary, msvc):
        return False
    scratch = ["--package-path", str(REPO_DIR / "ActionUIWinUI" / "Library"),
               "--scratch-path", str(REPO_DIR / ".build" / "ci-windows-library"), "--manifest-cache", "none"]
    # SwiftPM does not count the module-definition file as a link input: without this, a rebuild after only
    # ActionUI.def changed would keep the DLL with the old exports.
    shown = capture(["swift", "build"] + scratch + ["--show-bin-path"]).splitlines()
    if shown:
        Path(shown[-1].strip(), "ActionUI.dll").unlink(missing_ok=True)
    if not edit_overlay_dependencies(scratch, results, summary, env):
        return False
    step = run_step("library-build", ["swift", "build"] + scratch + ["-Xswiftc", f"-L{shim_out}"], results, env)
    summary["steps"].append(step)
    if step["status"] != 0:
        summary["errors"] = first_errors(results / step["log"])
        return False
    if fails_on_warnings(step, results, summary):
        return False
    shown = capture(["swift", "build"] + scratch + ["--show-bin-path"]).splitlines()
    library_bin = Path(shown[-1].strip()) if shown else Path()
    for name in ["ActionUI.dll", "ActionUI.lib", "ActionUIWinUIAddOnPreview.exe", "ActionUIWinUIViewCheck.exe"]:
        if not (library_bin / name).is_file():
            summary["findings"].append(f"no {name} in {library_bin}")
            return False
        shutil.copy2(library_bin / name, bin_path / name)
    return True


def render_previews(program, folder, options_by_name, real_input_by_name, prefix, bin_path, results, summary, env):
    """Renders each test file in `folder` with the preview tool `program` into results/<prefix>-<name>.png, with
    the options `options_by_name` gives its name, and on x64 the real input checks `real_input_by_name` gives it
    (removed on Arm64). True when every run passed."""
    passed = True
    for ui_file in sorted(folder.glob("*.json")):
        png = results / f"{prefix}-{ui_file.stem}.png"
        options = [option.replace("{test_files_url}", ui_file.parent.as_uri())
                   .replace("{test_files_folder_json}", json.dumps(str(ui_file.parent))[1:-1])
                   .replace("{program_folder_upper}", str(bin_path).upper()).replace("{program_folder}", str(bin_path))
                   for option in options_by_name.get(ui_file.stem, [])]
        if windows_arch() == "arm64":
            options = without_real_input(options)
        else:
            options += real_input_by_name.get(ui_file.stem, [])
        name = f"{prefix}-{ui_file.stem}"
        command = [program, ui_file, png] + options
        step = run_step(name, command, results, env, cwd=bin_path, timeout=SMOKE_TIMEOUT_SECONDS)
        log_path = results / step["log"]
        if step["status"] != 0 and NAME_NOT_RESOLVED in log_path.read_text(encoding="utf-8", errors="replace"):
            # The DNS, not the code: once more, the first run's log kept beside the second's.
            first_log = results / f"{name}-name-not-resolved.log"
            log_path.replace(first_log)
            summary["findings"].append(f"{name}: a host name could not be resolved (the network's DNS); ran again "
                                       f"after {NAME_RETRY_SECONDS} s, the first run's log is {first_log.name}")
            time.sleep(NAME_RETRY_SECONDS)
            step = run_step(name, command, results, env, cwd=bin_path, timeout=SMOKE_TIMEOUT_SECONDS)
            step["note"] = (step["note"] + " (second run: the first could not resolve a host name)").strip()
        summary["steps"].append(step)
        summary["findings"] += [line for line in (results / step["log"]).read_text(encoding="utf-8", errors="replace")
                                .splitlines() if line.startswith("preview:")]
        passed = passed and step["status"] == 0 and png.is_file() and png.stat().st_size > 0
    return passed


def check_swift_smoke(shim_out, bootstrap, results, summary, msvc, host_build, quick=False, mcp_package=False,
                      actionui_package=False, part="all"):
    """Builds the Swift package for Windows (ActionUIWinUISmoke, ActionUIWinUIPreview) and ActionUI.dll's
    package (build_library) with the shim's import library on the linker path, places the shim DLL, the
    bootstrapper DLL and the programs' manifests beside them, runs the smoke test and the C adapter's check, then
    renders each test file in ActionUIWinUI/Apps/Preview/TestFiles with the preview and each in
    ActionUIWinUI/Apps/Preview/TestFiles/AddOns with the add-on preview; with `mcp_package`, makes the MCP server's
    package once its tests passed (make_mcp_package); with `actionui_package`, makes the ActionUI package
    (make_actionui_package). `part` (previews, apps, hosts; all: the three) picks the checks after the builds,
    and only hosts and all (and `quick`) build ActionUI.dll. True when all of them passed."""
    # --manifest-cache none: the package's exclude lists come from the folder listing (Package.swift).
    scratch = ["--scratch-path", str(REPO_DIR / ".build" / "ci-windows-winui"), "--manifest-cache", "none"]
    env = dict(os.environ)
    env.pop("ACTIONUI_CORE_ONLY", None)
    step = run_step("swift-build", ["swift", "build"] + scratch + ["-Xswiftc", f"-L{shim_out}"], results, env)
    summary["steps"].append(step)
    if step["status"] != 0:
        summary["errors"] = first_errors(results / step["log"])
        return False
    if fails_on_warnings(step, results, summary):
        return False
    shown = capture(["swift", "build"] + scratch + ["--show-bin-path"]).splitlines()
    bin_path = Path(shown[-1].strip()) if shown else Path()
    program = bin_path / "ActionUIWinUISmoke.exe"
    preview = bin_path / "ActionUIWinUIPreview.exe"
    for expected in [program, preview]:
        if not expected.is_file():
            summary["findings"].append(f"no {expected.name} in {bin_path}")
            return False
    previews = part in ("all", "previews")
    apps = part in ("all", "apps")
    hosts = part in ("all", "hosts")
    # Only what loads ActionUI.dll needs it built (the quick run makes the library package).
    library_built = build_library(shim_out, bin_path, results, summary, msvc, env) if quick or hosts else False
    # The checked copies in the shim's folder (check_shim), not the NuGet folders.
    for source in [shim_out / "ActionUIWinUIShim.dll", shim_out / bootstrap.name, shim_out / WEBVIEW2_CORE]:
        shutil.copy2(source, bin_path / source.name)
    # ActionUI JSON shipped with the program (TrustedResources.json loads it from there).
    for source in sorted((REPO_DIR / "ActionUIWinUI" / "Apps" / "Preview" / "Bundled").glob("*.json")):
        shutil.copy2(source, bin_path / source.name)
    # An image as a resource beside the program and as an asset in its Assets folder (AppFolders.json).
    sample = REPO_DIR / "ActionUIWinUI" / "Apps" / "Preview" / "TestFiles" / "Images" / "sample_image.png"
    shutil.copy2(sample, bin_path / "PreviewResource.png")
    (bin_path / "Assets").mkdir(exist_ok=True)
    shutil.copy2(sample, bin_path / "Assets" / "PreviewAsset.png")
    # One manifest for the four programs (supported OS, per-monitor DPI).
    manifest = REPO_DIR / "ActionUIWinUI" / "Apps" / "Smoke" / "ActionUIWinUISmoke.exe.manifest"
    for name in ["ActionUIWinUISmoke.exe.manifest", "ActionUIWinUIPreview.exe.manifest",
                 "ActionUIWinUIAddOnPreview.exe.manifest", "ActionUIWinUIViewCheck.exe.manifest"]:
        shutil.copy2(manifest, bin_path / name)
    png = results / "swift-smoke.png"
    step = run_step("swift-smoke", [program, png], results, env, cwd=bin_path, timeout=SMOKE_TIMEOUT_SECONDS)
    summary["steps"].append(step)
    summary["findings"] += [line for line in (results / step["log"]).read_text(encoding="utf-8", errors="replace")
                            .splitlines() if line.startswith("smoke:")]
    passed = step["status"] == 0 and png.is_file() and png.stat().st_size > 0 and (library_built or not (quick or hosts))
    if library_built:
        step = run_step("view-check", [bin_path / "ActionUIWinUIViewCheck.exe", results], results, env, cwd=bin_path,
                        timeout=SMOKE_TIMEOUT_SECONDS)
        summary["steps"].append(step)
        summary["findings"] += [line for line in (results / step["log"]).read_text(encoding="utf-8", errors="replace")
                                .splitlines() if line.startswith("check:")]
        passed = step["status"] == 0 and passed
    if quick:
        # What trying a change needs: the MCP server and the library package (its DLLs and the scripts' PATH).
        passed = check_mcp_and_package(shim_out, results, summary, msvc, env, host_build, mcp_package) and passed
        if actionui_package:
            made = make_actionui_package(shim_out, results, summary, msvc, env, host_build["licenses"])
            passed = made is not None and passed
        if library_built:
            passed = make_library_package(bin_path, results, summary, msvc, host_build["licenses"]) is not None and passed
        summary["findings"].append("quick: the previews and the language and app checks were not run")
        return passed
    # The programs that load ActionUI.dll, and the library package, need it built.
    if hosts and library_built:
        passed = check_c_adapter(bin_path, results, summary, msvc, env) and passed
        passed = check_c_app(bin_path, results, summary, msvc, env) and passed
        passed = check_host_app(bin_path, results, summary, msvc, env, host_build) and passed
    if apps:
        passed = check_viewer(shim_out, bin_path, results, summary, env) and passed
        passed = check_demo(shim_out, bin_path, results, summary, env, msvc, host_build["licenses"]) and passed
        passed = check_mcp_and_package(shim_out, results, summary, msvc, env, host_build, mcp_package) and passed
        if actionui_package:
            made = make_actionui_package(shim_out, results, summary, msvc, env, host_build["licenses"])
            passed = made is not None and passed
    if hosts and library_built:
        package = make_library_package(bin_path, results, summary, msvc, host_build["licenses"])
        passed = package is not None and passed
        if package is not None:
            passed = check_python(package, results, summary, msvc) and passed
            passed = check_node(package, results, summary, msvc) and passed
            passed = check_rust(package, results, summary, msvc) and passed
    if previews:
        passed = render_previews(preview, REPO_DIR / "ActionUIWinUI" / "Apps" / "Preview" / "TestFiles", PREVIEW_OPTIONS,
                                 REAL_INPUT_EXPECTATIONS, "preview", bin_path, results, summary, env) and passed
    if hosts and library_built:
        passed = render_previews(bin_path / "ActionUIWinUIAddOnPreview.exe",
                                 REPO_DIR / "ActionUIWinUI" / "Apps" / "Preview" / "TestFiles" / "AddOns", ADD_ON_PREVIEW_OPTIONS,
                                 {}, "add-on-preview", bin_path, results, summary, env) and passed
        passed = check_diff_files(bin_path / "ActionUIWinUIAddOnPreview.exe", results, summary, env) and passed
        passed = check_web_images(bin_path / "ActionUIWinUIAddOnPreview.exe", bin_path, results, summary, env) and passed
        passed = check_preview_window(bin_path / "ActionUIWinUIAddOnPreview.exe", results, summary, env) and passed
        passed = check_quicklook_buttons(bin_path / "ActionUIWinUIAddOnPreview.exe", results, summary, env) and passed
        # With the add-on preview, as the shares reach the add-ons' content too.
        passed = check_share_reads(preview, bin_path / "ActionUIWinUIAddOnPreview.exe", bin_path, results, summary, env) and passed
    elif hosts:
        passed = check_share_reads(preview, None, bin_path, results, summary, env) and passed
    if previews:
        passed = check_web_downloads(preview, bin_path, results, summary, env) and passed
        passed = check_ambient_identity(preview, bin_path, results, summary, env) and passed
    return passed


def check_mcp(shim_out, results, summary, env):
    """Builds the MCP server's package (Apps/ActionUIMCP) for Windows and runs its tests: for now the protocol
    layer's (MCPStdioTests), which link ActionUI (they parse JSON with it, as on Linux), so the shim's import
    library is on the linker path and its folder on PATH. True when they built without warnings and passed."""
    scratch = ["--package-path", str(REPO_DIR / "Apps" / "ActionUIMCP"),
               "--scratch-path", str(REPO_DIR / ".build" / "ci-windows-mcp"), "--manifest-cache", "none"]
    # The overlay packages' working trees, as the library build takes them (the server links the same add-ons).
    if not edit_overlay_dependencies(scratch, results, summary, env):
        return False
    build = run_step("mcp-build", ["swift", "build", "--build-tests"] + scratch + ["-Xswiftc", f"-L{shim_out}"], results, env)
    summary["steps"].append(build)
    if build["status"] != 0:
        summary["errors"] = first_errors(results / build["log"])
        return False
    if fails_on_warnings(build, results, summary):
        return False
    test_env = dict(env, PATH=f"{shim_out};{env.get('PATH', '')}")
    test = run_step("mcp-test", ["swift", "test", "--skip-build"] + scratch, results, test_env)
    summary["steps"].append(test)
    if test["status"] != 0:
        summary["errors"] = first_errors(results / test["log"])
    counts = testing_counts(results / test["log"])
    summary["findings"].append(f"MCP server tests: {counts}" if counts else "MCP server tests: no Swift Testing total")
    return test["status"] == 0


# The add-ons the Windows server links (Apps/ActionUIMCP/Package.swift, windowsPackage): their schemas and pages go
# in, and the licenses of the packages they link.
MCP_ADD_ONS = ["ActionUICachedImage", "ActionUIDiff", "ActionUIQuickLook", "ActionUIRichText"]
MCP_LINKED_PACKAGES = ["RichText", "AsyncImageCache", "DiffView"]
# What the demo, the viewer and ActionUI.dll link, which have every add-on that works on Windows.
ADD_ON_LINKED_PACKAGES = MCP_LINKED_PACKAGES + ["ChatView"]


def copy_mcp_docs(source, target):
    """A documentation folder as the server serves it, into `target`: the element pages and templates, and for the
    core the guide and the element index."""
    for folder in ["Schemas", "Elements"]:
        shutil.copytree(source / folder, target / folder)
    for page in ["ActionUI-JSON-Guide.md", "ActionUI-Elements.md"]:
        if (source / page).is_file():
            shutil.copy2(source / page, target / page)


def check_mcp_and_package(shim_out, results, summary, msvc, env, host_build, mcp_package):
    """check_mcp, then with `mcp_package` make_mcp_package when the tests passed. True when each passed."""
    if not check_mcp(shim_out, results, summary, env):
        return False
    return not mcp_package or make_mcp_package(shim_out, results, summary, msvc, env,
                                               host_build["licenses"]) is not None


def check_packaged_mcp(server, results, summary):
    """Starts the packaged server from an empty folder, with only its bin folder and Windows' own on PATH, and asks
    it what needs the package's layout: validate_ui with the core schemas (a property typo is found) and an add-on's
    (Diff is known), an add-on's element page, and a screenshot of ActionUI JSON it renders without showing it (the
    shim, the Windows App Runtime and the Swift runtime from the package). The server falls back to the schemas and
    pages of the checkout it was built from, which is on this machine, so validate_ui of Chat (an add-on this
    server does not have) must find no schema: then the schemas are the package's. The pages cannot be told apart
    from the checkout's: the check shows that they are served, and make_mcp_package put them where the server looks
    (share/actionui/docs/<Name>). True when each answered as expected."""
    system_root = os.environ.get("SystemRoot", r"C:\Windows")
    env = dict(os.environ, PATH=f"{server.parent};{system_root}\\System32;{system_root}")
    env.pop("ACTIONUI_MCP_SCHEMA_DIR", None)
    folder = results / "mcp-package-run"
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True, exist_ok=True)
    requests = [
        {"jsonrpc": "2.0", "id": 0, "method": "initialize", "params": {
            "protocolVersion": "2025-11-25", "clientInfo": {"name": "ci-windows"}, "capabilities": {}}},
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
        {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {
            "name": "validate_ui", "arguments": {"ui": {"type": "Text", "properties": {"txt": "hi"}}}}},
        {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {
            "name": "validate_ui", "arguments": {"ui": {"type": "Diff", "properties": {"oldText": "a", "newText": "b"}}}}},
        {"jsonrpc": "2.0", "id": 3, "method": "resources/read", "params": {"uri": "actionui://docs/elements/Diff"}},
        {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {
            "name": "screenshot", "arguments": {"ui": {"type": "Text", "properties": {"text": "Packaged"}},
                                                "width": 200, "height": 60}}},
        {"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {
            "name": "validate_ui", "arguments": {"ui": {"type": "Chat", "properties": {}}}}}]
    expected = {1, 2, 3, 4, 5}
    started = time.monotonic()
    answers = {}
    log_lines = []
    note = ""
    status = None
    try:
        process = subprocess.Popen([str(server)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                   stderr=subprocess.STDOUT, cwd=folder, env=env)
    except OSError as error:
        process, note = None, f"could not start: {error}"
    if process is not None:
        lines = queue.Queue()

        def read():
            for line in process.stdout:
                lines.put(line)
            lines.put(None)

        threading.Thread(target=read, daemon=True).start()
        # LF only, as an MCP client writes it. A server that ended at once (a DLL it needs is missing) closed the
        # pipe, and the write fails (on Windows as "Invalid argument").
        try:
            process.stdin.write("".join(json.dumps(r) + "\n" for r in requests).encode("utf-8"))
            process.stdin.flush()
        except OSError as error:
            note = f"its input could not be written: {error}"
        deadline = time.monotonic() + 60
        while not expected <= answers.keys() and time.monotonic() < deadline:
            try:
                line = lines.get(timeout=0.5)
            except queue.Empty:
                continue
            if line is None:
                break
            text = line.decode("utf-8", errors="replace")
            log_lines.append(text.rstrip("\r\n"))
            try:
                message = json.loads(text)
            except json.JSONDecodeError:
                continue
            if isinstance(message, dict) and "id" in message:
                answers[message["id"]] = message
        # The end of input ends the server. Closing flushes again what a failed write left in the buffer, which
        # fails the same way; that failure is already in the note.
        try:
            process.stdin.close()
        except OSError:
            pass
        try:
            status = process.wait(timeout=15)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
            note = (note + "; " if note else "") + "did not end within 15 s of the end of its input"
        if not expected <= answers.keys():
            note = (note + "; " if note else "") + f"answered {sorted(k for k in answers if k)} of {sorted(expected)}"
    (results / "mcp-package-run.log").write_text("\n".join(log_lines) + "\n", encoding="utf-8")
    summary["steps"].append({"step": "mcp-package-run", "status": status, "seconds": round(time.monotonic() - started, 1),
                             "note": note, "log": "mcp-package-run.log"})
    typo = (answers.get(1) or {}).get("result", {}).get("structuredContent") or {}
    add_on = (answers.get(2) or {}).get("result", {}).get("structuredContent") or {}
    page = (answers.get(3) or {}).get("result", {}).get("contents") or []
    shot = (answers.get(4) or {}).get("result", {}).get("content") or []
    chat = (answers.get(5) or {}).get("result", {}).get("structuredContent") or {}
    checks = [("the core schemas find a property typo", any("possible typo" in w for w in typo.get("warnings", []))),
              ("the add-on schemas know Diff", add_on.get("ok") is True and add_on.get("warnings") == []),
              ("the add-on's element page is served", any(item.get("text") for item in page if isinstance(item, dict))),
              ("a screenshot of unshown ActionUI JSON is a PNG",
               any(isinstance(item, dict) and item.get("type") == "image" and item.get("mimeType") == "image/png"
                   and item.get("data") for item in shot)),
              ("only the package's schemas are read (Chat has none)",
               any("'Chat'" in e and "no schema found" in e for e in chat.get("errors", [])))]
    for label, passed in checks:
        summary["findings"].append(f"MCP package, its server from its own folder: {label}: {'yes' if passed else 'NO'}")
    return status == 0 and all(passed for _, passed in checks)


def make_mcp_package(shim_out, results, summary, msvc, env, licenses):
    """The MCP server for Windows as a folder and a zip, the counterpart of Scripts/make-linux-mcp-package.sh's:

        actionui-mcp-<version>-windows-<arch>/
          bin/                          actionui-mcp.exe (a release build) and its manifest, and every DLL it loads
                                        that Windows does not have: the WinUI shim, the Windows App SDK bootstrapper,
                                        the Swift runtime, the Visual C++ runtime; and WebView2's WinRT component
                                        (web pages)
          share/actionui/schemas/       the element schemas the server checks ActionUI JSON with
          share/actionui/schemas/add-ons/<AddOn>/   the schemas of the add-ons the Windows server has
          share/actionui/docs/<Name>/   the element reference it serves as MCP resources
          LICENSE.txt, LICENSE-MaterialSymbols.txt, LICENSE-FluentSystemIcons.txt (the symbol outlines in the shim),
          LICENSE-WebView2.txt, LICENSE-WindowsAppSDK.txt, LICENSE-CppWinRT.txt, LICENSE-Swift.txt,
          LICENSE-RichText.txt, LICENSE-AsyncImageCache.txt, LICENSE-DiffView.txt
          Install.cmd, setup/ (its scripts and install.json)   the installer (add_installer):
                                        installs it for the user, its bin folder on the user's PATH
          SHA256SUMS.txt                every other file's SHA-256
        actionui-mcp-<version>-windows-<arch>.zip and .zip.sha256

    The server finds its schemas and documentation from its own place (share\\actionui beside bin), so the folder
    stays together; unpack it anywhere, or install it with Install.cmd. It needs the Windows App Runtime on the
    machine (Install.ps1 offers Microsoft's installer), and WebView2's runtime for web pages. The package's server is
    then started from its own folder (check_packaged_mcp), and the package installed and uninstalled (check_install). Returns the zip, or
    None (with findings)."""
    findings = summary["findings"]
    # Not --only-use-versions-from-resolved-file, as on Linux: Apps/ActionUIMCP/Package.resolved pins the versions the
    # add-ons ask for on macOS and Linux, and they ask for later ones on Windows.
    scratch = ["--package-path", str(REPO_DIR / "Apps" / "ActionUIMCP"),
               "--scratch-path", str(REPO_DIR / ".build" / "ci-windows-mcp"), "--manifest-cache", "none",
               "-c", "release"]
    build = run_step("mcp-release-build", ["swift", "build", "--product", "actionui-mcp"] + scratch
                     + ["-Xswiftc", f"-L{shim_out}"], results, env)
    summary["steps"].append(build)
    if build["status"] != 0:
        summary["errors"] = first_errors(results / build["log"])
        return None
    if fails_on_warnings(build, results, summary):
        return None
    shown = capture(["swift", "build"] + scratch + ["--show-bin-path"]).splitlines()
    server = Path(shown[-1].strip()) / "actionui-mcp.exe" if shown else Path()
    if not server.is_file():
        findings.append(f"MCP package: no actionui-mcp.exe in {server.parent}")
        return None
    swift_runtime = swift_runtime_folder(msvc)
    if swift_runtime is None:
        findings.append("MCP package: no folder on PATH holds swiftCore.dll")
        return None
    # The version the server states ("actionui-mcp 0.6.1"); it names the folder, which is removed and replaced:
    # only letters, digits, dots, plus signs and hyphens, so no "\\" or ".." in it can move what is removed.
    try:
        stated = subprocess.run([str(server), "--version"], capture_output=True, text=True, errors="replace",
                                timeout=60, env=dict(env, PATH=f"{shim_out};{swift_runtime};{env.get('PATH', '')}"))
    except (OSError, subprocess.TimeoutExpired) as error:
        findings.append(f"MCP package: {server} --version failed: {error}")
        return None
    version = (stated.stdout.strip() or stated.stderr.strip()).removeprefix("actionui-mcp ")
    if stated.returncode != 0 or not re.fullmatch(r"[A-Za-z0-9+-][A-Za-z0-9.+-]*", version):
        findings.append(f"MCP package: could not read the version from {stated.stdout.strip()!r} "
                        f"(exit {stated.returncode}) {stated.stderr.strip()[-300:]}")
        return None
    # DLLs from two places only, as the library package's: the shim's folder (the shim, the bootstrapper and
    # WebView2's component, checked there) and the Swift runtime's.
    dlls, missing = dll_closure(server, [shim_out, swift_runtime], msvc)
    system32 = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32"
    unknown = [name for name in missing if name not in WINDOWS_APP_RUNTIME_DLLS and not (system32 / name).is_file()]
    if unknown:
        findings.append("MCP package: not in the build, the Swift runtime, Windows or the Windows App Runtime: "
                        f"{', '.join(unknown)}")
        return None
    checkouts = REPO_DIR / ".build" / "ci-windows-mcp" / "checkouts"
    absent = [name for name in MCP_LINKED_PACKAGES if not (checkouts / name / "LICENSE").is_file()]
    if absent:
        findings.append(f"MCP package: no license of {', '.join(absent)} in {checkouts}")
        return None
    name = f"actionui-mcp-{version}-windows-{windows_arch()}"
    output = REPO_DIR / ".build" / "ci-windows-package"
    package = output / name
    archive = output / f"{name}.zip"
    if not remove_package(package, archive, "MCP package", findings):
        return None
    (package / "bin").mkdir(parents=True)
    for dll in dlls + [shim_out / WEBVIEW2_CORE]:
        shutil.copy2(dll, package / "bin" / dll.name)
    # The programs' manifest (supported Windows versions, per-monitor DPI), as the preview tools have.
    shutil.copy2(REPO_DIR / "ActionUIWinUI" / "Apps" / "Smoke" / "ActionUIWinUISmoke.exe.manifest",
                 package / "bin" / "actionui-mcp.exe.manifest")
    share = package / "share" / "actionui"
    (share / "schemas").mkdir(parents=True)
    for schema in sorted((REPO_DIR / "ActionUIVerifier" / "Schemas").glob("*.json")):
        shutil.copy2(schema, share / "schemas" / schema.name)
    copy_mcp_docs(REPO_DIR / "Documentation", share / "docs" / "ActionUI")
    for add_on in MCP_ADD_ONS:
        target = share / "schemas" / "add-ons" / add_on
        target.mkdir(parents=True)
        for schema in sorted((REPO_DIR / "Add-ons" / add_on / "Schemas").glob("*.json")):
            shutil.copy2(schema, target / schema.name)
        copy_mcp_docs(REPO_DIR / "Add-ons" / add_on / "Documentation", share / "docs" / add_on)
    shutil.copy2(REPO_DIR / "LICENSE.txt", package / "LICENSE.txt")
    if not copy_licenses(licenses, package, "MCP package", findings):
        return None
    for linked in MCP_LINKED_PACKAGES:
        # The text only: SwiftPM's checkouts are read-only, and a read-only copy could not be replaced.
        shutil.copyfile(checkouts / linked / "LICENSE", package / f"LICENSE-{linked}.txt")
    if not write_symbol_licenses(package, "MCP package", summary):
        return None
    if not copy_crt(sorted((package / "bin").glob("*.*")), package / "bin", msvc, "MCP package", findings):
        return None
    add_installer(package, {
        "id": "ActionUI MCP",
        "name": "ActionUI MCP server",
        "folder": "ActionUI MCP",
        "version": version,
        "path": ["bin"],
        "shortcuts": [],
        "icon": "bin\\actionui-mcp.exe",
        "notes": ["Add it to an MCP client by its name, actionui-mcp (no arguments). For Claude Code:",
                  "    claude mcp add --scope user actionui -- actionui-mcp",
                  "Restart terminals and clients that are open now: they do not know the name yet. If a client does not find "
                  "it, or you installed with -NoPath, give the full path, in quotes: "
                  "\"{install}\\bin\\actionui-mcp.exe\""],
    }, [
        "The ActionUI MCP server: an MCP client (Claude Code, Claude Desktop, ...) starts bin\\actionui-mcp.exe, which",
        "shows native windows and dialogs for it. Once installed, add it to the client by its name, actionui-mcp, with no",
        "arguments. For Claude Code:",
        "    claude mcp add --scope user actionui -- actionui-mcp",
        "Restart terminals and clients that were open during the installation: they do not know the name yet. If a client",
        "does not find it, give the full path, in quotes: \"<the installed folder>\\bin\\actionui-mcp.exe\"",
    ])
    names = sorted(path.name for path in (package / "bin").iterdir())
    findings.append(f"MCP package: {len(names)} files in bin: {', '.join(names)}")
    write_checksums(package, "MCP package", summary)
    if not check_packaged_mcp(package / "bin" / "actionui-mcp.exe", results, summary):
        return None
    if not check_install(package, "MCP package", ["bin\\actionui-mcp.exe", "--version"], results, summary):
        return None
    zip_package(package, archive, "MCP package", findings)
    return archive



# The programs of the ActionUI package: (what, its SwiftPM package, scratch folder, product, whether it links the WinUI
# shim, the package folder it goes in). The demo has a folder of its own: its JSON files and images, in its Resources
# and Assets folders, would be the viewer's own app resources (trusted, and found by name) in a shared one.
ACTIONUI_PACKAGE_PROGRAMS = [
    ("demo", REPO_DIR / "ActionUIWinUI" / "Apps" / "Demo", "ci-windows-demo", "ActionUIWinUIDemo", True, "demo"),
    ("viewer", REPO_DIR / "Apps" / "ActionUIViewer", "ci-windows-viewer", "ActionUIViewer", True, "bin"),
    ("verifier", REPO_DIR / "Apps" / "ActionUIVerifier", "ci-windows-verifier", "actionui-verify", False, "bin"),
]


def actionui_version():
    """The version ActionUI states (ActionUIVersion.string), checked to be fit for a file name, or None."""
    text = (REPO_DIR / "ActionUI" / "Core" / "Common" / "ActionUIVersion.swift").read_text(encoding="utf-8")
    found = re.search(r'public static let string = "([^"]*)"', text)
    if found is None or not re.fullmatch(r"[A-Za-z0-9+-][A-Za-z0-9.+-]*", found.group(1)):
        return None
    return found.group(1)


def make_actionui_package(shim_out, results, summary, msvc, env, licenses):
    """ActionUI for Windows as a folder and a zip: the demo app, the viewer and the verifier, release builds, for people
    who try ActionUI or check their ActionUI JSON without building it:

        actionui-<version>-windows-<arch>/
          demo/                         ActionUIWinUIDemo.exe (the test app's counterpart) and its manifest, its
                                        Resources and Assets folders (its JSON files and images, where a Windows
                                        program keeps them), and every DLL it loads that Windows does not have: the
                                        WinUI shim, the Windows App SDK bootstrapper, the Swift runtime, the Visual C++
                                        runtime; and WebView2's WinRT component (web pages)
          bin/                          ActionUIViewer.exe (shows a JSON file in a window) and its manifest,
                                        actionui-verify.exe (checks one), and one copy of the DLLs the two load, as for
                                        the demo
          share/actionui/schemas/       the element schemas the verifier checks with, found from its own place
          share/actionui/schemas/add-ons/<AddOn>/   the add-ons' schemas, each add-on's JSON being checkable
          LICENSE.txt, LICENSE-MaterialSymbols.txt, LICENSE-FluentSystemIcons.txt (the symbol outlines in the shim),
          LICENSE-WebView2.txt, LICENSE-WindowsAppSDK.txt, LICENSE-CppWinRT.txt, LICENSE-Swift.txt,
          LICENSE-RichText.txt, LICENSE-AsyncImageCache.txt, LICENSE-DiffView.txt, LICENSE-ChatView.txt
          README.txt, Install.cmd, setup/ (its scripts and install.json)   the installer
                                        (add_installer): bin on the user's PATH, the demo in the Start menu
          SHA256SUMS.txt                every other file's SHA-256
        actionui-<version>-windows-<arch>.zip and .zip.sha256

    The viewer and the verifier share bin, so its DLLs are carried once there; a DLL name the two would load from
    different files stops the package. The programs then run from the package (check_packaged_actionui), and the
    package is installed and uninstalled (check_install). Returns the zip, or None (with findings)."""
    findings = summary["findings"]
    version = actionui_version()
    if version is None:
        findings.append("ActionUI package: could not read a version fit for a file name from ActionUIVersion.swift")
        return None
    swift_runtime = swift_runtime_folder(msvc)
    if swift_runtime is None:
        findings.append("ActionUI package: no folder on PATH holds swiftCore.dll")
        return None
    system32 = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32"
    # Each package folder's DLLs by lowercase name, and the programs going in it.
    folders = {}
    licenses_from = None
    for what, package_path, scratch_name, product, links_shim, folder_name in ACTIONUI_PACKAGE_PROGRAMS:
        scratch = ["--package-path", str(package_path), "--scratch-path", str(REPO_DIR / ".build" / scratch_name),
                   "--manifest-cache", "none", "-c", "release"]
        build = run_step(f"actionui-package-{what}-build", ["swift", "build", "--product", product] + scratch
                         + (["-Xswiftc", f"-L{shim_out}"] if links_shim else []), results, env)
        summary["steps"].append(build)
        if build["status"] != 0:
            summary["errors"] = first_errors(results / build["log"])
            return None
        if fails_on_warnings(build, results, summary):
            return None
        shown = capture(["swift", "build"] + scratch + ["--show-bin-path"]).splitlines()
        program = Path(shown[-1].strip()) / f"{product}.exe" if shown else Path()
        if not program.is_file():
            findings.append(f"ActionUI package: no {product}.exe in {program.parent}")
            return None
        # The shim's DLLs come from the shim's folder: a copy left beside the program would be found first and shipped
        # in place of this run's.
        for stale in ["ActionUIWinUIShim.dll", "Microsoft.WindowsAppRuntime.Bootstrap.dll", WEBVIEW2_CORE]:
            (program.parent / stale).unlink(missing_ok=True)
        closure, missing = dll_closure(program, [program.parent, shim_out, swift_runtime], msvc)
        unknown = [name for name in missing if name not in WINDOWS_APP_RUNTIME_DLLS and not (system32 / name).is_file()]
        if unknown:
            findings.append(f"ActionUI package: {program.name} needs what is not in the build, the Swift runtime, Windows "
                            f"or the Windows App Runtime: {', '.join(unknown)}")
            return None
        # One copy of each name in a folder: two programs needing different files of one name cannot share it.
        dlls = folders.setdefault(folder_name, {})
        for path in closure:
            key = path.name.lower()
            if key in dlls and dlls[key] != path and sha256_of(dlls[key]) != sha256_of(path):
                findings.append(f"ActionUI package: {path.name} differs between {dlls[key]} and {path}: the programs "
                                f"cannot share {folder_name}")
                return None
            dlls.setdefault(key, path)
        if links_shim:
            dlls.setdefault(WEBVIEW2_CORE.lower(), shim_out / WEBVIEW2_CORE)
        if what == "demo":
            licenses_from = REPO_DIR / ".build" / scratch_name / "checkouts"
    absent = [name for name in ADD_ON_LINKED_PACKAGES if not (licenses_from / name / "LICENSE").is_file()]
    if absent:
        findings.append(f"ActionUI package: no license of {', '.join(absent)} in {licenses_from}")
        return None
    name = f"actionui-{version}-windows-{windows_arch()}"
    output = REPO_DIR / ".build" / "ci-windows-package"
    package = output / name
    archive = output / f"{name}.zip"
    if not remove_package(package, archive, "ActionUI package", findings):
        return None
    for folder_name, dlls in folders.items():
        (package / folder_name).mkdir(parents=True)
        for path in dlls.values():
            shutil.copy2(path, package / folder_name / path.name)
    # The windowed programs' manifest (supported Windows versions, per-monitor DPI), as the preview tools have.
    manifest = REPO_DIR / "ActionUIWinUI" / "Apps" / "Smoke" / "ActionUIWinUISmoke.exe.manifest"
    shutil.copy2(manifest, package / "demo" / "ActionUIWinUIDemo.exe.manifest")
    shutil.copy2(manifest, package / "bin" / "ActionUIViewer.exe.manifest")
    copy_demo_resources(package / "demo")
    schemas = package / "share" / "actionui" / "schemas"
    schemas.mkdir(parents=True)
    for schema in sorted((REPO_DIR / "ActionUIVerifier" / "Schemas").glob("*.json")):
        shutil.copy2(schema, schemas / schema.name)
    # Every add-on's schemas, as the Linux verifier package has them.
    for add_on_schemas in sorted((REPO_DIR / "Add-ons").glob("*/Schemas")):
        files = sorted(add_on_schemas.glob("*.json"))
        if files:
            target = schemas / "add-ons" / add_on_schemas.parent.name
            target.mkdir(parents=True)
            for schema in files:
                shutil.copy2(schema, target / schema.name)
    shutil.copy2(REPO_DIR / "LICENSE.txt", package / "LICENSE.txt")
    if not copy_licenses(licenses, package, "ActionUI package", findings):
        return None
    for linked in ADD_ON_LINKED_PACKAGES:
        # The text only: SwiftPM's checkouts are read-only, and a read-only copy could not be replaced.
        shutil.copyfile(licenses_from / linked / "LICENSE", package / f"LICENSE-{linked}.txt")
    if not write_symbol_licenses(package, "ActionUI package", summary):
        return None
    for folder_name in folders:
        folder = package / folder_name
        if not copy_crt(sorted(folder.glob("*.*")), folder, msvc, f"ActionUI package ({folder_name})", findings):
            return None
    add_installer(package, {
        "id": "ActionUI",
        "name": "ActionUI",
        "folder": "ActionUI",
        "version": version,
        "path": ["bin"],
        "shortcuts": [{"name": "ActionUI Demo", "target": "demo\\ActionUIWinUIDemo.exe"}],
        "icon": "demo\\ActionUIWinUIDemo.exe",
        "notes": ["Try it: ActionUI Demo in the Start menu. In a terminal opened from now on: ActionUIViewer <file.json> "
                  "shows ActionUI JSON in a window, and actionui-verify <file.json> checks it."],
    }, [
        "ActionUI: native Windows UI described in JSON.",
        "    demo\\ActionUIWinUIDemo.exe   the demo: every element, from the demo's own JSON files",
        "    bin\\ActionUIViewer.exe       shows an ActionUI JSON file in a window: ActionUIViewer <file.json>",
        "    bin\\actionui-verify.exe      checks ActionUI JSON against the element schemas: actionui-verify <file.json>",
    ])
    for folder_name in folders:
        names = sorted(path.name for path in (package / folder_name).iterdir() if path.is_file())
        findings.append(f"ActionUI package: {len(names)} files in {folder_name}: {', '.join(names)}")
    write_checksums(package, "ActionUI package", summary)
    if not check_packaged_actionui(package, results, summary, env):
        return None
    if not check_install(package, "ActionUI package",
                         ["bin\\actionui-verify.exe",
                          str(REPO_DIR / "ActionUIVerifierTests" / "Parity" / "fixtures" / "good-chart-nested.json")],
                         results, summary, accepted=(0, 2)):
        return None
    zip_package(package, archive, "ActionUI package", findings)
    return archive


def check_packaged_actionui(package, results, summary, env):
    """Runs the ActionUI package's programs from their folders, with only that folder and Windows' own on PATH and an
    empty current folder: the demo's launcher and the viewer on a test file each make a screenshot, and the verifier
    accepts a valid file (exit 0, or 2 for warnings only) and refuses an invalid one (exit 1). Then, in a copy of the
    package's bin and share with one more schema, of a type no checkout has, the verifier accepts that type: it found
    the package's schemas from its own place (share\\actionui beside bin), not those of the checkout it was built from,
    which it falls back to and which are on this machine. True when each answered as expected."""
    system_root = os.environ.get("SystemRoot", r"C:\Windows")

    def env_for(folder):
        run_env = {key: value for key, value in env.items() if key.upper() != "PATH"}
        run_env["PATH"] = f"{folder};{system_root}\\System32;{system_root}"
        return run_env

    work = results / "actionui-package-run"
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    # The package's bin and share with a schema of its own: what the verifier accepts shows which schemas it read.
    probe = results / "actionui-package-probe"
    shutil.rmtree(probe, ignore_errors=True)
    shutil.copytree(package / "bin", probe / "bin")
    shutil.copytree(package / "share", probe / "share")
    spacer = json.loads((REPO_DIR / "ActionUIVerifier" / "Schemas" / "Spacer.json").read_text(encoding="utf-8"))
    spacer["type"] = "ActionUIPackageProbe"
    (probe / "share" / "actionui" / "schemas" / "ActionUIPackageProbe.json").write_text(json.dumps(spacer, indent=2),
                                                                                        encoding="utf-8")
    probe_json = work / "probe.json"
    probe_json.write_text('{"type": "ActionUIPackageProbe", "id": 1}\n', encoding="utf-8")
    fixtures = REPO_DIR / "ActionUIVerifierTests" / "Parity" / "fixtures"
    demo, bin_folder = package / "demo", package / "bin"
    # (name, command, its folder, accepted exit codes, whether it makes a screenshot)
    runs = [
        ("actionui-package-demo", [demo / "ActionUIWinUIDemo.exe"], demo, (0,), True),
        ("actionui-package-viewer", [bin_folder / "ActionUIViewer.exe",
                                     REPO_DIR / "ActionUIWinUI" / "Apps" / "Preview" / "TestFiles" / "Controls.json"],
         bin_folder, (0,), True),
        ("actionui-package-verify-good", [bin_folder / "actionui-verify.exe", fixtures / "good-chart-nested.json"],
         bin_folder, (0, 2), False),
        ("actionui-package-verify-bad", [bin_folder / "actionui-verify.exe", fixtures / "bad-view.json"], bin_folder,
         (1,), False),
        ("actionui-package-verify-own-schemas", [probe / "bin" / "actionui-verify.exe", probe_json], probe / "bin",
         (0, 2), False),
    ]
    passed = True
    for name, command, folder, accepted, wants_png in runs:
        png = results / f"{name}.png"
        png.unlink(missing_ok=True)
        step = run_step(name, command + (["--screenshot", png] if wants_png else []), results, env_for(folder),
                        cwd=work, timeout=SMOKE_TIMEOUT_SECONDS)
        summary["steps"].append(step)
        answered = step["status"] in accepted and (not wants_png or (png.is_file() and png.stat().st_size > 0))
        summary["findings"].append(f"ActionUI package: {name}: exit {step['status']}"
                                   + (f", {'a PNG' if png.is_file() else 'no PNG'}" if wants_png else "")
                                   + f" ({'as expected' if answered else 'NOT as expected'})")
        # The exit code is the answer, not the step's failure.
        step["status"] = 0 if answered else (step["status"] or 1)
        passed = passed and answered
    shutil.rmtree(probe, ignore_errors=True)
    return passed


def has_preview_handler(extension):
    """Whether Windows has a preview handler (what File Explorer's preview pane shows) for files of `extension`."""
    text = ctypes.create_unicode_buffer(64)
    length = ctypes.c_uint32(len(text))
    shell_extension = 16  # ASSOCSTR_SHELLEXTENSION
    return ctypes.windll.shlwapi.AssocQueryStringW(0, shell_extension, extension, "{8895b1c6-b41f-4c1c-a562-0d564250836f}",
                                                   text, ctypes.byref(length)) == 0


def check_preview_window(add_on_preview, results, summary, env):
    """The "Preview" button of the QuickLook add-on's element: an RTF file shows in a window by the handler that Windows has,
    twice, the second window in place of the first; one marked as from a restricted site does not, and the element says so.
    A saved web page has no such button. True when it passed, or this Windows has no handler for RTF."""
    if not has_preview_handler(".rtf"):
        summary["findings"].append("preview window: not checked, as this Windows has no preview handler for RTF")
        return True
    folder = Path(os.path.abspath(results / "preview-window"))
    folder.mkdir(parents=True, exist_ok=True)
    for name in ["note.rtf", "blocked.rtf"]:
        (folder / name).write_bytes(rb"{\rtf1\ansi Hello {\b bold} text.\par}")
    (folder / "page.mhtml").write_bytes(b"MIME-Version: 1.0\r\nContent-Type: text/html\r\n\r\n<p>\x00page</p>\r\n")
    # As Windows marks a downloaded file.
    with open(f"{folder / 'blocked.rtf'}:Zone.Identifier", "w", encoding="ascii") as mark:
        mark.write("[ZoneTransfer]\r\nZoneId=4\r\n")
    ui_file = folder / "preview-window.json"
    ui_file.write_text(json.dumps({"type": "HStack", "id": 1, "properties": {"spacing": 8, "padding": 12}, "children": [
        {"type": "QuickLook", "id": identifier, "properties": {"filePath": str(folder / name)}}
        for identifier, name in [(2, "note.rtf"), (3, "blocked.rtf"), (4, "page.mhtml")]]}), encoding="utf-8")
    shown = ["--invoke-part", "2", "0", "--wait-for-log", f"a preview window shows {folder / 'note.rtf'}", "40000", "--delay", "500"]
    step = run_step("preview-window", [add_on_preview, ui_file, results / "preview-window.png", "900", "360", "--no-launch",
                                       "--delay", "1000"] + shown + shown
                    + ["--invoke-part", "3", "0", "--wait-for-log",
                       f"no preview window for {folder / 'blocked.rtf'}: Windows allows no preview of the file", "10000",
                       # Its only button is "Open".
                       "--expect-no-part", "4", "1", "--delay", "500"],
                    results, env, cwd=folder, timeout=SMOKE_TIMEOUT_SECONDS)
    summary["steps"].append(step)
    passed = step["status"] == 0
    summary["findings"].append("preview window: passed: an RTF file shows, one from a restricted site does not" if passed
                               else "preview window: FAILED")
    return passed


def check_quicklook_buttons(add_on_preview, results, summary, env):
    """Which buttons the QuickLook add-on's element offers: "Open", in the header or else under the file's information;
    none with a trust policy that refuses links to files, which is logged once for each element, while "Preview" (when
    this Windows has a handler for RTF) stays and works; and no header when the host turned it off. No "Open" is pressed.
    True when every run passed."""
    folder = Path(os.path.abspath(results / "quicklook-buttons"))
    folder.mkdir(parents=True, exist_ok=True)
    for name in ["data.bin", "other.bin"]:
        (folder / name).write_bytes(b"\x00\x01\x02\x03")
    (folder / "note.rtf").write_bytes(rb"{\rtf1\ansi Hello.\par}")
    (folder / "text.txt").write_text("Some text\n", encoding="utf-8")
    ui_file = folder / "quicklook-buttons.json"
    ui_file.write_text(json.dumps({"type": "HStack", "id": 1, "properties": {"spacing": 8, "padding": 12}, "children": [
        {"type": "QuickLook", "id": identifier, "properties": {"filePath": str(folder / name), "showsChrome": shows_header}}
        for identifier, name, shows_header in [(2, "data.bin", False), (3, "data.bin", True), (4, "note.rtf", False),
                                               (5, "text.txt", True)]]}), encoding="utf-8")
    has_previewer = has_preview_handler(".rtf")
    previewer = ["--expect-part", "4", "0", "Preview"] if has_previewer else []
    open_after_previewer = ["--expect-part", "4", "1" if has_previewer else "0", "Open"]
    refusal = "Not offering to open a file in its app for element"
    runs = [
        ("quicklook-buttons", ["--expect-part", "2", "0", "Open", "--expect-part", "3", "0", "Open", "--expect-no-part", "3", "1",
                               "--expect-part", "5", "0", "Open", "--forbid-log", refusal] + previewer + open_after_previewer),
        ("quicklook-file-links-refused",
         ["--refuse-file-links", "--expect-no-part", "2", "0", "--expect-no-part", "3", "0", "--expect-no-part", "5", "0",
          "--expect-no-part", "4", "1" if has_previewer else "0"] + previewer
         + (["--invoke-part", "4", "0", "--wait-for-log", f"a preview window shows {folder / 'note.rtf'}", "40000"] if has_previewer else [])
         + ["--set-value", "2", str(folder / "other.bin"), "--delay", "500", "--expect-no-part", "2", "0"]),
        # Element 3's "Open" is with the file's information then; the text of element 5 has no place for one.
        ("quicklook-no-header", ["--no-quicklook-header", "--expect-part", "3", "0", "Open", "--expect-no-part", "5", "0",
                                 "--forbid-log", refusal]),
    ]
    passed = True
    for name, options in runs:
        step = run_step(name, [add_on_preview, ui_file, results / f"{name}.png", "1000", "300", "--delay", "1000"] + options,
                        results, env, cwd=folder, timeout=SMOKE_TIMEOUT_SECONDS)
        if name == "quicklook-file-links-refused":
            log = (results / step["log"]).read_text(encoding="utf-8", errors="replace")
            counts = [log.count(f"{refusal} {identifier} ") for identifier in [2, 3, 4, 5]]
            if counts != [1, 1, 1, 1]:
                step["status"] = step["status"] or 1
                step["note"] = f"refusals logged for elements 2 to 5: {counts}, not one each"
        summary["steps"].append(step)
        passed = passed and step["status"] == 0
        summary["findings"].append(f"{name}: {'passed' if step['status'] == 0 else 'FAILED'} {step['note']}".strip())
    return passed


def check_diff_files(add_on_preview, results, summary, env):
    """Whether the Diff add-on's element reads files on Windows, in the app's own JSON (trusted): a full path with
    backslashes, one with forward slashes, a path relative to the program's current folder and "~\\..." (the
    user's profile folder) each show the file (no failure line); a file it cannot read shows a note, and the
    message names the full path Windows opens: not UTF-8, a folder, NUL (a device, \\\\.\\NUL), over 4 MB,
    missing. True when both runs passed."""
    findings = summary["findings"]
    folder = Path(os.path.abspath(results / "diff-files"))
    folder.mkdir(parents=True, exist_ok=True)
    # Windows line endings (CRLF), as Windows editors write them; one copy with LF only.
    (folder / "old.txt").write_bytes(b"first\r\nsecond\r\nthird\r\n")
    (folder / "new.txt").write_bytes(b"first\r\nsecond, caf\xc3\xa9\r\nthird\r\n")
    (folder / "old-lf.txt").write_bytes(b"first\nsecond\nthird\n")
    (folder / "latin1.txt").write_bytes(b"caf\xe9\n")
    (folder / "folder").mkdir(exist_ok=True)
    big = folder / "big.txt"
    profile = os.environ.get("USERPROFILE", "")
    home_file = Path(profile) / "actionui-diff-check.txt" if profile else None
    readable = [{"type": "Diff", "id": 2, "properties": {"oldFile": str(folder / "old.txt"),
                                                          "newFile": str(folder / "new.txt").replace("\\", "/")}},
                {"type": "Diff", "id": 3, "properties": {"oldFile": "old.txt", "newFile": "new.txt"}},
                {"type": "Diff", "id": 5, "properties": {"oldFile": "old.txt", "newFile": "old-lf.txt"}}]
    if home_file is not None:
        readable.append({"type": "Diff", "id": 4, "properties": {"oldFile": "~\\actionui-diff-check.txt",
                                                                  "newText": "From the profile, changed\n"}})
    unreadable = [{"type": "Diff", "id": 2, "properties": {"oldFile": "latin1.txt", "newFile": "folder"}},
                  {"type": "Diff", "id": 3, "properties": {"oldFile": "NUL", "newFile": "big.txt"}},
                  {"type": "Diff", "id": 4, "properties": {"oldFile": "missing.txt", "newText": ""}}]
    expected = [f"Diff old: '{folder / 'latin1.txt'}' is not readable UTF-8",
                f"Diff new: cannot read '{folder / 'folder'}' (missing",
                "Diff old: cannot read '\\\\.\\NUL' (missing",
                f"Diff new: cannot read '{big}' (missing",
                f"Diff old: cannot read '{folder / 'missing.txt'}' (missing"]
    steps = []
    try:
        big.write_bytes(b"a" * (4 * 1024 * 1024 + 1))
        if home_file is not None:
            home_file.write_text("From the profile\n", encoding="utf-8")
        for name, children, options in [
                # Each CRLF line is a row: 2 and 3 are a line changed among three (4 rows, 64 points, as the
                # add-on's example measures), and 5, CRLF against LF, has no changes (its note, 24 points).
                ("diff-files", readable, ["--expect-height", "2", "64", "--expect-height", "3", "64",
                                          "--expect-height", "5", "24",
                                          "--forbid-log", "Diff old:", "--forbid-log", "Diff new:",
                                          "--forbid-log", "Diff: ", "--forbid-log", "Not reading",
                                          "--forbid-log", "Diff is not available on Windows yet",
                                          "--forbid-log", "creating the element Diff"]),
                ("diff-files-unreadable", unreadable, [option for text in expected for option in ["--expect-log", text]])]:
            ui_file = folder / f"{name}.json"
            ui_file.write_text(json.dumps({"type": "VStack", "id": 1, "properties": {"spacing": 8, "padding": 12},
                                            "children": children}), encoding="utf-8")
            steps.append(run_step(name, [add_on_preview, ui_file, results / f"{name}.png", "520", "360"] + options,
                                  results, env, cwd=folder, timeout=SMOKE_TIMEOUT_SECONDS))
    finally:
        big.unlink(missing_ok=True)
        if home_file is not None:
            home_file.unlink(missing_ok=True)
    summary["steps"] += steps
    failed = [step["step"] for step in steps if step["status"] != 0]
    findings.append(f"Diff files: FAILED ({', '.join(failed)})" if failed
                    else "Diff files: passed: read by each path form; each unreadable file named by its full path")
    return not failed


CANARY_SHARE = "actionui-canary"


def powershell(script):
    """Runs a short PowerShell script; returns its exit status and its stripped output."""
    try:
        completed = subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", script],
                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=120)
    except (FileNotFoundError, subprocess.TimeoutExpired) as error:
        return None, f"<{error}>"
    return completed.returncode, completed.stdout.strip()


def canary_connections():
    """How many SMB connections this machine holds to the canary share, or None if it cannot be told."""
    status, output = powershell(f"@(Get-SmbConnection | Where-Object ShareName -eq '{CANARY_SHARE}').Count")
    if status != 0 or not output.isdigit():
        return None
    return int(output)


def free_drive_letters(count):
    """`count` drive letters nothing uses, from Z down (fewer when there are not that many)."""
    used = ctypes.windll.kernel32.GetLogicalDrives()
    free = [chr(ord("A") + index) for index in range(25, 3, -1) if not used & (1 << index)]
    return free[:count]


def check_drive_reads(preview, folder, share, bin_path, results, summary, env):
    """Whether less-trusted content judges the path Windows opens, not the text it was given: JSON served from a
    local server (less trusted) names, from a program whose current folder is on the share `share` (whose
    files are in `folder`), a relative path and the current drive's root (both on the share), a drive mapped to
    the share (net use), a drive subst points at the share, and, as the control, a drive subst points at a
    local folder. Each of the first is refused as a network path, before the trust policy is asked (which
    would reach the share); the control is asked and refused by the policy. Returns the steps run (none when
    no drive letters are free)."""
    findings = summary["findings"]
    letters = free_drive_letters(3)
    if len(letters) < 3:
        findings.append("drive check: not run: fewer than 3 drive letters are free")
        return []
    mapped, substituted, local = letters
    local_folder = results / "drive-local"
    local_folder.mkdir(parents=True, exist_ok=True)
    served = results / "drive-served"
    served.mkdir(parents=True, exist_ok=True)
    (served / "drives.json").write_text(json.dumps({"type": "VStack", "id": 950, "children": [
        {"type": "LoadableView", "id": 951, "properties": {"filePath": "view7.json"}},
        {"type": "LoadableView", "id": 952, "properties": {"filePath": "\\view7.json"}},
        {"type": "LoadableView", "id": 953, "properties": {"filePath": f"{mapped}:\\view7.json"}},
        {"type": "Image", "id": 954, "properties": {"filePath": "old.png"}},
        {"type": "Image", "id": 955, "properties": {"filePath": f"{mapped}:\\old.png"}},
        {"type": "Image", "id": 956, "properties": {"filePath": f"{substituted}:\\old.png"}},
        {"type": "Image", "id": 957, "properties": {"filePath": f"{local}:\\local.png"}},
    ]}), encoding="utf-8")
    outer = folder / "drives-outer.json"
    outer.write_text(json.dumps({"type": "LoadableView", "id": 2}), encoding="utf-8")
    handler = functools.partial(QuietFiles, directory=str(served))
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    mounts = []
    try:
        status, output = powershell(f"net use {mapped}: '{share}' 2>&1")
        if status == 0:
            mounts.append(f"net use {mapped}: /delete /y")
        else:
            findings.append(f"drive check: the mapped drive's checks not run: net use failed: {output.splitlines()[-1] if output else status}")
        for letter, target in [(substituted, share), (local, str(local_folder))]:
            status, output = powershell(f"subst {letter}: '{target}' 2>&1")
            if status != 0:
                note = f"subst {letter}: {target} failed: {output or status}"
                findings.append(f"drive check: FAILED: {note}")
                (results / "drive-reads.log").write_text(note + "\n", encoding="utf-8")
                return [{"step": "drive-reads", "status": 1, "seconds": 0, "note": note, "log": "drive-reads.log"}]
            mounts.append(f"subst {letter}: /D")
        not_network = "less-trusted content reads no network or device path"
        expected = [f"LoadableView: not loading {share}\\view7.json for element 951: {not_network}",
                    f"LoadableView: not loading {share}\\view7.json for element 952: {not_network}",
                    f"Not reading old.png (Windows opens {share}\\old.png) for element 954: {not_network}",
                    f"Not reading {substituted}:\\old.png for element 956: {not_network}",
                    f"Not reading {local}:\\local.png for element 957: the trust policy refuses it"]
        if mounts and mounts[0].startswith("net use"):
            expected += [f"LoadableView: not loading {mapped}:\\view7.json for element 953: {not_network}",
                         f"Not reading {mapped}:\\old.png for element 955: {not_network}"]
        url = f"http://127.0.0.1:{server.server_address[1]}/drives.json"
        step = run_step("drive-reads", [preview, f"{share}\\{outer.name}", results / "drive-reads.png", "420", "300",
                                        "--set-value", "2", url, "--delay", "4000"]
                        + [option for text in expected for option in ["--expect-log", text]],
                        results, env, cwd=bin_path, timeout=SMOKE_TIMEOUT_SECONDS)
        if step["status"] != 0:
            findings.append("drive check: FAILED: less-trusted content was not refused every path off a local disk "
                            "(drive-reads.log)")
        return [step]
    finally:
        for command in reversed(mounts):
            powershell(command)
        server.shutdown()
        server.server_close()


class QuietFiles(http.server.SimpleHTTPRequestHandler):
    """Serves a folder's files, logging nothing (check_viewer, check_drive_reads)."""

    def log_message(self, *args):
        pass


def check_web_images(add_on_preview, bin_path, results, summary, env):
    """Which images from the web the RichText and Chat elements fetch, by what a web server on this computer is asked for:
    without a host's configuration, with a host whose default is "automatic" and whose limit is "on-click", and with a host
    that allows none (also none of a server it names). Avatars follow a property of their own, "remoteAvatars", and the
    host's "never". The named server's images, which need https, are in RichTextImageOrigins and ChatImageOrigins. True when
    each run asked for exactly the images it may."""
    picture = (REPO_DIR / "ActionUIWinUI" / "Apps" / "Preview" / "TestFiles" / "Images" / "sample_image.png").read_bytes()
    asked = []

    class Pictures(http.server.BaseHTTPRequestHandler):
        """Answers every address with the picture (160 x 100), and keeps the last part of each."""

        def do_GET(self):
            asked.append(self.path.rsplit("/", 1)[-1])
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Content-Length", str(len(picture)))
            self.end_headers()
            self.wfile.write(picture)

        def log_message(self, *args):
            pass

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Pictures)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    # Addresses of this run only: an image of an earlier one is in the cache on the disk, and is not asked for again.
    address = f"http://127.0.0.1:{server.server_port}/{uuid.uuid4()}"

    def rich_text(identifier, name, url=None, **properties):
        return {"type": "RichText", "id": identifier,
                "properties": {"markdown": f"![A picture]({url or f'{address}/{name}'})", **properties}}

    def chat(identifier, name, **properties):
        """Ann's picture message and a text with a picture, with her avatar."""
        sent = {"role": "remote", "senderID": "ann", "timestamp": "2026-12-20T10:00:00Z"}
        return {"type": "Chat", "id": identifier, "properties": {
            "readOnly": True, "appearance": {"alignment": "dual", "showAvatars": True}, "frame": {"height": 320},
            "content": {"version": 2, "participants": [{"id": "ann", "name": "Ann Lee", "avatarURL": f"{address}/{name}-avatar"}],
                        "items": [{"type": "image", "id": "1", **sent,
                                   "image": {"url": f"{address}/{name}-message", "alt": "A picture"}},
                                  {"type": "message", "message": {"id": "2", **sent, "isStreaming": False,
                                                                  "text": f"![A picture]({address}/{name}-text)"}}]},
            **properties}}

    named = "https://raw.githubusercontent.com"
    # An element with an image is as tall as it (100), or as its placeholder (120).
    runs = [
        ("web-images-default", None,
         [rich_text(2, "default"), rich_text(3, "automatic", remoteImages="automatic"),
          rich_text(4, "changed", remoteImages="on-click"), rich_text(5, "never", remoteImages="never"),
          chat(6, "chat-default"), chat(7, "chat-automatic", remoteImages="automatic"),
          chat(8, "chat-never", remoteImages="never"), chat(9, "chat-no-avatars", remoteImages="automatic", remoteAvatars="never")],
         ["--delay", "3000", "--expect-height", "2", "120", "--expect-height", "3", "100", "--expect-height", "4", "120",
          "--expect-height", "5", "120", "--set-property", "4", "remoteImages", "automatic", "--delay", "3000",
          "--expect-height", "4", "100", "--set-property", "4", "remoteImages", "on-click", "--delay", "500",
          "--expect-height", "4", "100"],
         {"automatic", "changed", "chat-default-avatar", "chat-automatic-avatar", "chat-automatic-message", "chat-automatic-text",
          "chat-never-avatar", "chat-no-avatars-message", "chat-no-avatars-text"}),
        ("web-images-host-on-click", {"remoteImages": "automatic", "remoteImagesLimit": "on-click"},
         [rich_text(2, "limited"), rich_text(3, "limited-automatic", remoteImages="automatic"),
          chat(4, "chat-limited", remoteImages="automatic")],
         ["--delay", "3000", "--expect-height", "2", "120", "--expect-height", "3", "120"],
         {"chat-limited-avatar"}),
        ("web-images-host-never", {"remoteImagesLimit": "never", "remoteImageOrigins": [named]},
         [rich_text(2, "off", remoteImages="automatic"),
          rich_text(3, "", f"{named}/abra-code/ActionUI/main/ActionUIWinUI/Apps/Preview/TestFiles/Images/sample_image.png?off"),
          chat(4, "chat-off", remoteImages="automatic", remoteAvatars="automatic")],
         ["--delay", "3000", "--expect-height", "2", "120", "--expect-height", "3", "120"],
         set()),
    ]
    passed = True
    try:
        for name, trust, children, options, expected in runs:
            ui_file = results / f"{name}.json"
            ui_file.write_text(json.dumps({"type": "VStack", "id": 1, "properties": {"alignment": "leading", "spacing": 8, "padding": 12},
                                           "children": children}), encoding="utf-8")
            asked.clear()
            configuration = [] if trust is None else ["--configuration", json.dumps({"trust": trust})]
            png = results / f"{name}.png"
            # The window grows to the height its content needs.
            step = run_step(name, [add_on_preview, ui_file, png, "520", "600"]
                            + configuration + options
                            + ["--forbid-log", "creating the element", "--forbid-log", "RichText: ", "--forbid-log", "Chat: "],
                            results, env, cwd=bin_path, timeout=SMOKE_TIMEOUT_SECONDS)
            found = set(asked)
            if step["status"] == 0 and (found != expected or not png.is_file() or png.stat().st_size == 0):
                step["status"] = 1
            step["note"] = (step["note"] + ("" if found == expected else
                                            f" asked for {sorted(found - expected)} which it may not, not for {sorted(expected - found)}")).strip()
            summary["steps"].append(step)
            summary["findings"] += [line for line in (results / step["log"]).read_text(encoding="utf-8", errors="replace")
                                    .splitlines() if line.startswith("preview:")]
            summary["findings"].append(f"{name}: {'passed' if step['status'] == 0 else 'FAILED'}: asked for "
                                       f"{', '.join(sorted(found)) or 'nothing'}")
            passed = passed and step["status"] == 0
    finally:
        server.shutdown()
        server.server_close()
    return passed


def check_web_downloads(preview, bin_path, results, summary, env):
    """Where the files go that WebViews' pages offer, from a web server on this computer and from the page itself: with no
    download handler nowhere, whatever the trust; with one, to the path it gives, at once or later; nowhere when it cancels, or
    when the window closes first. A page does not find the browser's own way to save a file (showSaveFilePicker). The user's Downloads folder, the browser's own choice, is watched during each run: no file
    of a run's name may come there, not even for a moment, nor any other new file. True when every run passed."""
    word = uuid.uuid4().hex[:12]
    body = b"actionui " + word.encode("ascii")
    slow_bytes = 4_000_000

    class Files(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            name = self.path.rsplit("/", 1)[-1]
            if name == f"moved-{word}":
                self.send_response(302)
                self.send_header("Location", f"/served-{word}.bin")
                self.end_headers()
                return
            if name == "page.json":
                content, content_type, length = page_json, "application/json", None
            elif name == "picker.html":
                content, content_type, length = picker_page, "text/html", None
            else:
                content, content_type, length = body, "application/octet-stream", None
            if name.startswith("slow-"):
                length = slow_bytes
            elif name.startswith("short-"):
                length = 1000
            self.send_response(200)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(length or len(content)))
            self.end_headers()
            try:
                if name.startswith("slow-"):
                    # About 20 seconds, longer than the run.
                    for _ in range(200):
                        self.wfile.write(b"x" * (slow_bytes // 200))
                        time.sleep(0.1)
                else:
                    self.wfile.write(content)
            except OSError:
                pass  # the browser gave the download up

        def log_message(self, *args):
            pass

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Files)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    address = f"http://127.0.0.1:{server.server_port}"

    def page(identifier, script):
        return {"type": "WebView", "id": identifier, "properties": {
            "html": f"<title>Page</title><a id='a' download='linked-{word}.txt' href='data:text/plain,{body.decode('ascii')}'>save</a>"
                    f"<script>setTimeout(() => {{ {script} }}, 0)</script>", "frame": {"height": 100}}}

    linked = page(2, "document.getElementById('a').click()")

    def served(identifier, name):
        return page(identifier, f"location.href = '{address}/{name}'")

    page_json = json.dumps(linked).encode("utf-8")
    # The browser's own way for a page to save a file, only in a secure context, which this computer's own address is: the
    # page looks for it in its window and in a new frame's.
    picker_page = (b"<title>Page</title><body><script>const frame = document.body.appendChild(document.createElement('iframe'));"
                   b"document.title = `secure:${isSecureContext} picker:${typeof window.showSaveFilePicker} "
                   b"frame:${typeof frame.contentWindow.showSaveFilePicker}`</script>")
    downloads = Path.home() / "Downloads"

    def listing():
        return set(os.listdir(downloads)) if downloads.is_dir() else set()

    refused = "a WebView saves no files"
    asked_linked = f"preview: download asked by element 2, trusted: linked-{word}.txt from data:text/plain, type text/plain"
    complete = [f"preview: download ended: linked-{word}.txt, complete", f"preview: download ended: served-{word}.bin, complete"]
    # name, the elements, the options, the messages to wait for, more options, the files that must be there at the end.
    # "{folder}": the run's own folder.
    runs = [
        ("no-handler", [linked, served(3, f"served-{word}.bin")], [],
         [f"WebView 2 not downloading data:text/plain: {refused}",
          f"WebView 3 not downloading {address}/served-{word}.bin: {refused}"], ["--delay", "1000"], {}),
        ("no-handler-less-trusted", [{"type": "LoadableView", "id": 9, "properties": {"url": f"{address}/page.json"}}], [],
         [f"WebView 2 not downloading data:text/plain: {refused}"], ["--delay", "1000"], {}),
        ("no-file-picker", [{"type": "WebView", "id": 2, "properties": {"url": f"{address}/picker.html"}}], [], [],
         ["--wait-for-state", "2", "title", "secure:true picker:undefined frame:undefined", WEB_WAIT_MS], {}),
        ("saved", [linked, served(3, f"moved-{word}")], ["--save-downloads", "{folder}", "0"],
         [asked_linked, f"preview: download asked by element 3, trusted: served-{word}.bin from {address}/served-{word}.bin, "
                        f"type application/octet-stream, length {len(body)}"] + complete,
         [], {f"linked-{word}.txt": body, f"served-{word}.bin": body}),
        ("saved-later", [linked, served(3, f"served-{word}.bin")], ["--save-downloads", "{folder}", "2000"], complete, [],
         {f"linked-{word}.txt": body, f"served-{word}.bin": body}),
        ("canceled-less-trusted", [{"type": "LoadableView", "id": 9, "properties": {"url": f"{address}/page.json"}}],
         ["--cancel-downloads"],
         [f"preview: download asked by element 2, less trusted: linked-{word}.txt from data:text/plain"],
         ["--delay", "1000", "--forbid-log", "preview: download ended"], {}),
        ("server-stops", [served(3, f"short-{word}.bin")], ["--save-downloads", "{folder}", "0"],
         [f"preview: download ended: short-{word}.bin, failed: "], [], None),
        ("server-stops-while-waiting", [served(3, f"short-{word}.bin")], ["--save-downloads", "{folder}", "2000"],
         [f"preview: download ended: short-{word}.bin, failed: "], ["--delay", "1000"], None),
        ("closed-while-waiting", [linked, served(3, f"slow-{word}.bin")], ["--save-downloads", "{folder}", "closed"],
         [asked_linked, f"preview: download asked by element 3, trusted: slow-{word}.bin"],
         ["--after-closing", "3000", "--expect-log", f"preview: download answered: linked-{word}.txt",
          "--expect-log", f"preview: download ended: linked-{word}.txt, failed: ",
          "--expect-log", f"preview: download ended: slow-{word}.bin, failed: ", "--forbid-log", ", complete"], {}),
        ("closed-while-saving", [served(3, f"slow-{word}.bin")], ["--save-downloads", "{folder}", "0"],
         [f"preview: download answered: slow-{word}.bin"],
         ["--delay", "1000", "--after-closing", "3000", "--expect-log", f"preview: download ended: slow-{word}.bin, failed: "], None),
    ]
    passed = True
    try:
        for name, children, handler, messages, options, expected in runs:
            name = f"web-downloads-{name}"
            folder = results / name
            folder.mkdir(parents=True, exist_ok=True)
            ui_file = results / f"{name}.json"
            ui_file.write_text(json.dumps({"type": "VStack", "id": 1, "children": children}), encoding="utf-8")
            before = listing()
            appeared = set()
            ended = threading.Event()

            def watch():
                while not ended.wait(0.02):
                    appeared.update(listing() - before)

            watcher = threading.Thread(target=watch, daemon=True)
            watcher.start()
            waits = [option for message in messages for option in ["--wait-for-log", message, WEB_WAIT_MS]]
            step = run_step(name, [preview, ui_file, results / f"{name}.png", "420", "260"]
                            + [option.replace("{folder}", str(folder)) for option in handler] + waits + options,
                            results, env, cwd=bin_path, timeout=SMOKE_TIMEOUT_SECONDS)
            ended.set()
            watcher.join()
            appeared.update(listing() - before)
            found = {path.name: path.read_bytes() for path in folder.iterdir()}
            problems = []
            # The browser tries a download that its server broke off again, without the host being asked again.
            log = (results / step["log"]).read_text(encoding="utf-8", errors="replace")
            for event in ["asked by element 3", "ended"]:
                count = log.count(f"[info] preview: download {event}")
                if "server-stops" in name and count != 1:
                    problems.append(f"{count} times: {event}")
            if appeared:
                problems.append(f"new in Downloads: {sorted(appeared)}")
            if expected is not None and found != expected:
                problems.append(f"saved {({key: len(value) for key, value in found.items()})}, not {sorted(expected)}")
            if problems and step["status"] == 0:
                step["status"] = 1
            step["note"] = " ".join([step["note"]] + problems).strip()
            summary["steps"].append(step)
            summary["findings"] += [line for line in log.splitlines()
                                    if "] preview: download" in line or line.startswith("preview: gave up")]
            summary["findings"].append(f"{name}: {'passed' if step['status'] == 0 else 'FAILED'}: "
                                       f"{', '.join(f'{key} ({len(value)} bytes)' for key, value in sorted(found.items())) or 'no file'}"
                                       + (f"; {'; '.join(problems)}" if problems else ""))
            passed = passed and step["status"] == 0
    finally:
        server.shutdown()
        server.server_close()
    return passed


def check_share_reads(preview, add_on_preview, bin_path, results, summary, env):
    """Whether less-trusted content's LoadableView, or the Diff add-on's element, reaches a share before
    refusing it: a share on this machine (\\\\localhost\\actionui-canary) is named by JSON from a server
    (LessTrustedShares, and LessTrustedDiffShares with the add-on preview `add_on_preview` when ActionUI.dll's
    package was built), then by the app's own JSON (the control, which may load it). The first must open no
    SMB connection to it, the second one. Not run where the SMB server cannot share a folder; inconclusive
    when the control opens no connection either. Then, judged by their messages (a program whose current
    folder is on the share holds a connection to it): the Diff in JSON from a server refuses a relative path
    and the current drive's root with the current folder on the share, and the Diff in the app's own JSON
    reads a file on the share. Last, with the share still there, check_drive_reads: relative paths, a mapped drive
    and a subst drive on the share, refused to less-trusted content."""
    findings = summary["findings"]
    folder = results / "share-canary"
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "view7.json").write_text(json.dumps({"type": "Text", "id": 1, "properties": {"text": "From the share"}}),
                                       encoding="utf-8")
    (folder / "old.txt").write_text("From the share\n", encoding="utf-8")
    share = f"\\\\localhost\\{CANARY_SHARE}"
    diff_steps = []
    drive_steps = []
    status, output = powershell(f"New-SmbShare -Name '{CANARY_SHARE}' -Path '{folder}' -ReadAccess 'Everyone' "
                                "-ErrorAction Stop | Out-Null")
    if status != 0:
        findings.append(f"share check: not run: the folder could not be shared: {output.splitlines()[-1] if output else status}")
        return True
    try:
        before = canary_connections()
        ui_file = REPO_DIR / "ActionUIWinUI" / "Apps" / "Preview" / "TestFiles" / "LessTrustedShares.json"
        step = run_step("share-canary-less-trusted", [preview, ui_file, results / "share-canary-less-trusted.png"]
                        + PREVIEW_OPTIONS["LessTrustedShares"], results, env, cwd=bin_path, timeout=SMOKE_TIMEOUT_SECONDS)
        summary["steps"].append(step)
        diff_ui_file = REPO_DIR / "ActionUIWinUI" / "Apps" / "Preview" / "TestFiles" / "AddOns" / "LessTrustedDiffShares.json"
        if add_on_preview is not None:
            diff_steps.append(run_step("share-canary-less-trusted-diff",
                                       [add_on_preview, diff_ui_file, results / "share-canary-less-trusted-diff.png"]
                                       + ADD_ON_PREVIEW_OPTIONS["LessTrustedDiffShares"], results, env, cwd=bin_path,
                                       timeout=SMOKE_TIMEOUT_SECONDS))
        less_trusted = canary_connections()
        control = results / "share-canary-control.json"
        control.write_text(json.dumps({"type": "LoadableView", "id": 2, "properties": {
            "filePath": f"\\\\localhost\\{CANARY_SHARE}\\view7.json"}}), encoding="utf-8")
        control_step = run_step("share-canary-control", [preview, control, results / "share-canary-control.png", "300", "80",
                                                         "--delay", "3000"], results, env, cwd=bin_path,
                                timeout=SMOKE_TIMEOUT_SECONDS)
        summary["steps"].append(control_step)
        trusted = canary_connections()
        if add_on_preview is not None:
            # The same JSON from a server, the program's current folder on the share (the preview changes into the
            # folder of the UI description it is given, so that is read from the share): "old.txt" and "\old.txt"
            # are read from there, so the add-on must judge the full path Windows makes of each, a path on the share.
            shutil.copy2(diff_ui_file, folder / diff_ui_file.name)
            relative = [option for element in [904, 905]
                        for option in ["--expect-log", f"Not reading {share}\\old.txt for element {element}: "
                                                       "less-trusted content reads no network"]]
            diff_steps.append(run_step("share-canary-less-trusted-diff-current-folder",
                                       [add_on_preview, f"{share}\\{diff_ui_file.name}",
                                        results / "share-canary-less-trusted-diff-current-folder.png", "520", "360",
                                        "--delay", "4000"] + relative, results, env, cwd=bin_path,
                                       timeout=SMOKE_TIMEOUT_SECONDS))
            # The app's own JSON reads the same file on the share (the refusals above are not a path the add-on
            # cannot read at all): no failure line, and the Diff shows the file's line.
            trusted_diff = results / "share-canary-trusted-diff.json"
            trusted_diff.write_text(json.dumps({"type": "Diff", "id": 2, "properties": {
                "oldFile": f"{share}\\old.txt", "newText": "From the app\n"}}), encoding="utf-8")
            diff_steps.append(run_step("share-canary-trusted-diff",
                                       [add_on_preview, trusted_diff, results / "share-canary-trusted-diff.png", "400",
                                        "100", "--forbid-log", "Diff old:", "--forbid-log", "Diff new:",
                                        "--forbid-log", "Not reading", "--forbid-log",
                                        "Diff is not available on Windows yet", "--forbid-log",
                                        "creating the element Diff"], results, env, cwd=bin_path,
                                       timeout=SMOKE_TIMEOUT_SECONDS))
        # After the connection counts: a mapped drive holds a connection of its own.
        drive_steps = check_drive_reads(preview, folder, share, bin_path, results, summary, env)
    finally:
        powershell(f"Remove-SmbShare -Name '{CANARY_SHARE}' -Force")
    summary["steps"] += diff_steps + drive_steps
    # check_drive_reads names its own failure in the findings.
    diff_passed = all(diff_step["status"] == 0 for diff_step in diff_steps + drive_steps)
    if add_on_preview is None:
        findings.append("share check: the Diff's checks not run: ActionUI.dll's package was not built")
    elif not diff_passed:
        failed = ", ".join(diff_step["step"] for diff_step in diff_steps if diff_step["status"] != 0)
        if failed:
            findings.append(f"share check: FAILED: the Diff's checks ({failed})")
    counts = f"connections before {before}, after JSON from a server {less_trusted}, after the app's own JSON {trusted}"
    if before is None or less_trusted is None or trusted is None:
        findings.append(f"share check: inconclusive: SMB connections could not be listed ({counts})")
        return step["status"] == 0 and diff_passed
    if less_trusted > before:
        findings.append(f"share check: FAILED: JSON from a server reached the share ({counts})")
        return False
    if trusted <= less_trusted:
        findings.append(f"share check: inconclusive: the app's own JSON opened no connection either ({counts})")
        return step["status"] == 0 and diff_passed
    findings.append(f"share check: passed: only the app's own JSON reached the share ({counts})")
    return step["status"] == 0 and control_step["status"] == 0 and diff_passed


# The less-trusted LoadableViews' downloads, each of which must come from the private fetch and carry no sign-in or
# cookie (the time and size limits are checked on the private fetch, not only on the error text).
PRIVATE_FETCH_PATHS = ["/auth/loadable.json", "/cookie/loadable.json", "/slow.json", "/endless.json",
                       "/auth/image.png", "/cookie/image.png", "/big.png", "/endless.png", "/cookie/drawing.svg",
                       "/stalled-private.json", "/stalled.png"]


def check_ambient_identity(preview, bin_path, results, summary, env):
    """Records what the app's network stacks send to a server that less-trusted content names: a local server (Scripts/ci-http-responder.py, on "localhost", which Windows may count as
    the intranet, where it signs in on its own) sets a cookie through the app's own LoadableView, then
    serves JSON (less trusted) whose LoadableView, AsyncImage, VideoPlayer and WebView each name a page
    that asks for Windows sign-in (/auth/) and one that does not (/cookie/). Each request's sign-in scheme
    and cookie names go into the findings, with the preview's warnings about those elements (a load refused
    sends no request).
    Fails when the less-trusted LoadableViews' and AsyncImages' downloads (the private fetch, user agent
    "ActionUI") carried a sign-in or a cookie or did not arrive, or when their limits did not hold
    (/slow.json given up after 10 seconds, the configuration's maximumDownloadTime, /endless.json refused
    past 100000 bytes, /endless.png past 32 MB, /big.png refused for its 9000 x 9000 pixels, an SVG image
    refused), or when a good image did not load; or when, with no time limit (maximumDownloadTime null), a
    download whose server stops answering is not given up after 30 seconds (the shim's limit on one step:
    the app's own LoadableViews before and after the headers, Windows' HTTP client; less-trusted content's
    LoadableView and AsyncImage, the private fetch); or when the less-trusted WebView sent the cookie the app's own WebView got (it keeps a private
    store), or the app's own WebView did not keep that cookie first. The video player, and the WebView's
    answers to sign-in requests, are recorded only."""
    findings = summary["findings"]
    folder = results / "ambient-identity"
    folder.mkdir(parents=True, exist_ok=True)
    port_file, record, stop_file = folder / "port", folder / "requests.jsonl", folder / "stop"
    for path in (port_file, record, stop_file):
        path.unlink(missing_ok=True)
    video = REPO_DIR / "ActionUIWinUI" / "Apps" / "Preview" / "TestFiles" / "Media" / "one-second.mp4"
    log = open(folder / "responder.log", "w", encoding="utf-8")
    try:
        responder = subprocess.Popen([sys.executable, "-I", str(REPO_DIR / "Scripts" / "ci-http-responder.py"),
                                      "--port-file", str(port_file), "--record", str(record),
                                      "--stop-file", str(stop_file), "--video", str(video),
                                      "--big", str(video.parent.parent / "Images" / "declares-81-megapixels.png")],
                                     stdout=log, stderr=subprocess.STDOUT)
    except OSError as error:
        log.close()
        findings.append(f"ambient identity: FAILED: the responder could not start: {error}")
        return False
    try:
        started = time.monotonic()
        while not port_file.is_file() and responder.poll() is None and time.monotonic() - started < 20:
            time.sleep(0.2)
        port = port_file.read_text(encoding="utf-8").strip() if port_file.is_file() else ""
        if not port.isdigit():
            findings.append("ambient identity: FAILED: the responder did not start (see ambient-identity/responder.log)")
            return False
        ui_file = REPO_DIR / "ActionUIWinUI" / "Apps" / "Preview" / "TestFiles" / "Probes" / "AmbientIdentity.json"
        # 10 seconds: a download's time starts before its request is sent, and with 3 a slow runner's downloads
        # ended before they reached the server.
        step = run_step("ambient-identity", [preview, ui_file, results / "ambient-identity.png", "420", "400",
                                             "--configuration", '{"limits": {"maximumDownloadTime": 10}}',
                                             "--fetch-limit", "100000",
                                             "--expect-log", "/slow.json: loading it took longer than 10 seconds",
                                             "--expect-log", "/endless.json: the response is larger than 100000 bytes",
                                             "--expect-log", "AsyncImage 202 not shown:",
                                             "--expect-log", "AsyncImage 206 loaded",
                                             "--expect-log", "/big.png is 9000 x 9000 pixels",
                                             "--expect-log", "/endless.png: the response is larger than 32 MB",
                                             "--expect-log", "an SVG image from less-trusted content is not shown",
                                             "--set-value", "5", f"http://localhost:{port}/set-web-cookie.html",
                                             "--delay", "5000",
                                             "--set-value", "2", f"http://localhost:{port}/set-cookie.json",
                                             "--delay", "3000",
                                             "--set-value", "3", f"http://localhost:{port}/outer.json",
                                             "--delay", "15000",
                                             "--wait-for-log", "/slow.json: loading it took longer", "15000"],
                        results, env, cwd=bin_path, timeout=SMOKE_TIMEOUT_SECONDS)
        summary["steps"].append(step)
        findings += [f"ambient identity: preview {line.strip()}" for line in
                     (results / step["log"]).read_text(encoding="utf-8", errors="replace").splitlines()
                     if ("[warning]" in line or "[error]" in line) and re.search(r"\b(20[1-9]|21[0-3])\b", line)]
        # No time limit: every stalled download still ends, after the 30 seconds one step may wait.
        stalled = "the server sent nothing for 30 seconds"
        stall_step = run_step("stalled-downloads",
                              [preview, ui_file.parent / "StalledDownloads.json", results / "stalled-downloads.png",
                               "420", "200", "--configuration", '{"limits": {"maximumDownloadTime": null}}',
                               "--expect-log", f"/silent.json: {stalled}",
                               "--expect-log", f"/stalled.json: {stalled}",
                               "--expect-log", f"/stalled-private.json: {stalled}",
                               "--expect-log", f"/stalled.png: {stalled}",
                               "--set-value", "2", f"http://localhost:{port}/silent.json",
                               "--set-value", "3", f"http://localhost:{port}/stalled.json",
                               "--set-value", "5", f"http://localhost:{port}/stalled-outer.json",
                               "--delay", "40000"],
                              results, env, cwd=bin_path, timeout=SMOKE_TIMEOUT_SECONDS)
        summary["steps"].append(stall_step)
        findings += [f"ambient identity: stalled {line.strip()}" for line in
                     (results / stall_step["log"]).read_text(encoding="utf-8", errors="replace").splitlines()
                     if stalled in line]
    finally:
        try:
            stop_file.write_text("stop", encoding="utf-8")
            responder.wait(timeout=10)
        except (OSError, subprocess.TimeoutExpired):
            responder.kill()
            responder.wait()
        log.close()
    lines = record.read_text(encoding="utf-8").splitlines() if record.is_file() else []
    entries = []
    for line in lines:
        try:
            entries.append(json.loads(line))
        except ValueError:
            continue
    for entry in entries:
        cookie = ",".join(entry.get("cookie") or []) or "none"
        findings.append(f"ambient identity: at {entry.get('seconds')} s {entry.get('method')} {entry.get('path')} over {entry.get('over')}: "
                        f"sign-in {entry.get('authorization') or 'none'}, cookies {cookie}, agent {entry.get('agent') or 'none'}")
    passed = step["status"] == 0 and stall_step["status"] == 0
    for path in PRIVATE_FETCH_PATHS:
        requests = [entry for entry in entries if entry.get("path") == path]
        carried = [entry for entry in requests if entry.get("authorization") or entry.get("cookie")]
        other = [entry for entry in requests if entry.get("agent") != "ActionUI"]
        if not requests or carried or other:
            why = ("no request arrived" if not requests else "a sign-in or a cookie was sent" if carried
                   else "a request came from another client than the private fetch")
            findings.append(f"ambient identity: FAILED: {path}: {why}")
            passed = False
    # Whether the private stores' profiles leave folders in the preview's WebView2 data folder (recorded).
    profiles = Path(os.environ.get("LOCALAPPDATA", "")) / "ActionUIWinUIPreview" / "WebView2" / "EBWebView"
    private = sorted(child.name for child in profiles.glob("ActionUIPrivate*")) if profiles.is_dir() else []
    findings.append(f"ambient identity: private profile folders in {profiles}: {len(private)}"
                    + (f" ({', '.join(private[:5])}{', ...' if len(private) > 5 else ''})" if private else ""))
    # A less-trusted WebView keeps a private store: the cookie the app's own WebView got is not sent. The app's
    # own page loads an image that carries the cookie once it is kept (else the check below proves nothing),
    # and that comes before the less-trusted WebView's request.
    kept = [index for index, entry in enumerate(entries) if entry.get("path") == "/cookie/web-check.png"
            and "actionui_web_probe" in (entry.get("cookie") or [])]
    page_requests = [index for index, entry in enumerate(entries) if entry.get("path") == "/cookie/page.html"]
    shared = [index for index in page_requests if "actionui_web_probe" in (entries[index].get("cookie") or [])]
    if not kept or not page_requests or shared or kept[0] > page_requests[0]:
        why = ("the app's own WebView did not keep its cookie (no /cookie/web-check.png carrying it)" if not kept
               else "the less-trusted WebView made no request" if not page_requests
               else "the less-trusted WebView sent the cookie the app's own WebView got" if shared
               else "the less-trusted WebView's request came before the app's own WebView kept its cookie")
        findings.append(f"ambient identity: FAILED: /cookie/page.html: {why}")
        passed = False
    if passed:
        findings.append("ambient identity: passed: the less-trusted LoadableViews' and AsyncImages' downloads "
                        "carried no sign-in and no cookie, and stopped at their limits; the less-trusted WebView "
                        "did not get the app's own WebView's cookie; with no time limit, downloads whose server "
                        "stopped answering ended after 30 seconds")
    return passed


def main():
    parser = argparse.ArgumentParser(description="ActionUI Windows build and test driver")
    parser.add_argument("command", choices=["core", "shim", "winui"])
    parser.add_argument("--results", default=str(REPO_DIR / ".build" / "ci-windows-results"))
    parser.add_argument("--install-runtime", action="store_true",
                        help="shim, winui: install the Windows App SDK runtime for the current user first")
    parser.add_argument("--quick", action="store_true",
                        help="winui: build everything and run the smoke tests and the MCP server's tests only, "
                             "without the previews and the language and app checks (for trying a change; not a "
                             "full check)")
    parser.add_argument("--part", choices=["all", "previews", "apps", "hosts"], default="all",
                        help="winui: run only one part of the checks after the shared builds: previews (the test "
                             "files and what less-trusted content reaches), apps (the viewer, the demo, the MCP server) "
                             "or hosts (ActionUI.dll and what loads it); all (the default) runs the three")
    parser.add_argument("--mcp-package", action="store_true",
                        help="winui: also build the MCP server for release and make its package (a folder and a "
                             "zip in .build/ci-windows-package) once its tests passed")
    parser.add_argument("--actionui-package", action="store_true",
                        help="winui: also build the demo, the viewer and the verifier for release and make the "
                             "ActionUI package (a folder and a zip in .build/ci-windows-package)")
    arguments = parser.parse_args()
    # What a part would silently leave out: the quick run has no parts, and the packages are made by the apps part.
    if arguments.part != "all" and arguments.quick:
        parser.error("--part goes with the full run, not with --quick")
    if arguments.part not in ("all", "apps") and (arguments.mcp_package or arguments.actionui_package):
        parser.error("--mcp-package and --actionui-package are made by --part apps (or all)")
    # Piped stdout on Windows uses the ANSI code page; a log line it cannot encode (a test
    # fixture's text in an assertion message) must not end the run with a traceback.
    sys.stdout.reconfigure(errors="backslashreplace")
    results = Path(arguments.results).resolve()
    results.mkdir(parents=True, exist_ok=True)
    if arguments.command == "core":
        if shutil.which("swift") is None:
            print("ci-windows: swift is not on PATH; install the Swift toolchain for Windows",
                  file=sys.stderr)
            return 1
        return check_core(results)
    if arguments.command == "shim":
        return check_shim(results, arguments.install_runtime)
    if arguments.command == "winui":
        if shutil.which("swift") is None:
            print("ci-windows: swift is not on PATH; install the Swift toolchain for Windows",
                  file=sys.stderr)
            return 1
        return check_shim(results, arguments.install_runtime, swift=True, quick=arguments.quick,
                          mcp_package=arguments.mcp_package, actionui_package=arguments.actionui_package,
                          part=arguments.part)
    return 2


if __name__ == "__main__":
    sys.exit(main())
