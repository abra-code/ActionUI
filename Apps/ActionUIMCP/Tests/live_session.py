#!/usr/bin/env python3
"""Live test for actionui-mcp: opens real windows over a stdio session and checks the answers.

Needs a graphical login session (a locked screen is fine) and a DEBUG build, whose
ACTIONUI_MCP_TEST_PRESS hook presses a dialog button without anyone at the screen.
Run with the sandbox off:

    /usr/bin/python3 Tests/live_session.py "$(swift build --show-bin-path)/actionui-mcp"

On Linux it needs a desktop session, and what the server has no way to do there is reported as skip.
On Windows it runs in the user's desktop session (not over SSH), with python.exe; what the server has
no way to do there is reported as skip.
"""
import json
import os
import queue
import subprocess
import sys
import threading
import time

LINUX = sys.platform.startswith("linux")
WINDOWS = sys.platform == "win32"
MACOS = not LINUX and not WINDOWS
# The suffix that is active here: an inactive one rightly does nothing, so it would test nothing.
SUFFIX = ":linux" if LINUX else ":windows" if WINDOWS else ":macos"
# An absolute path where one is only checked, never read.
ROOT = "C:\\tmp\\" if WINDOWS else "/tmp/"
# Checks skipped on Linux: those whose labels start with one of these (none). A kept window's frame
# is its content's size there, as Wayland does not tell where a window is.
NOT_ON_LINUX = ()
# Checks skipped on Windows (none).
NOT_ON_WINDOWS = ()


class Session:
    def __init__(self, binary, press=None, action=None, modern=False, extra_env=None):
        env = dict(os.environ, **(extra_env or {}))
        if press:
            env["ACTIONUI_MCP_TEST_PRESS"] = press
        if action:
            env["ACTIONUI_MCP_TEST_ACTION"] = action
        # Bytes, encoded here: a text pipe on Windows would send each newline as CRLF, which no MCP
        # client sends.
        self.proc = subprocess.Popen([binary], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=sys.stderr, env=env)
        self.inbox = queue.Queue()
        self.seen = []
        threading.Thread(target=self._read, daemon=True).start()
        # A modern (2026-07-28) session has no handshake: every request carries its _meta.
        self.meta = {"io.modelcontextprotocol/protocolVersion": "2026-07-28",
                     "io.modelcontextprotocol/clientInfo": {"name": "live-test-modern", "version": "1"},
                     "io.modelcontextprotocol/clientCapabilities": {}} if modern else None
        if not modern:
            self.send({"jsonrpc": "2.0", "id": 0, "method": "initialize",
                       "params": {"protocolVersion": "2025-11-25", "clientInfo": {"name": "live-test"}, "capabilities": {}}})
            self.response(0)

    def _read(self):
        for line in self.proc.stdout:
            self.inbox.put(json.loads(line.decode("utf-8")))

    def send(self, message):
        self.proc.stdin.write((json.dumps(message) + "\n").encode("utf-8"))
        self.proc.stdin.flush()

    def call(self, request_id, name, arguments, meta=None):
        params = {"name": name, "arguments": arguments}
        if meta or self.meta:
            params["_meta"] = dict(self.meta or {}, **(meta or {}))
        self.send({"jsonrpc": "2.0", "id": request_id, "method": "tools/call", "params": params})

    def response(self, request_id, timeout=15):
        end = time.time() + timeout
        while time.time() < end:
            for message in self.seen:
                if message.get("id") == request_id and "method" not in message:
                    return message
            try:
                self.seen.append(self.inbox.get(timeout=0.1))
            except queue.Empty:
                pass
        return None

    def close(self):
        start = time.time()
        self.proc.stdin.close()
        self.proc.wait(timeout=10)
        return time.time() - start


failures = []


def check(label, condition, detail=""):
    if (LINUX and label.startswith(NOT_ON_LINUX)) or (WINDOWS and label.startswith(NOT_ON_WINDOWS)):
        print("skip " + label)
        return
    print(("ok   " if condition else "FAIL ") + label + ("" if condition else "  " + str(detail)))
    if not condition:
        failures.append(label)


def structured(message):
    return (message or {}).get("result", {}).get("structuredContent")


def is_error(message):
    return (message or {}).get("result", {}).get("isError") is True


binary = sys.argv[1]
FIELDS = [
    {"key": "name", "default": "2.3.1"},
    {"key": "target", "kind": "choice", "options": ["staging", "production"], "default": "production"},
    {"key": "count", "kind": "integer", "default": 3},
    # A Linux session in the C locale has no thousands separator.
    {"key": "ratio", "kind": "number", "default": "1234.5" if LINUX else "1,234.5"},
    {"key": "notify", "kind": "toggle", "default": True},
    {"key": "share", "kind": "slider", "min": 0, "max": 100, "default": 25},
    {"key": "when", "kind": "date", "default": "2026-09-30"},
    {"key": "notes", "kind": "multiline"},
]

# Accept returns every field, typed.
s = Session(binary, press="Deploy")
s.call(1, "ask_user", {"title": "T", "fields": FIELDS, "buttons": ["Cancel", "Deploy"]})
result = structured(s.response(1))
check("accept", result == {"action": "accept", "button": "Deploy", "values": {
    "name": "2.3.1", "target": "production", "count": 3, "ratio": 1234.5, "notify": True,
    "share": 25, "when": "2026-09-30", "notes": ""}}, result)
s.close()

# Cancel button.
s = Session(binary, press="Cancel")
s.call(1, "ask_user", {"title": "T", "fields": FIELDS})
result = structured(s.response(1))
check("cancel button", result == {"action": "cancel", "button": "Cancel"}, result)
s.close()

# A missing required field or a bad number keeps the dialog open: only the timeout ends it.
s = Session(binary, press="OK")
s.call(1, "ask_user", {"title": "T", "fields": [{"key": "n", "required": True}], "timeout_s": 4})
s.call(2, "ask_user", {"title": "T", "fields": [{"key": "n", "kind": "integer", "default": "abc"}], "timeout_s": 4})
for request_id, label in [(1, "required field blocks accept"), (2, "bad number blocks accept")]:
    result = structured(s.response(request_id))
    check(label, result == {"action": "timeout", "button": None}, result)
s.close()

# Viewer: returns at once, close_window closes it, a second close reports false.
s = Session(binary)
s.call(1, "show", {"title": "Report", "kind": "markdown", "text": "# Hello\n\n**bold**", "width": 500, "height": 300})
result = structured(s.response(1, timeout=5))
check("show returns a window id", bool(result and result.get("window")), result)
window = (result or {}).get("window", "")
s.call(2, "close_window", {"window": window})
check("close_window", structured(s.response(2)) == {"closed": True})
s.call(3, "close_window", {"window": window})
check("close_window again", structured(s.response(3)) == {"closed": False})

# Diff and table viewers open; bad arguments come back as tool errors.
s.call(10, "show", {"title": "Diff", "kind": "diff", "old_text": "a\nb\n", "new_text": "a\nc\n"})
check("show diff (texts)", bool(structured(s.response(10, timeout=5))))
s.call(11, "show", {"title": "Diff", "kind": "diff", "old_path": os.path.abspath(__file__), "new_text": "x"})
check("show diff (file and text)", bool(structured(s.response(11, timeout=5))))
s.call(12, "show", {"title": "Table", "kind": "table", "columns": ["Name", "Size"],
                    "rows": [["a", 1], ["b"], ["c", 2.5]]})
check("show table", bool(structured(s.response(12, timeout=5))))
for request_id, arguments in [(13, {"title": "T", "kind": "table", "columns": ["A"], "rows": [["1", "2"]]}),
                              (14, {"title": "T", "kind": "diff", "old_text": "a"}),
                              (15, {"title": "T", "kind": "diff", "old_path": "relative", "new_text": "b"}),
                              (18, {"title": "T", "kind": "table", "columns": ["A", 1]}),
                              (19, {"title": "T", "kind": "table", "columns": ["A"], "rows": "x"})]:
    s.call(request_id, "show", arguments)
    message = s.response(request_id)
    check("show rejects %s" % json.dumps(arguments)[:60], (message or {}).get("result", {}).get("isError") is True, message)

# Field limit, and a long dialog (its fields scroll) still opens and answers.
s.call(16, "ask_user", {"title": "T", "fields": [{"key": "f%d" % i} for i in range(31)]})
check("more than 30 fields rejected", (s.response(16) or {}).get("result", {}).get("isError") is True)
for request_id, field in [(20, {"key": "s", "kind": "slider", "step": 0.5}),
                          (21, {"key": "s", "kind": "slider", "default": 5})]:
    s.call(request_id, "ask_user", {"title": "T", "fields": [field]})
    check("slider rejects %s" % json.dumps(field), (s.response(request_id) or {}).get("result", {}).get("isError") is True)
s.call(17, "ask_user", {"title": "Long", "timeout_s": 3,
                        "fields": [{"key": "m%d" % i, "kind": "multiline"} for i in range(8)]
                        + [{"key": "s", "kind": "slider", "min": 0, "max": 1, "step": 0.25, "default": 0.5}]})
check("long dialog opens and times out", structured(s.response(17)) == {"action": "timeout", "button": None})

# validate_ui: structure, safety rules, and ActionUI's own load errors.
FORM = {"type": "VStack", "properties": {"padding": 16, "spacing": 8}, "children": [
    {"type": "Text", "id": 1, "properties": {"text": "Status: idle"}},
    {"type": "TextField", "id": 2, "properties": {"title": "Name", "text": "Ada"}},
    {"type": "Toggle", "id": 3, "properties": {"title": "Loud", "isOn": True}},
    {"type": "Button", "id": 4, "properties": {"title": "Go", "actionID": "go"}},
    {"type": "Table", "id": 5, "properties": {"columns": ["A", "B"], "frame": {"height": 80}}}]}
s.call(30, "validate_ui", {"ui": FORM})
result = structured(s.response(30))
check("validate good ActionUI JSON", (result or {}).get("ok") is True and result.get("errors") == [], result)
bad = {"type": "VStack", "properties": {"children": []}, "children": [
    {"type": "Text", "id": 1}, {"type": "Text", "id": 1}, {"type": "SecureField", "id": -2}, {"properties": {}}]}
s.call(31, "validate_ui", {"ui": bad})
result = structured(s.response(31)) or {}
check("validate finds structural errors (%d)" % len(result.get("errors", [])),
      result.get("ok") is False and len(result.get("errors", [])) == 5, result)
s.call(32, "validate_ui", {"ui": {"type": "NoSuchElement"}})
result = structured(s.response(32)) or {}
check("validate reports ActionUI load errors", result.get("ok") is False and result.get("errors"), result)
s.call(33, "validate_ui", {"ui": json.dumps(FORM)})
result = structured(s.response(33)) or {}
check("validate rejects ActionUI JSON passed as a string", result.get("ok") is False, result)
s.call(51, "validate_ui", {"ui": {"type": "Text", "properties": {"txt": "hi"}}})
result = structured(s.response(51)) or {}
check("validate warns about a property typo", result.get("ok") is True
      and any("possible typo" in w for w in result.get("warnings", [])), result)
s.call(52, "show_ui", {"title": "T", "ui": {"type": "VStack", "properties": {"spacing": "16"}}})
message = s.response(52)
check("show_ui refuses a wrong value type", is_error(message)
      and "expected number, got string" in message["result"]["content"][0]["text"], message)
s.call(53, "validate_ui", {"ui": {"type": "QuickLook", "properties": {"filePath": ROOT + "x.pdf"}}})
result = structured(s.response(53)) or {}
check("validate knows add-on elements", result.get("ok") is True and result.get("warnings") == [], result)
# Files are named by absolute path: the server loads its own copy of the JSON, so a relative path
# would resolve against its working directory, not the JSON file's folder. Diff expands "~" itself.
s.call(170, "validate_ui", {"ui": {"type": "Image", "properties": {"filePath": "sunset.png"}}})
result = structured(s.response(170)) or {}
check("validate refuses a relative Image filePath", result.get("ok") is False
      and any("relative path" in e for e in result.get("errors", [])), result)
s.call(171, "validate_ui", {"ui": {"type": "Image", "properties": {"filePath": ROOT + "sunset.png"}}})
result = structured(s.response(171)) or {}
check("validate takes an absolute Image filePath", result.get("ok") is True, result)
s.call(172, "validate_ui", {"ui": {"type": "Diff", "properties": {"oldFile": "~/a.txt", "newFile": "b.txt"}}})
result = structured(s.response(172)) or {}
check("validate takes ~ in a Diff file and refuses a relative one", result.get("ok") is False
      and len(result.get("errors", [])) == 1 and "newFile" in result["errors"][0], result)
s.call(173, "validate_ui", {"ui": {"type": "Canvas", "properties": {"operations": [
    {"type": "image", "frame": [0, 0, 1, 1], "filePath": "images/logo.png"}]}}})
result = structured(s.response(173)) or {}
check("validate refuses a relative Canvas image filePath", result.get("ok") is False
      and any("operations[0].filePath" in e for e in result.get("errors", [])), result)
s.call(178, "validate_ui", {"ui": {"type": "Canvas", "properties": {"operations": [
    {"type": "layer", "frame": [0, 0, 1, 1], "operations": [
        {"type": "image", "frame": [0, 0, 1, 1], "filePath" + SUFFIX: "images/logo.png"}]}]}}})
result = structured(s.response(178)) or {}
check("validate refuses a relative filePath in a Canvas layer, suffixed", result.get("ok") is False
      and any("operations[0].operations[0].filePath" in e for e in result.get("errors", [])), result)
s.call(174, "show_ui", {"title": "Paths", "ui": {"type": "VStack", "children": [
    {"type": "Image", "id": 1, "properties": {"filePath": ROOT + "x.png"}},
    {"type": "QuickLook", "id": 2, "properties": {"filePath": ROOT + "x.pdf"}},
    {"type": "Image", "id": 3, "properties": {"systemName": "star"}}]}})
paths_window = (structured(s.response(174)) or {}).get("window")
s.call(175, "update_window", {"window": paths_window, "properties": {"1": {"filePath": "rel.png"}},
                              "values": {"2": "rel.pdf", "3": "images/rel.png"}})
result = structured(s.response(175)) or {}
problems = result.get("problems", [])
check("update_window refuses relative file paths in properties and QuickLook and Image values", bool(paths_window)
      and result.get("updated") == 0 and len(problems) == 3 and all("relative path" in p for p in problems), result)
s.call(179, "update_window", {"window": paths_window, "values": {"3": "star.fill"}})
result = structured(s.response(179)) or {}
check("update_window takes an Image symbol name value", result.get("updated") == 1 and not result.get("problems"), result)
s.call(176, "close_window", {"window": paths_window})
s.response(176)
# Take its window.closed event, so the later waits see only their own windows' events.
s.call(177, "wait", {"window": paths_window, "timeout_s": 2})
s.response(177)
import tempfile
# show kind file: a file is shown with ActionUI's own view for its type, Quick Look only for the rest
# (Linux and Windows have none, and show what is known about such a file).
file_dir = tempfile.mkdtemp(prefix="actionui-mcp-files-")
def file_in(name, content):
    full = os.path.join(file_dir, name)
    with open(full, "wb") as handle:
        handle.write(content if isinstance(content, bytes) else content.encode())
    return full
cases = [("notes.md", "# Title\n\nSome **bold** text.\n", "markdown"),
         ("people.csv", "name,age\nAda,36\n", "table"),
         ("main.swift", "let x = 1\n", "text"),
         ("page.html", "<p>A <b>page</b></p>\n", "web"),
         ("empty.pdf", b"%PDF-1.4\n", "quicklook"),
         ("note.rtf", "{\\rtf1 text}", "quicklook" if MACOS else "information"),
         ("data.bin", b"\x00\x01\xff", "quicklook" if MACOS else "information")]
for number, (name, content, expected) in enumerate(cases, start=190):
    s.call(number, "show", {"title": name, "kind": "file", "path": file_in(name, content)})
    message = s.response(number)
    result = structured(message) or {}
    check("show kind file shows " + name + " as " + expected, result.get("shown_as") == expected and bool(result.get("window")), result)
    s.call(number + 10, "close_window", {"window": result.get("window", "")})
    s.response(number + 10)
s.call(208, "show", {"title": "PDF", "kind": "pdf", "path": os.path.join(file_dir, "empty.pdf")})
result = structured(s.response(208)) or {}
check("show kind pdf shows a PDF", bool(result.get("window")), result)
s.call(209, "close_window", {"window": result.get("window", "")})
s.response(209)
import shutil
shutil.rmtree(file_dir, ignore_errors=True)
# ActionUI resolves "<key>:<platform>" overrides at load, so the safety rules see resolved keys.
s.call(142, "validate_ui", {"ui": {"type": "Text", "type" + SUFFIX: "SecureField", "id": 1}})
result = structured(s.response(142)) or {}
check("validate refuses a SecureField behind a platform suffix", result.get("ok") is False
      and any("SecureField is not allowed" in e for e in result.get("errors", [])), result)
s.call(143, "validate_ui", {"ui": {"type": "VStack", "children" + SUFFIX: [{"type": "SecureField", "id": 1}]}})
result = structured(s.response(143)) or {}
check("validate refuses a SecureField in suffixed children", result.get("ok") is False, result)
s.call(144, "validate_ui", {"ui": {"type": "WebView", "properties": {
    "html": "<p>x</p>", "userScripts" + SUFFIX: [{"source": "1"}]}}})
result = structured(s.response(144)) or {}
check("validate removes suffixed userScripts", result.get("ok") is True
      and any("userScripts removed" in w for w in result.get("warnings", [])), result)
s.call(34, "show_ui", {"title": "T", "ui": {"type": "NoSuchElement"}})
check("show_ui refuses ActionUI JSON that ActionUI cannot load", is_error(s.response(34)))

# A live window: values in, values out, rows, wait with a timeout, close event.
s.call(35, "show_ui", {"title": "Live", "ui": FORM})
result = structured(s.response(35)) or {}
live = result.get("window", "")
check("show_ui window mode", bool(live), result)
s.call(36, "update_window", {"window": live, "values": {"1": "Status: busy", "2": "Grace", "3": False, "99": "x"},
                             "rows": {"5": [["a", 1], ["b", 2]]}, "append_rows": {"5": [["c", 3]]}})
result = structured(s.response(36)) or {}
check("update_window", result.get("updated") == 5 and result.get("problems") == ["no element with id 99"], result)
# An element with no id in the ActionUI JSON has an automatic negative id and no known type, so its value
# is refused: show kind web refuses a file: address, and its web view has no id. Automatic ids count
# down from -2 per process, so a fresh session puts the web view's among the first few.
w = Session(binary)
w.call(1, "show", {"title": "Web", "kind": "web", "text": "<p>Page</p>", "width": 300, "height": 200})
web_window = (structured(w.response(1)) or {}).get("window", "")
w.call(2, "update_window", {"window": web_window, "values": {str(-n): "file:///etc/hosts" for n in range(2, 30)}})
result = structured(w.response(2)) or {}
problems = result.get("problems", [])
check("update_window refuses values for elements with no id in the ActionUI JSON", bool(web_window)
      and result.get("updated") == 0 and any("type is unknown" in p for p in problems)
      and all("type is unknown" in p or p.startswith("no element") for p in problems), result)
# The session folder, screenshots included, goes when the session ends.
w.call(3, "screenshot", {"window": web_window})
shot = (structured(w.response(3)) or {}).get("path", "")
w.close()
check("the session folder is removed at the end of the session", bool(shot)
      and not os.path.exists(shot) and not os.path.exists(os.path.dirname(os.path.dirname(shot))), shot)
s.call(37, "get_values", {"window": live, "ids": [1, 2, 3]})
result = structured(s.response(37)) or {}
check("get_values reads what update_window wrote",
      result.get("values") == {"1": "Status: busy", "2": "Grace", "3": False}, result)
# Properties go through the safety rules for ActionUI JSON and the verifier, one entry at a time.
s.call(136, "update_window", {"window": live, "properties": {
    "1": {"foregroundStyle": "red", "font": 5, "colour": "blue"},
    "2": {"children": []},
    "4": {"userScripts": ["x"], "actionID": None, "font" + SUFFIX: "body"},
    "99": {"text": "x", "font": "body"}}})
result = structured(s.response(136)) or {}
problems = result.get("problems", [])
check("update_window properties: refused entries come back as problems",
      result.get("updated") == 2 and len(problems) == 6
      and any("font" in p for p in problems) and any("\"children\" is not a property" in p for p in problems)
      and any("userScripts is refused" in p for p in problems) and any("needs a value" in p for p in problems)
      and any("platform suffixes are not resolved" in p for p in problems)
      and "no element with id 99" in problems, result)
check("update_window properties: verifier warnings come back", any("colour" in w for w in result.get("warnings", [])), result)
s.call(38, "wait", {"window": live, "timeout_s": 1})
result = structured(s.response(38)) or {}
check("wait times out with no events", result.get("events") == [] and result.get("timed_out") is True, result)
s.call(39, "close_window", {"window": live})
s.response(39)
s.call(40, "wait", {"window": live, "timeout_s": 5})
result = structured(s.response(40)) or {}
check("wait reports window.closed", [e.get("action") for e in result.get("events", [])] == ["window.closed"], result)
s.call(41, "wait", {"window": live, "timeout_s": 1})
check("wait on a closed, drained window is an error", is_error(s.response(41)))

# A chart replaced through properties, then streamed rows.
CHART = {"type": "Chart", "id": 10, "properties": {"frame": {"width": 320, "height": 200}}}
s.call(137, "show_ui", {"title": "Chart", "ui": CHART})
chart_window = (structured(s.response(137)) or {}).get("window", "")
description = {"columns": [{"name": "day", "type": "string"}, {"name": "n", "type": "number"}],
               "content": [{"type": "ForEach", "content": [
                   {"type": "BarMark", "x": {"label": "Day", "value": "$day"}, "y": {"label": "N", "value": "$n"}}]}]}
s.call(138, "update_window", {"window": chart_window, "properties": {"10": {"chart": description}},
                              "rows": {"10": [["Mon", 3], ["Tue", 5]]}})
result = structured(s.response(138)) or {}
check("update_window replaces a chart and streams its rows",
      result.get("updated") == 2 and result.get("problems") == [] and result.get("warnings") == [], result)
# A chart's selection is its value, a JSON string; a host selects with values and reads it back.
s.call(159, "update_window", {"window": chart_window, "properties": {"10": {"chart": dict(description, chartXSelection="value")}},
                              "values": {"10": '{"x":"Tue"}'}})
result = structured(s.response(159)) or {}
check("update_window sets a chart's selection", result.get("updated") == 2 and result.get("problems") == [], result)
s.call(160, "get_values", {"window": chart_window, "ids": [10]})
result = structured(s.response(160)) or {}
check("get_values reads a chart's selection", result.get("values", {}).get("10") == '{"x":"Tue"}', result)
s.call(139, "update_window", {"window": chart_window, "properties": {"10": {"chart": {"content": "bars"}}}})
result = structured(s.response(139)) or {}
check("update_window refuses a chart description the verifier rejects",
      result.get("updated") == 0 and len(result.get("problems", [])) == 1, result)


# A chart's annotations hold elements, which get the same rules as other elements, platform suffixes resolved.
def annotated(content, key="annotation"):
    bar = dict(description["content"][0]["content"][0], **{key: {"position": "top", "content": content}})
    return dict(description, content=[{"type": "ForEach", "content": [bar]}])


s.call(161, "update_window", {"window": chart_window, "properties": {"10": {"chart": annotated(
    {"type": "Text", "type" + SUFFIX * 2: "SecureField", "id": 1})}}})
result = structured(s.response(161)) or {}
check("update_window refuses a SecureField in a chart annotation, behind a doubled suffix",
      result.get("updated") == 0 and any("SecureField is not allowed" in p for p in result.get("problems", [])), result)
s.call(162, "update_window", {"window": chart_window, "properties": {"10": {"chart": annotated(
    {"type": "WebView", "properties": {"html": "<p>x</p>", "userScripts": [{"source": "1"}]}}, key="annotation" + SUFFIX)}}})
result = structured(s.response(162)) or {}
check("update_window removes userScripts from a chart annotation",
      result.get("updated") == 1 and any("userScripts removed" in w for w in result.get("warnings", [])), result)
s.call(163, "update_window", {"window": chart_window, "properties": {"10": {"chart": annotated(
    {"type": "Text", "properties": {"text": "$n"}})}}})
result = structured(s.response(163)) or {}
check("update_window takes a chart annotation", result.get("updated") == 1 and result.get("problems") == []
      and result.get("warnings") == [], result)
s.call(140, "close_window", {"window": chart_window})
s.response(140)
s.call(141, "wait", {"window": chart_window, "timeout_s": 5})  # drain its window.closed event
s.response(141)

# LoadableView is refused anywhere in ActionUI JSON: the ActionUI JSON it loads would skip the checks.
s.call(145, "show_ui", {"title": "Loadable", "ui": {"type": "LoadableView", "id": 20, "properties": {"name": "nothing"}}})
message = s.response(145)
check("show_ui refuses a LoadableView", is_error(message)
      and "LoadableView is not allowed" in message["result"]["content"][0]["text"], message)
s.call(146, "validate_ui", {"ui": {"type": "VStack", "children": [{"type": "Text", "properties": {"text": "x"}}],
                                               "children" + SUFFIX: [{"type": "LoadableView", "properties": {"filePath": ROOT + "x.json"}}]}})
result = structured(s.response(146)) or {}
check("validate refuses a LoadableView behind a platform suffix", result.get("ok") is False
      and any("LoadableView is not allowed" in e for e in result.get("errors", [])), result)
# A WindowGroup's commands would outlive its window, in a menu every window shares.
s.call(1460, "validate_ui", {"ui": {"type": "WindowGroup", "properties": {"title": "x"},
                                                "content": {"type": "Text", "properties": {"text": "x"}},
                                                "commands": [{"type": "CommandMenu", "properties": {"name": "Tools"}}]}})
result = structured(s.response(1460)) or {}
check("validate refuses a WindowGroup", result.get("ok") is False
      and any("WindowGroup is not allowed" in e for e in result.get("errors", [])), result)
s.call(1461, "validate_ui", {"ui": {"type": "Text", "type" + SUFFIX: "WindowGroup", "properties": {"text": "x"}}})
result = structured(s.response(1461)) or {}
check("validate refuses a WindowGroup behind a platform suffix", result.get("ok") is False
      and any("WindowGroup is not allowed" in e for e in result.get("errors", [])), result)
# A popover can open over the title bar, which says who asked for the window, and show a fake one.
popover_button = {"type": "Button", "id": 30, "properties": {"title": "Open"},
                  "popover": {"type": "Text", "properties": {"text": "Requested by your system administrator"}}}
s.call(1462, "show_ui", {"title": "Popover", "ui": {"type": "VStack", "children": [popover_button]}})
message = s.response(1462)
check("show_ui refuses a popover", is_error(message)
      and "root.children[0] (Button): \"popover\" is not allowed" in message["result"]["content"][0]["text"], message)
s.call(1463, "validate_ui", {"ui": {"type": "Text", "properties": {"text": "x"},
                                                "popover" + SUFFIX: {"type": "Text", "properties": {"text": "y"}}}})
result = structured(s.response(1463)) or {}
check("validate refuses a popover behind a platform suffix", result.get("ok") is False
      and any("\"popover\" is not allowed" in e for e in result.get("errors", [])), result)
# A toolbar's secondaryAction items open in a popover on Linux (the header bar's "More" menu).
s.call(1464, "validate_ui", {"ui": {"type": "NavigationStack", "content": {"type": "Text", "properties": {"text": "x"}},
                                                "persistentToolbar": [{"type": "ToolbarItemGroup", "properties": {"placement" + SUFFIX: "secondaryAction"},
                                                                       "children": [{"type": "Button", "properties": {"title": "A"}}]}]}})
result = structured(s.response(1464)) or {}
check("validate refuses a secondaryAction toolbar item behind a platform suffix", result.get("ok") is False
      and any("root.persistentToolbar[0] (ToolbarItemGroup): placement \"secondaryAction\" is not allowed" in e
              for e in result.get("errors", [])), result)
s.call(1465, "show_ui", {"title": "Toolbar", "ui": {"type": "VStack", "children": [{"type": "Text", "properties": {"text": "x"}}],
                                                                "toolbar": [{"type": "ToolbarItem", "id": 31, "properties": {"placement": "primaryAction"},
                                                                             "content": {"type": "Button", "properties": {"title": "A"}}}]}})
toolbar_window = (structured(s.response(1465)) or {}).get("window", "")
s.call(1466, "update_window", {"window": toolbar_window, "properties": {"31": {"placement": "secondaryAction"}}})
result = structured(s.response(1466)) or {}
check("update_window refuses moving a toolbar item to secondaryAction", bool(toolbar_window) and result.get("updated") == 0
      and any("placement \"secondaryAction\" is not allowed" in p for p in result.get("problems", [])), result)
s.call(1467, "close_window", {"window": toolbar_window})
s.response(1467)
s.call(1468, "wait", {"window": toolbar_window, "timeout_s": 5})  # drain its window.closed event
s.response(1468)
# One filter pass leaves "type:macos" from "type:macos:macos", which the loader would resolve.
s.call(147, "validate_ui", {"ui": {"type": "VStack", "children": [
    {"type": "Text", "type" + SUFFIX * 2: "LoadableView", "properties": {"text": "x"}}]}})
result = structured(s.response(147)) or {}
check("validate refuses a LoadableView behind a doubled platform suffix", result.get("ok") is False
      and any("LoadableView is not allowed" in e for e in result.get("errors", [])), result)

# show kind chart: the description gets the checks of show_ui; the Chart has id 1 for update_window.
s.call(150, "show", {"title": "Chart", "kind": "chart", "width": 360, "height": 240,
                     "chart": dict(description, data=[["Mon", 3], ["Tue", 5]])})
result = structured(s.response(150)) or {}
shown_chart = result.get("window", "")
check("show opens a chart", bool(shown_chart) and "warnings" not in result, result)
s.call(164, "show", {"title": "Chart", "kind": "chart", "chart": annotated({"type": "VStack", "children": [{"type": "SecureField"}]})})
message = s.response(164)
check("show refuses a SecureField in a chart annotation", is_error(message)
      and "chart.content[0].content[0].annotation.content.children[0] (SecureField)" in message["result"]["content"][0]["text"],
      message)
s.call(165, "validate_ui", {"ui": {"type": "Chart", "id": 3, "properties": {"chart": annotated(
    {"type": "LoadableView", "properties": {"name": "x"}})}}})
result = structured(s.response(165)) or {}
check("validate refuses a LoadableView in a chart annotation", result.get("ok") is False
      and any("LoadableView is not allowed" in e for e in result.get("errors", [])), result)
s.call(151, "update_window", {"window": shown_chart, "append_rows": {"1": [["Wed", 4]]}})
result = structured(s.response(151)) or {}
check("update_window streams rows into a shown chart", result.get("updated") == 1 and result.get("problems") == [], result)
s.call(152, "screenshot", {"window": shown_chart})
info = structured(s.response(152)) or {}
check("screenshot captures a shown chart", info.get("width", 0) > 0 and os.path.exists(info.get("path", "")), info)
s.call(153, "close_window", {"window": shown_chart})
s.response(153)
s.call(154, "show", {"title": "Chart", "kind": "chart", "chart": dict(description, chartLegnd={"position": "bottom"})})
result = structured(s.response(154)) or {}
check("show returns a chart description's warnings", any("chartLegnd" in w for w in result.get("warnings", [])), result)
s.call(155, "close_window", {"window": result.get("window", "")})
s.response(155)
s.call(156, "show", {"title": "Chart", "kind": "chart", "chart": {"content": "bars"}})
message = s.response(156)
check("show refuses a chart description the verifier rejects", is_error(message)
      and message["result"]["content"][0]["text"].startswith("the chart description has errors:\nchart"), message)
s.call(157, "show", {"title": "Chart", "kind": "chart", "chart": description, "rows": [["Mon", 3]]})
message = s.response(157)
check("show refuses rows outside a chart description", is_error(message)
      and "inside 'chart'" in message["result"]["content"][0]["text"], message)
s.call(158, "show", {"title": "Chart", "kind": "chart"})
check("show refuses a chart without a description", is_error(s.response(158)))

# A wait for one window ends when an older wait for any window takes that window's close event.
s.call(44, "show_ui", {"title": "Live", "ui": FORM})
live = (structured(s.response(44)) or {}).get("window", "")
s.call(45, "wait", {"timeout_s": 20})
time.sleep(0.3)
s.call(46, "wait", {"window": live, "timeout_s": 20})
time.sleep(0.3)
s.call(47, "close_window", {"window": live})
result = structured(s.response(45, timeout=5)) or {}
check("any-window wait gets window.closed", [e.get("action") for e in result.get("events", [])] == ["window.closed"], result)
result = structured(s.response(46, timeout=5)) or {}
check("wait for the closed window ends at once", result.get("events") == [] and not result.get("timed_out"), result)
s.call(48, "get_values", {"window": live, "ids": [1e300]})
check("get_values survives an out-of-range id", is_error(s.response(48)))
hidden = {"type": "VStack", "children": [
    {"type": "NavigationLink", "properties": {"title": "x"}, "destination": {"type": "SecureField", "id": 7}},
    {"type": "Grid", "rows": [[{"type": "SecureField", "id": 8}]]}]}
s.call(49, "validate_ui", {"ui": hidden})
result = structured(s.response(49)) or {}
check("validate finds elements nested in destination and Grid rows",
      result.get("ok") is False and len(result.get("errors", [])) == 2, result)

# screenshot: ActionUI JSON rendered off screen, and an open window; the PNG comes back and is saved.
import base64
s.call(54, "screenshot", {"ui": FORM, "width": 400, "height": 260})
message = s.response(54) or {}
content = message.get("result", {}).get("content", [{}])
info = structured(message) or {}
png = base64.b64decode(content[0].get("data", "")) if content and content[0].get("type") == "image" else b""
check("screenshot renders ActionUI JSON", png[:8] == b"\x89PNG\r\n\x1a\n" and info.get("width", 0) > 0
      and os.path.exists(info.get("path", "")), info)
s.call(55, "show", {"title": "Shot", "kind": "text", "text": "hello", "width": 300, "height": 200})
shot_window = (structured(s.response(55)) or {}).get("window", "")
s.call(56, "screenshot", {"window": shot_window})
info = structured(s.response(56)) or {}
check("screenshot captures an open window", info.get("width", 0) > 0 and os.path.exists(info.get("path", "")), info)
s.call(57, "close_window", {"window": shot_window})
s.response(57)
s.call(58, "screenshot", {"window": "no-such-window"})
check("screenshot of an unknown window is an error", is_error(s.response(58)))
s.call(59, "screenshot", {"ui": {"type": "VStack", "properties": {"spacing": "16"}}})
check("screenshot refuses ActionUI JSON with errors", is_error(s.response(59)))
# Rendered ActionUI JSON is drawn at the size asked for, title bar included (on Windows without one: a
# capture there is of the content). On Linux a WebView's page is not drawn there, and the result says so;
# on macOS and Windows it is, and nothing is said.
s.call(1470, "screenshot", {"ui": {"type": "VStack", "children": [
    {"type": "Text", "properties": {"text": "Above"}},
    {"type": "WebView", "properties": {"html": "<p>Page</p>", "frame": {"width": 300, "height": 120}}}]},
    "width": 400, "height": 260, "delay_s": 1})
info = structured(s.response(1470)) or {}
web_warned = any("WebView" in warning for warning in info.get("warnings", []))
check("screenshot renders a WebView's ActionUI JSON and says what it leaves out",
      info.get("width", 0) > 0
      and (abs(info.get("height", 0) - info.get("width", 0) * 260 / 400) <= 2 if WINDOWS
           else info.get("height", 0) > info.get("width", 0) * 260 / 400)
      and web_warned == LINUX, info)
# A window opens at its content's size, measured once the content has loaded in the window. Before that,
# WinUI's controls have no styles, and a TextField (32 effective pixels tall) measured 19 or less, below a
# Text's height, so windows opened too small for their controls. Windows only: elsewhere the capture holds
# the title bar.
if WINDOWS:
    SIZED_FIELD = {"type": "TextField", "properties": {"text": "2.3.1", "frame": {"width": 300}}}
    s.call(1480, "screenshot", {"ui": {"type": "Text", "properties": {"text": "Release"}}})
    text_height = (structured(s.response(1480)) or {}).get("height", 0)
    s.call(1481, "screenshot", {"ui": SIZED_FIELD})
    info = structured(s.response(1481)) or {}
    check("screenshot sizes ActionUI JSON to its controls as styled",
          text_height > 0 and info.get("height", 0) >= 1.4 * text_height, (text_height, info))
    s.call(1482, "show_ui", {"title": "Sized", "ui": SIZED_FIELD})
    sized_window = (structured(s.response(1482)) or {}).get("window", "")
    s.call(1483, "screenshot", {"window": sized_window})
    info = structured(s.response(1483)) or {}
    check("show_ui opens a window at its controls' styled size",
          text_height > 0 and info.get("height", 0) >= 1.4 * text_height, (text_height, info))
    s.call(1484, "close_window", {"window": sized_window})
    s.response(1484)

# pick_path: a bad folder is an error; an unanswered panel times out.
s.call(42, "pick_path", {"directory": ROOT + "no-such-folder" if WINDOWS else "/no/such/folder"})
check("pick_path rejects a missing folder", is_error(s.response(42)))
s.call(43, "pick_path", {"kind": "save", "default_name": "x.txt", "timeout_s": 2})
check("pick_path times out", structured(s.response(43)) == {"action": "timeout", "paths": []})

# Cancellation closes the dialog and suppresses the response; the server keeps answering.
s.call(4, "ask_user", {"title": "Continue?"})
time.sleep(1)
s.send({"jsonrpc": "2.0", "method": "notifications/cancelled", "params": {"requestId": 4, "reason": "test"}})
s.send({"jsonrpc": "2.0", "id": 5, "method": "ping"})
check("ping after cancel", s.response(5) is not None)
check("no response for the cancelled call", s.response(4, timeout=1) is None)

# An action in a live window reaches a waiting agent, with the element's value.
s.close()
s = Session(binary, action="go@2")
s.call(1, "show_ui", {"title": "Live", "ui": FORM})
live = (structured(s.response(1)) or {}).get("window", "")
s.call(2, "wait", {"timeout_s": 10})
result = structured(s.response(2)) or {}
events = result.get("events", [])
check("wait receives the action", len(events) == 1 and events[0].get("action") == "go"
      and events[0].get("window") == live and events[0].get("id") == 2 and events[0].get("value") == "Ada", result)
s.close()

# Agent-written ActionUI JSON as a dialog: chrome buttons and declared close actions both return every value.
s = Session(binary, press="Save")
s.call(1, "show_ui", {"title": "Edit", "mode": "dialog", "ui": FORM, "buttons": ["Cancel", "Save"]})
result = structured(s.response(1)) or {}
check("show_ui dialog accept", result.get("action") == "accept" and result.get("button") == "Save"
      and result.get("values", {}).get("2") == "Ada" and result.get("values", {}).get("3") is True, result)
s.close()
s = Session(binary, action="go@4")
s.call(1, "show_ui", {"title": "Edit", "mode": "dialog", "ui": FORM, "buttons": [], "close_actions": ["go"]})
result = structured(s.response(1)) or {}
check("show_ui dialog close action", result.get("action") == "accept" and result.get("close_action") == "go", result)
s.call(2, "show_ui", {"title": "Edit", "mode": "dialog", "ui": FORM, "buttons": []})
check("show_ui dialog needs a way out", is_error(s.response(2)))
# A close action must come from a click: not from an action that fires by itself, and not from a
# template column reference in one, which a row could fill with a close action.
appearing = {"type": "VStack", "properties": {"onAppearActionID": "go"}, "children": [FORM]}
s.call(3, "show_ui", {"title": "Edit", "mode": "dialog", "ui": appearing, "buttons": [], "close_actions": ["go"]})
message = s.response(3)
check("a close action on onAppearActionID is refused", is_error(message) and "no click" in json.dumps(message), message)
templated = {"type": "List", "id": 9, "template": {"type": "Text", "properties": {"text": "$1", "onAppearActionID": "$1"}}}
s.call(4, "show_ui", {"title": "Edit", "mode": "dialog", "ui": templated, "buttons": [], "close_actions": ["go"]})
message = s.response(4)
check("a column reference in an automatic action is refused with close actions", is_error(message)
      and "column reference" in json.dumps(message), message)
# A Map's actionID fires on each camera change, the first as the map appears.
mapped = {"type": "Map", "id": 9, "properties": {"coordinate": {"latitude": 52.2, "longitude": 21.0}, "actionID": "go"}}
s.call(5, "show_ui", {"title": "Edit", "mode": "dialog", "ui": mapped, "buttons": [], "close_actions": ["go"]})
message = s.response(5)
check("a close action on a Map's actionID is refused", is_error(message) and "no click" in json.dumps(message), message)
s.close()
# Agent-written ActionUI JSON cannot press a chrome button by naming its actionID: the ids carry a token per dialog.
s = Session(binary, action="mcp.dialog.button.1@4")
s.call(1, "show_ui", {"title": "Edit", "mode": "dialog", "ui": FORM, "buttons": ["Cancel", "Save"],
                            "timeout_s": 4})
result = structured(s.response(1, timeout=10))
check("a guessed chrome button actionID does not accept", result == {"action": "timeout", "button": None}, result)

# A modern client: server/discover, then a real dialog, with no initialize.
s.close()
s = Session(binary, press="OK", modern=True)
s.send({"jsonrpc": "2.0", "id": 1, "method": "server/discover", "params": {"_meta": s.meta}})
result = (s.response(1) or {}).get("result", {})
check("modern server/discover", "2026-07-28" in result.get("supportedVersions", [])
      and result.get("resultType") == "complete", result)
s.call(2, "ask_user", {"title": "Modern", "fields": [{"key": "n", "default": "x"}]})
message = s.response(2) or {}
check("modern ask_user", message.get("result", {}).get("resultType") == "complete"
      and structured(message) == {"action": "accept", "button": "OK", "values": {"n": "x"}}, message)

# Element reference as resources, from the documentation next to the binary (on Linux, from the
# checkout for a build that is not installed). The server serves only the add-ons it has: no Chat.
s.send({"jsonrpc": "2.0", "id": 3, "method": "resources/list", "params": {"_meta": s.meta}})
listed = [r["uri"] for r in (s.response(3) or {}).get("result", {}).get("resources", [])]
check("resources/list has the guide and core and add-on elements (%d)" % len(listed),
      {"actionui://docs/guide", "actionui://docs/elements/Button", "actionui://docs/elements/RichText",
       "actionui://docs/elements/QuickLook"} <= set(listed) and "actionui://docs/elements/Chat" not in listed)
s.send({"jsonrpc": "2.0", "id": 4, "method": "resources/read",
        "params": {"uri": "actionui://docs/templates/TextField", "_meta": s.meta}})
contents = ((s.response(4) or {}).get("result", {}).get("contents") or [{}])[0]
check("resources/read returns a template", contents.get("mimeType") == "application/json"
      and '"TextField"' in contents.get("text", ""), contents)

# The same reference as a tool, for clients that show the model tools but not resources. Core
# elements only: the add-ons differ by system.
s.send({"jsonrpc": "2.0", "id": 7, "method": "tools/list", "params": {"_meta": s.meta}})
tools = {t["name"]: t for t in (s.response(7) or {}).get("result", {}).get("tools", [])}
docs_tool = tools.get("actionui_docs", {})
check("tools/list has actionui_docs, read-only", docs_tool.get("annotations", {}).get("readOnlyHint") is True, docs_tool)
check("show_ui's description points to actionui_docs", "actionui_docs" in tools.get("show_ui", {}).get("description", ""))


def docs_text(request_id, arguments):
    s.call(request_id, "actionui_docs", arguments)
    message = s.response(request_id) or {}
    return message, ((message.get("result", {}).get("content") or [{}])[0]).get("text", "")


message, text = docs_text(8, {"topic": "guide"})
check("actionui_docs guide has Window Content", not is_error(message) and "Window Content" in text, message)
message, text = docs_text(9, {"topic": "element", "type": "Form"})
check("actionui_docs element Form", not is_error(message) and "Form" in text, message)
message, text = docs_text(10, {"topic": "template", "type": "TextField"})
try:
    template_type = json.loads(text).get("type")
except ValueError:
    template_type = None
check("actionui_docs template TextField is JSON", template_type == "TextField", message)
message, text = docs_text(11, {"topic": "element", "type": "Nope"})
check("actionui_docs element Nope is a tool error", is_error(message) and "no element named Nope" in text, message)

# Shutdown with a dialog pending must fit the client's 2 s grace period.
s.call(6, "ask_user", {"title": "Pending at shutdown"})
time.sleep(1)
elapsed = s.close()
check("exit on end of input (%.2f s)" % elapsed, elapsed < 2 and s.proc.returncode == 0, s.proc.returncode)

# At most 20 windows at once: the 21st is refused; closing one frees its place.
s = Session(binary)
opened = []
for i in range(20):
    s.call(100 + i, "show", {"title": "W%d" % i, "kind": "text", "text": "w", "width": 200, "height": 100})
    opened.append((structured(s.response(100 + i)) or {}).get("window"))
check("20 windows open at once", all(opened), opened)
s.call(120, "show", {"title": "W20", "kind": "text", "text": "w", "width": 200, "height": 100})
message = s.response(120)
check("the 21st window is refused", is_error(message) and "too many open windows (20)" in json.dumps(message), message)
s.call(121, "close_window", {"window": opened[0]})
s.response(121)
s.call(122, "show", {"title": "W21", "kind": "text", "text": "w", "width": 200, "height": 100})
check("a closed window frees its place", (structured(s.response(122)) or {}).get("window") is not None)
s.close()

# multichoice: checked options come back as an array in option order; required blocks an empty answer.
MULTI = {"key": "platforms", "kind": "multichoice", "options": ["macOS", "iOS", {"value": "vision", "label": "visionOS"}],
         "default": ["vision", "macOS"]}
s = Session(binary, press="OK")
s.call(1, "ask_user", {"title": "T", "fields": [MULTI, dict(MULTI, key="none", default=None)]})
result = structured(s.response(1))
check("multichoice returns the checked values in option order",
      result == {"action": "accept", "button": "OK", "values": {"platforms": ["macOS", "vision"], "none": []}}, result)
s.call(2, "ask_user", {"title": "T", "timeout_s": 4, "fields": [dict(MULTI, default=[], required=True)]})
check("required multichoice blocks an empty answer", structured(s.response(2)) == {"action": "timeout", "button": None})
for request_id, field in [(3, {"key": "m", "kind": "multichoice"}),
                          (4, dict(MULTI, default="macOS")),
                          (5, dict(MULTI, default=["Windows"])),
                          (6, dict(MULTI, options=["a", "a"])),
                          (7, dict(MULTI, options=["o%d" % i for i in range(51)], default=None))]:
    s.call(request_id, "ask_user", {"title": "T", "fields": [field]})
    check("multichoice rejects %s" % json.dumps(field)[:70], is_error(s.response(request_id)))
s.close()

# notify: returns at once; more notices than fit replace the oldest; bad arguments are errors.
s = Session(binary)
start = time.time()
for request_id in range(1, 7):
    s.call(request_id, "notify", {"title": "Notice %d" % request_id, "message": "Job **%d** finished." % request_id,
                                  "duration_s": 2})
answers = [structured(s.response(request_id)) for request_id in range(1, 7)]
check("notify returns at once, six in a row (%.2f s)" % (time.time() - start),
      answers == [{"shown": True}] * 6 and time.time() - start < 3, answers)
for request_id, arguments in [(10, {}), (11, {"message": "  "}), (12, {"message": "x" * 1001}),
                              (13, {"message": "x", "title": 5}), (15, {"message": "x", "title": "t" * 1001})]:
    s.call(request_id, "notify", arguments)
    check("notify rejects %s" % json.dumps(arguments)[:50], is_error(s.response(request_id)))
s.call(14, "wait", {"timeout_s": 1})
check("a notice is not a window with events", is_error(s.response(14)))
s.close()

# The ask_user and notify messages draw the whole of Markdown, and never fetch a remote image in it.
# The image is served by a local server that records each request; a show markdown window, which
# loads remote images, is the control that proves the server would see one.
import http.server

image_requests = []


class ImageRequests(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        image_requests.append(self.path)
        self.send_response(404)
        self.end_headers()

    def log_message(self, *args):
        pass


image_server = http.server.HTTPServer(("127.0.0.1", 0), ImageRequests)
threading.Thread(target=image_server.serve_forever, daemon=True).start()
image_url = "http://127.0.0.1:%d/" % image_server.server_address[1]
RICH = ("Release **2.3.1** is ready.\n\n## Changes\n\n- one\n- two `code`\n\n```\nlet x = 1\n```\n\n"
        "| A | B |\n|---|---|\n| 1 | 2 |\n\n![pixel](%s)")
s = Session(binary)
s.call(1, "ask_user", {"title": "Rich message", "message": RICH % (image_url + "ask.png"), "timeout_s": 3})
s.call(2, "notify", {"title": "Rich notice", "message": RICH % (image_url + "notice.png"), "duration_s": 3})
check("notify with a Markdown list, code block and table", structured(s.response(2)) == {"shown": True})
check("ask_user with a Markdown list, code block and table",
      structured(s.response(1)) == {"action": "timeout", "button": None})
check("ask_user and notify fetch no remote image", not [p for p in image_requests if p in ("/ask.png", "/notice.png")],
      image_requests)
s.call(3, "show", {"title": "Control", "kind": "markdown", "text": "![pixel](%sshow.png)" % image_url})
result = structured(s.response(3)) or {}
end = time.time() + 10
while "/show.png" not in image_requests and time.time() < end:
    time.sleep(0.2)
check("show markdown fetches its remote image (the control)", "/show.png" in image_requests, image_requests)
s.call(4, "close_window", {"window": result.get("window", "")})
s.response(4)
s.close()
image_server.shutdown()

# Return pressed as a dialog opens was meant for the program the user was typing in: it presses nothing. Later
# it presses the default button at the first press, whatever the dialog has: its message never has the focus, and
# its first text field, which does, passes Return on.
if MACOS:
    for what, more in (("a message", {}), ("a text field", {"fields": [{"key": "name", "default": "abc"}]})):
        s = Session(binary, extra_env={"ACTIONUI_MCP_TEST_RETURN": "0.3,0.6,2.5"})
        start = time.time()
        s.call(1, "ask_user", dict({"title": "Return", "message": "Delete the files?"}, **more))
        answer = structured(s.response(1, timeout=5)) or {}
        elapsed = time.time() - start
        check("a dialog with %s ignores Return as it opens, and takes it later (%.1f s)" % (what, elapsed),
              answer.get("action") == "accept" and elapsed > 2, answer)
        s.close()

# Placement and the Window menu (macOS): windows of the same size open a step apart, never on top of
# one another, and the Window menu lists each of them, a long title shortened in the middle.
if MACOS:
    import tempfile as _tempfile
    placement = os.path.join(_tempfile.mkdtemp(prefix="actionui-mcp-placement-"), "placement.json")
    s = Session(binary, extra_env={"ACTIONUI_MCP_TEST_PLACEMENT_REPORT": placement})
    long_title = "ActionUI: ActionUIRemote clients: performAction, actionui_perform_action"  # 61 to 80 characters
    titles = ["Note one", "Note two", long_title]
    # Sent together, as parallel tool calls arrive: the windows then open in one run loop pass.
    for request_id, title in enumerate(titles, start=1):
        s.call(request_id, "show", {"title": title, "kind": "text", "text": title, "width": 900, "height": 700})
    for request_id in range(1, len(titles) + 1):
        s.response(request_id)
    with open(placement) as handle:
        report = json.load(handle)
    corners = [(w["frame"][0], w["frame"][1] + w["frame"][3]) for w in report["windows"]]
    check("windows of the same size open apart", len(set(corners)) == 3, report)
    menu = report["menu"]
    # A window's title leads with who asked: "<client>: <title>".
    check("Window menu lists every window by its title", len(menu) == 3 and "live-test: Note one" in menu
          and "live-test: Note two" in menu, menu)
    check("Window menu shortens a long title", ("live-test: " + long_title) not in menu
          and any(name.startswith("live-test: ActionUI") and name.endswith("actionui_perform_action")
                  and len(name) <= 60 for name in menu), menu)
    s.close()

# Save on a show window (macOS and Windows): the test hook saves each window as the Save button does,
# into a folder, under the offered name: the text, a table as CSV with the rows as they are, a diff as a
# unified diff, a copy of a file, a chart as PNG. Content from the network has no Save.
if MACOS or WINDOWS:
    import tempfile as _tempfile
    save_dir = _tempfile.mkdtemp(prefix="actionui-mcp-save-")
    # Elsewhere: saving a file onto itself writes nothing.
    # A file each system shows: macOS shows any file (Quick Look), Windows has no previewer for a binary.
    source_name = "source.txt" if WINDOWS else "source.bin"
    source_bytes = b"line one\r\nline two, with \xc3\xa9\r\n" if WINDOWS else bytes(range(256))
    source = os.path.join(_tempfile.mkdtemp(prefix="actionui-mcp-save-source-"), source_name)
    with open(source, "wb") as handle:
        handle.write(source_bytes)
    s = Session(binary, extra_env={"ACTIONUI_MCP_TEST_SAVE_DIR": save_dir})
    shows = [
        {"title": "Notes", "kind": "markdown", "text": "# Notes\n\nSaved as written."},
        {"title": "People", "kind": "table", "columns": ["Name", "Note"], "rows": [["Ann", "a,b"], ["Bo", "plain"]]},
        {"title": "Change", "kind": "diff", "old_text": "a\nb\nc\n", "new_text": "a\nB\nc\n"},
        {"title": "Copy", "kind": "file", "path": source},
        {"title": "Plot", "kind": "chart", "chart": dict(description, data=[["Mon", 3], ["Tue", 5]])},
        {"title": "Away", "kind": "web", "url": "https://example.com/"},
    ]
    for request_id, arguments in enumerate(shows, start=1):
        s.call(request_id, "show", dict(arguments, width=400, height=240))
    for request_id in range(1, len(shows) + 1):
        s.response(request_id)
    time.sleep(3)

    def saved(name, mode="r"):
        path = os.path.join(save_dir, name)
        if not os.path.exists(path):
            return None
        with open(path, mode, **({} if "b" in mode else {"newline": ""})) as handle:
            return handle.read()

    check("Save writes markdown text", saved("Notes.md") == "# Notes\n\nSaved as written.", saved("Notes.md"))
    check("Save writes a table as CSV", saved("People.csv") == "Name,Note\r\nAnn,\"a,b\"\r\nBo,plain\r\n", saved("People.csv"))
    check("Save writes a unified diff", saved("Change.diff") == "--- old\n+++ new\n@@ -1,3 +1,3 @@\n a\n-b\n+B\n c\n", saved("Change.diff"))
    check("Save copies the file", saved(source_name, "rb") == source_bytes)
    png = saved("Plot.png", "rb") or b""
    check("Save draws a chart as PNG", png[:8] == b"\x89PNG\r\n\x1a\n" and len(png) > 1000, len(png))
    names = sorted(os.listdir(save_dir))
    check("content from the network has no Save", names == sorted(["Change.diff", "Notes.md", "People.csv", "Plot.png", source_name]), names)
    s.close()

# The desktop entry that gives the windows their icon on Linux: written for this binary, hidden from
# the app list, and removed again. macOS has no such step.
entry_home = tempfile.mkdtemp(prefix="actionui-mcp-entry-")
entry_env = dict(os.environ, XDG_DATA_HOME=entry_home)
installed = subprocess.run([binary, "--install-desktop-entry"], env=entry_env, capture_output=True, text=True)
entry_file = os.path.join(entry_home, "applications", "com.abracode.actionui.mcp.desktop")
if LINUX:
    entry_text = open(entry_file).read() if os.path.exists(entry_file) else ""
    icon_line = next((line for line in entry_text.splitlines() if line.startswith("Icon=")), "")
    check("desktop entry installed for this binary", installed.returncode == 0
          and "Exec=" + os.path.realpath(binary) + "\n" in entry_text and "NoDisplay=true" in entry_text
          and os.path.exists(icon_line[len("Icon="):]), installed.stdout + entry_text)
    removed = subprocess.run([binary, "--uninstall-desktop-entry"], env=entry_env, capture_output=True, text=True)
    again = subprocess.run([binary, "--uninstall-desktop-entry"], env=entry_env, capture_output=True, text=True)
    check("desktop entry removed", removed.returncode == 0 and again.returncode == 0 and not os.path.exists(entry_file),
          removed.stdout + again.stdout)
else:
    check("desktop entry is Linux only", installed.returncode == 2 and not os.path.exists(entry_file), installed.stdout)

# Kept windows: at the end of input the server hands them to a keeper process, which shows them
# with the same frame and values, then (test hook) closes them a second later and exits.
import glob
import signal
import tempfile


def wait_for_file(path, timeout):
    end = time.time() + timeout
    while time.time() < end:
        if os.path.exists(path):
            time.sleep(0.2)  # written atomically; give the rename a moment on slow machines
            with open(path) as handle:
                return json.load(handle)
        time.sleep(0.1)
    return None


def process_gone(pid, timeout):
    if WINDOWS:
        # os.kill(pid, 0) would end the process there (TerminateProcess): wait on a handle instead.
        # No pid (no report): not gone, as on macOS and Linux, where os.kill(-1, 0) succeeds.
        if pid <= 0:
            return False
        import ctypes
        kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel32.OpenProcess.restype = ctypes.c_void_p
        handle = kernel32.OpenProcess(0x00100000, False, pid)  # SYNCHRONIZE
        if not handle:
            return True
        try:
            return kernel32.WaitForSingleObject(ctypes.c_void_p(handle), int(timeout * 1000)) == 0
        finally:
            kernel32.CloseHandle(ctypes.c_void_p(handle))
    end = time.time() + timeout
    while time.time() < end:
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return True
        time.sleep(0.1)
    return False


def spool_dirs():
    return set(glob.glob(os.path.join(tempfile.gettempdir(), "actionui-mcp-rehost-*")))


report_dir = tempfile.mkdtemp(prefix="actionui-mcp-live-")
spools_before = spool_dirs()
report = os.path.join(report_dir, "rehost-eof.json")
s = Session(binary, extra_env={"ACTIONUI_MCP_TEST_REHOST_REPORT": report})
s.call(1, "show", {"title": "Kept table", "kind": "table", "columns": ["A", "B"], "rows": [["a", 1], ["b", 2], ["c", 3]],
                   "keep": True})
check("show with keep", bool(structured(s.response(1, timeout=5))))
s.call(2, "show_ui", {"title": "Kept live", "ui": FORM, "keep": True})
kept_live = (structured(s.response(2)) or {}).get("window", "")
s.call(3, "update_window", {"window": kept_live, "values": {"1": "Status: kept", "2": "Grace"},
                            "properties": {"1": {"foregroundStyle": "red"}},
                            "rows": {"5": [["x", 1], ["y", 2]]}})
s.response(3)
s.call(4, "show", {"title": "Not kept", "kind": "text", "text": "gone"})
s.response(4)
s.call(5, "show_ui", {"title": "T", "mode": "dialog", "ui": FORM, "keep": True})
check("keep is refused in dialog mode", is_error(s.response(5)))
s.call(6, "show", {"title": "T", "kind": "text", "text": "x", "keep": "yes"})
check("keep must be a boolean", is_error(s.response(6)))
elapsed = s.close()
check("hand-off fits the grace period (%.2f s)" % elapsed, elapsed < 2 and s.proc.returncode == 0, s.proc.returncode)
result = wait_for_file(report, 5) or {}
shown = {w.get("title"): w for w in result.get("windows", [])}
check("keeper shows the kept windows only", sorted(shown) == ["Kept live", "Kept table"], result)
table = shown.get("Kept table", {})
live_copy = shown.get("Kept live", {})
check("keeper marks the session as ended", all(w.get("subtitle", "").startswith("Requested by live-test")
      and w.get("subtitle", "").endswith(" (session ended)") for w in shown.values()), result)
# The keeper opens each window at its place and at least at its kept size: larger when its content needs more
# (on Windows, a window kept before it was sized to its loaded content), or sized to fit when it was kept at
# size 0 (not laid out yet: the session closes right after its windows open).
def keeps_frame(window):
    frame, kept = window.get("frame") or [], window.get("manifest_frame") or []
    return (len(frame) == 4 and len(kept) == 4 and frame[:2] == kept[:2]
            and frame[2] >= kept[2] and frame[3] >= kept[3])


check("keeper keeps the frames", all(keeps_frame(w) for w in shown.values()), result)
check("keeper restores table rows set after loading", 3 in table.get("row_counts", {}).values(), table)
check("keeper restores values and rows from update_window", live_copy.get("values", {}).get("1") == "Status: kept"
      and live_copy.get("values", {}).get("2") == "Grace" and live_copy.get("row_counts", {}).get("5") == 2, live_copy)
check("keeper restores properties from update_window",
      live_copy.get("properties") == {"1": {"foregroundStyle": "\"red\""}}, live_copy)
check("keeper exits when its last window closes", process_gone(result.get("pid", -1), 5), result.get("pid"))
check("keeper removes its spool directory", spool_dirs() == spools_before, spool_dirs() - spools_before)

# Windows open in the order they were asked for, the last one in front, also when they are asked for together, as
# parallel tool calls arrive; kept windows come back in the order they had. Four: an arbitrary order would seldom
# be this one.
report = os.path.join(report_dir, "rehost-order.json")
s = Session(binary, extra_env={"ACTIONUI_MCP_TEST_REHOST_REPORT": report})
names = ["First", "Second", "Third", "Fourth"]
for number, name in enumerate(names, 1):
    s.call(number, "show", {"title": name, "kind": "text", "text": name, "keep": True})
for number in range(1, len(names) + 1):
    s.response(number, timeout=5)
s.close()
result = wait_for_file(report, 5) or {}
check("keeper shows the windows in their order", [w.get("title") for w in result.get("windows", [])] == names, result)
check("that keeper exits too", process_gone(result.get("pid", -1), 5), result.get("pid"))

# No kept window: no keeper.
report = os.path.join(report_dir, "rehost-none.json")
s = Session(binary, extra_env={"ACTIONUI_MCP_TEST_REHOST_REPORT": report})
s.call(1, "show", {"title": "Not kept", "kind": "text", "text": "gone"})
s.response(1)
s.close()
check("no keeper without kept windows", wait_for_file(report, 3) is None)

# SIGTERM with no end of input hands off as well. A kept window closed during the session is not handed off.
# Windows has no SIGTERM for a program started with pipes (Python's send_signal ends it at once).
if not WINDOWS:
    report = os.path.join(report_dir, "rehost-sigterm.json")
    s = Session(binary, extra_env={"ACTIONUI_MCP_TEST_REHOST_REPORT": report})
    s.call(1, "show", {"title": "Kept A", "kind": "text", "text": "a", "keep": True})
    s.response(1)
    s.call(2, "show", {"title": "Kept then closed", "kind": "text", "text": "b", "keep": True})
    closed = (structured(s.response(2)) or {}).get("window", "")
    s.call(3, "close_window", {"window": closed})
    s.response(3)
    s.proc.send_signal(signal.SIGTERM)
    s.proc.wait(timeout=5)
    result = wait_for_file(report, 5) or {}
    check("SIGTERM hands off kept windows", [w.get("title") for w in result.get("windows", [])] == ["Kept A"], result)
    check("keeper after SIGTERM exits", process_gone(result.get("pid", -1), 5), result.get("pid"))
else:
    print("skip SIGTERM hands off kept windows (Windows has no SIGTERM for it)")

print("%d failure(s)" % len(failures))
sys.exit(1 if failures else 0)
