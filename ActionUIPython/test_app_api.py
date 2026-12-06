#!/usr/bin/env python3
"""
Smoke tests for the ActionUIAppKitApplication Python bridge.

Exercises the app lifecycle API at the Python / C binding layer
without starting a real NSApplication run loop.  Suitable for fast
CI runs that do not require a graphical environment.
"""

import sys
import os
import _actionui
import actionui

# -------------------------------------------------------------------------
# Simple pass/fail harness
# -------------------------------------------------------------------------

_failures = []

def check(label: str, condition: bool) -> bool:
    status = "PASS" if condition else "FAIL"
    print(f"  [{status}] {label}")
    if not condition:
        _failures.append(label)
    return condition


# -------------------------------------------------------------------------
# Tests
# -------------------------------------------------------------------------

def test_module_api_surface():
    """All app_* functions must be present and callable in the C module."""
    print("\n=== _actionui: app API surface ===")

    expected = [
        "app_set_will_finish_launching",
        "app_set_did_finish_launching",
        "app_set_will_become_active",
        "app_set_did_become_active",
        "app_set_will_resign_active",
        "app_set_did_resign_active",
        "app_set_will_terminate",
        "app_set_should_terminate",
        "app_set_window_will_close",
        "app_set_window_will_present",
        "app_start_remote_server",
        "app_stop_remote_server",
        "app_remote_server_endpoint",
        "app_remote_server_token",
        "app_remote_enable_perform_action",
        "app_remote_unexport_token",
        "app_remote_mint_token",
        "app_remote_revoke_tokens",
        "app_set_name",
        "app_set_application_id",
        "app_set_icon",
        "app_set_resource_folder",
        "app_run",
        "app_terminate",
        "app_load_and_present_window",
        "app_close_window",
        "app_load_menu_bar",
        "app_run_open_panel",
        "app_run_save_panel",
        "present_modal",
        "dismiss_modal",
        "present_alert",
        "present_confirmation_dialog",
        "dismiss_dialog",
        "present_toast",
        "dismiss_toast",
    ]

    for name in expected:
        check(f"_actionui.{name} is callable",
              callable(getattr(_actionui, name, None)))


def test_lifecycle_decorator_registration(app: actionui.Application):
    """Decorator methods must store callbacks in _lifecycle_callbacks."""
    print("\n=== Application: lifecycle decorator registration ===")

    @app.will_finish_launching
    def _wfl(): pass

    @app.did_finish_launching
    def _dfl(): pass

    @app.will_become_active
    def _wba(): pass

    @app.did_become_active
    def _dba(): pass

    @app.will_resign_active
    def _wra(): pass

    @app.did_resign_active
    def _dra(): pass

    @app.will_terminate
    def _wt(): pass

    @app.should_terminate
    def _st() -> bool: return True

    @app.window_will_close
    def _wwc(window): pass

    @app.window_will_present
    def _wwp(window): pass

    for name in [
        "will_finish_launching", "did_finish_launching",
        "will_become_active",    "did_become_active",
        "will_resign_active",    "did_resign_active",
        "will_terminate",        "should_terminate",
    ]:
        check(f"'{name}' stored in _lifecycle_callbacks",
              app._lifecycle_callbacks.get(name) is not None)

    check("window_will_close handler stored",
          app._window_close_handler is not None)
    check("window_will_present handler stored",
          app._window_present_handler is not None)

    # Decorator must return the original function so @decorator usage works
    check("will_finish_launching decorator returns original function",
          _wfl.__name__ == "_wfl")
    check("should_terminate decorator returns original function",
          _st.__name__ == "_st")
    check("window_will_close decorator returns original function",
          _wwc.__name__ == "_wwc")
    check("window_will_present decorator returns original function",
          _wwp.__name__ == "_wwp")


def test_deregistration(app: actionui.Application):
    """Passing None to a setter must clear the handler without raising."""
    print("\n=== Handler deregistration ===")

    try:
        _actionui.app_set_will_finish_launching(lambda: None)
        _actionui.app_set_will_finish_launching(None)
        check("app_set_will_finish_launching(None) does not raise", True)
    except Exception as e:
        check(f"app_set_will_finish_launching(None): unexpected {type(e).__name__}: {e}", False)

    try:
        _actionui.app_set_should_terminate(lambda: True)
        _actionui.app_set_should_terminate(None)
        check("app_set_should_terminate(None) does not raise", True)
    except Exception as e:
        check(f"app_set_should_terminate(None): unexpected {type(e).__name__}: {e}", False)

    try:
        _actionui.app_set_window_will_close(lambda uuid: None)
        _actionui.app_set_window_will_close(None)
        check("app_set_window_will_close(None) does not raise", True)
    except Exception as e:
        check(f"app_set_window_will_close(None): unexpected {type(e).__name__}: {e}", False)


def test_type_checking(app: actionui.Application):
    """Passing a non-callable must raise TypeError, not crash."""
    print("\n=== Setter type checking (non-callable must raise TypeError) ===")

    for func_name, setter in [
        ("app_set_will_finish_launching", _actionui.app_set_will_finish_launching),
        ("app_set_should_terminate",      _actionui.app_set_should_terminate),
        ("app_set_window_will_close",     _actionui.app_set_window_will_close),
    ]:
        raised = False
        try:
            setter(42)   # integer is not callable
        except TypeError:
            raised = True
        except Exception as e:
            pass  # also acceptable — at least it didn't crash
        check(f"{func_name}(42) raises TypeError", raised)

    _actionui.app_set_application_id("com.example.TestApp")
    check("app_set_application_id accepts a string", True)
    raised = False
    try:
        _actionui.app_set_application_id(42)
    except TypeError:
        raised = True
    check("app_set_application_id(42) raises TypeError", raised)


def test_url_conversion():
    """load_and_present_window converts paths to file:// URLs and passes bare names through."""
    print("\n=== URL conversion logic ===")

    # The conversion Application.load_and_present_window uses
    convert = actionui._window_url

    # On Windows a path with no drive gets the current drive, so the paths there name one.
    if sys.platform == "win32":
        absolute, absolute_url = "C:\\tmp\\ui.json", "file:///C:/tmp/ui.json"
        special, special_url = "C:\\tmp\\a b#c?d%41.json", "file:///C:/tmp/a%20b%23c%3Fd%2541.json"
    else:
        absolute, absolute_url = "/tmp/ui.json", "file:///tmp/ui.json"
        special, special_url = "/tmp/a b#c?d%41.json", "file:///tmp/a%20b%23c%3Fd%2541.json"

    check("bare /abs/path → file:///abs/path",
          convert(absolute) == absolute_url)

    # A name that is a file in the current folder is that file; any other name is passed on for the
    # app layer to look up among the app's resources.
    import tempfile
    previous = os.getcwd()
    folder = tempfile.mkdtemp(prefix="aui")
    try:
        os.chdir(folder)
        with open("ui.json", "w") as here:
            here.write("{}")
        check("a name of a file in the current folder -> file:// + abspath",
              convert("ui.json") == actionui._file_url(os.path.join(os.getcwd(), "ui.json")))
        check("a name with no such file in the current folder is passed through",
              convert("Root.json") == "Root.json")
        check("a relative path with no such file is passed through",
              convert(os.path.join("windows", "Root.json")) == os.path.join("windows", "Root.json"))
    finally:
        os.chdir(previous)
        import shutil
        shutil.rmtree(folder, ignore_errors=True)

    check("file:// URL unchanged",
          convert("file:///tmp/ui.json") == "file:///tmp/ui.json")

    check("http:// URL unchanged",
          convert("http://example.com/ui.json") == "http://example.com/ui.json")

    check("https:// URL unchanged",
          convert("https://example.com/ui.json") == "https://example.com/ui.json")

    # Joined as text, "#" and "?" ended the path and "%41" was decoded, so another file loaded.
    check("'#', '?', '%' and a space in a file name are percent-encoded",
          convert(special) == special_url)


def test_menu_bar_api(app: actionui.Application):
    """Menu bar API must exist and accept valid/invalid inputs without crashing."""
    print("\n=== Menu bar API ===")

    check("Application has load_menu_bar method",
          hasattr(app, "load_menu_bar"))

    # No-arg call (installs default menu bar)
    try:
        app.load_menu_bar()
        check("load_menu_bar() with no args does not raise", True)
    except Exception as e:
        check(f"load_menu_bar() raised {type(e).__name__}: {e}", False)

    # None arg
    try:
        app.load_menu_bar(None)
        check("load_menu_bar(None) does not raise", True)
    except Exception as e:
        check(f"load_menu_bar(None) raised {type(e).__name__}: {e}", False)

    # Valid CommandMenu JSON
    import json
    valid_json = json.dumps([{
        "type": "CommandMenu",
        "id": 900,
        "properties": {"name": "Test"},
        "children": [{
            "type": "Button",
            "id": 901,
            "properties": {"title": "Item", "actionID": "test.item"}
        }]
    }])
    try:
        app.load_menu_bar(valid_json)
        check("load_menu_bar(valid CommandMenu JSON) does not raise", True)
    except Exception as e:
        check(f"load_menu_bar(valid JSON) raised {type(e).__name__}: {e}", False)

    # Valid CommandGroup JSON
    group_json = json.dumps([{
        "type": "CommandGroup",
        "id": 910,
        "properties": {"placement": "after", "placementTarget": "help"},
        "children": [{
            "type": "Divider",
            "id": 911
        }]
    }])
    try:
        app.load_menu_bar(group_json)
        check("load_menu_bar(valid CommandGroup JSON) does not raise", True)
    except Exception as e:
        check(f"load_menu_bar(CommandGroup JSON) raised {type(e).__name__}: {e}", False)

    # Invalid JSON — must not crash
    try:
        app.load_menu_bar("not valid json")
        check("load_menu_bar(invalid JSON string) does not crash", True)
    except Exception as e:
        check(f"load_menu_bar(invalid JSON) raised {type(e).__name__}: {e}", False)

    # Empty array — valid, adds nothing
    try:
        app.load_menu_bar("[]")
        check("load_menu_bar('[]') does not raise", True)
    except Exception as e:
        check(f"load_menu_bar('[]') raised {type(e).__name__}: {e}", False)

    # C-level: non-array JSON object — logged as error, no crash
    try:
        _actionui.app_load_menu_bar('{"type":"CommandMenu"}')
        check("app_load_menu_bar(non-array JSON) does not crash", True)
    except Exception as e:
        check(f"C-level non-array JSON raised {type(e).__name__}: {e}", False)


def test_file_panel_api(app: actionui.Application):
    """File panel API must exist on Application and at the C level."""
    print("\n=== File panel API ===")

    check("Application has open_panel method",
          hasattr(app, "open_panel"))
    check("Application has save_panel method",
          hasattr(app, "save_panel"))

    check("_actionui.app_run_open_panel is callable",
          callable(getattr(_actionui, "app_run_open_panel", None)))
    check("_actionui.app_run_save_panel is callable",
          callable(getattr(_actionui, "app_run_save_panel", None)))


def test_singleton_enforcement():
    """A second Application() in the same process must raise RuntimeError."""
    print("\n=== Application singleton enforcement ===")

    raised = False
    try:
        _ = actionui.Application()
    except RuntimeError:
        raised = True

    check("Second Application() raises RuntimeError", raised)


def test_windows_dict(app: actionui.Application):
    """_windows must start empty; close_window with unknown UUID must not crash."""
    print("\n=== Window registry and control ===")

    check("_windows dict starts empty", len(app._windows) == 0)

    # close_window with an unknown UUID should not raise — the async dispatch
    # reaches the C layer where windows[uuid] is nil and .close() is skipped.
    try:
        app.close_window("00000000-0000-0000-0000-000000000000")
        check("close_window(unknown UUID) does not raise", True)
    except Exception as e:
        check(f"close_window: unexpected {type(e).__name__}: {e}", False)

    # Note: app.terminate() is intentionally NOT tested here.
    # NSApplication.terminate(nil) is a process-level operation that exits
    # the process even without a running run loop.  It is covered in full
    # by test_app_lifecycle.py alongside the should_terminate callback.


# -------------------------------------------------------------------------
# Main
# -------------------------------------------------------------------------

_REMOTE_PROBE = r"""
import json, os, socket, sys
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.settimeout(0.7)
try:
    s.connect(os.environ["ACTIONUI_REMOTE_ENDPOINT"])
except OSError:
    print("connect-failed"); sys.exit(0)
params = {}
token = os.environ.get("ACTIONUI_REMOTE_TOKEN")
if token:
    params["token"] = token
s.sendall(json.dumps({"jsonrpc": "2.0", "id": 1, "method": "actionui.hello",
                      "params": params}).encode("utf-8") + b"\n")
buffer = b""
closed = False
try:
    while b"\n" not in buffer:
        chunk = s.recv(65536)
        if not chunk:
            closed = True
            break
        buffer += chunk
except socket.timeout:
    pass
except OSError:
    # A reset is the host hanging up, not silence. socket.timeout is caught first because it is
    # a subclass of OSError on this Python and would otherwise be misreported as a hang-up.
    closed = True
if b"\n" not in buffer:
    # "closed" and "no-reply" are different failures and must not collapse into one: a host that
    # hung up on an authenticated request without answering would otherwise be indistinguishable
    # from one that accepted it and left it on a main thread nobody is servicing.
    print("closed" if closed else "no-reply"); sys.exit(0)
reply = json.loads(buffer.split(b"\n")[0].decode("utf-8"))
print(str(reply["error"]["code"]) if "error" in reply else "result")
"""


def _remote_probe(env):
    """One request over the bridge from a separate process, with *env* as its whole environment.

    Returns the error code as a string, "result", "closed" when the host hung up without
    answering, or "no-reply" when nothing came back in time.
    A child rather than an in-process socket, because the environment a child is given is the
    thing under test.
    """
    import subprocess
    import sys
    completed = subprocess.run([sys.executable, "-c", _REMOTE_PROBE], env=env,
                               capture_output=True, text=True, timeout=30)
    return completed.stdout.strip()


def test_remote_server(app: actionui.Application):
    """Start and stop the remote bridge for real: the socket is created, exported and removed.

    This runs the whole chain (Python wrapper, C binding, Swift entry point,
    ActionUIRemoteServer) without a run loop, which is fine because only request handling
    needs the main queue to be serviced. Answering requests is covered by ActionUIRemoteTests.

    Authentication is the exception and is exercised here: the server refuses an unauthenticated
    request on the connection queue, deliberately, so that refusing one cannot itself be a way to
    stall the UI. That is what makes the token checks below possible with no run loop running.
    """
    print("\n=== Remote bridge ===")

    check("endpoint is None before starting", app.remote_server_endpoint is None)

    endpoint = app.start_remote_server()
    check("start_remote_server returns a path", isinstance(endpoint, str) and endpoint != "")
    check("the socket file exists", os.path.exists(endpoint))
    check("the path fits in sun_path", len(endpoint.encode("utf-8")) <= 103)
    check("remote_server_endpoint reports it", app.remote_server_endpoint == endpoint)
    check("the endpoint is exported to child processes",
          os.environ.get(actionui.REMOTE_ENDPOINT_ENV) == endpoint)

    token = app.remote_server_token
    check("remote_server_token reports a token", isinstance(token, str) and token != "")
    try:
        app.enable_remote_perform_action()
        check("enable_remote_perform_action succeeds while the server runs", True)
    except RuntimeError:
        check("enable_remote_perform_action succeeds while the server runs", False)
    check("the token is exported to child processes",
          os.environ.get(actionui.REMOTE_TOKEN_ENV) == token)
    # The framework's setenv is invisible to os.environ, so the mirror above is what makes the
    # documented env={**os.environ} spawn work at all. Prove it end to end with a real child,
    # passing env explicitly: inheriting it would give the child the real environment, token and
    # all, and the check would pass over exactly the bug it is here for.
    #
    # A request that passes the gate hops to the main thread, which nothing is servicing here,
    # so "no reply" is what acceptance looks like. The refusals are checked first: they prove
    # replies do come back, and promptly, which is what makes the silence mean something.
    without_token = dict(os.environ)
    without_token.pop(actionui.REMOTE_TOKEN_ENV, None)
    check("a child with no token is refused with 1006", _remote_probe(without_token) == "1006")
    check("a child with the wrong token is refused with 1006",
          _remote_probe({**os.environ, actionui.REMOTE_TOKEN_ENV: "not-the-token"}) == "1006")
    check("a child that inherits the environment passes the token gate",
          _remote_probe(dict(os.environ)) == "no-reply")

    # One token per child: minted, used, revoked; and the start-up token kept out of the
    # environment, so only a child handed a token gets in.
    minted = app.mint_remote_token("job-1")
    check("mint_remote_token returns a new token", isinstance(minted, str) and minted not in ("", token))
    check("a child with a minted token passes the token gate",
          _remote_probe({**without_token, actionui.REMOTE_TOKEN_ENV: minted}) == "no-reply")
    app.revoke_remote_tokens("job-1")
    check("a revoked token is refused with 1006",
          _remote_probe({**without_token, actionui.REMOTE_TOKEN_ENV: minted}) == "1006")
    try:
        app.mint_remote_token("")
        check("an empty label raises RuntimeError", False)
    except RuntimeError:
        check("an empty label raises RuntimeError", True)
    check("unexport_remote_token removes the token from the environment", app.unexport_remote_token())
    check("os.environ no longer carries it", actionui.REMOTE_TOKEN_ENV not in os.environ)
    check("a child that inherits the environment now has no token",
          _remote_probe(dict(os.environ)) == "1006")
    check("the start-up token itself stays valid",
          _remote_probe({**os.environ, actionui.REMOTE_TOKEN_ENV: token}) == "no-reply")
    check("a second unexport finds nothing to remove", not app.unexport_remote_token())

    try:
        app.start_remote_server()
        check("starting twice raises RuntimeError", False)
    except RuntimeError:
        check("starting twice raises RuntimeError", True)

    app.stop_remote_server()
    check("the socket file is removed", not os.path.exists(endpoint))
    check("endpoint is None after stopping", app.remote_server_endpoint is None)
    check("the environment variable is unset",
          actionui.REMOTE_ENDPOINT_ENV not in os.environ)
    check("remote_server_token is None after stopping", app.remote_server_token is None)
    try:
        app.enable_remote_perform_action()
        check("enable_remote_perform_action raises when no server runs", False)
    except RuntimeError:
        check("enable_remote_perform_action raises when no server runs", True)
    check("the token variable is unset", actionui.REMOTE_TOKEN_ENV not in os.environ)
    try:
        app.mint_remote_token("job-2")
        check("mint_remote_token raises when no server runs", False)
    except RuntimeError:
        check("mint_remote_token raises when no server runs", True)

    try:
        app.stop_remote_server()
        check("stopping twice does not raise", True)
    except Exception as e:
        check(f"stopping twice raised {type(e).__name__}: {e}", False)

    # Starting from a worker thread, which is the shape the feature is for: the UI thread is
    # inside app.run() and the app's own logic is elsewhere. Two ways this used to hang - the
    # binding holding the GIL while the server logged back through it, and the shim waiting on
    # the main queue while nothing serviced it - so the check is a join with a timeout rather
    # than a plain call, or a regression would hang the whole suite.
    import threading
    worker_result = {}

    def start_and_stop_from_a_thread():
        worker_result["endpoint"] = app.start_remote_server()
        app.stop_remote_server()
        worker_result["done"] = True

    worker = threading.Thread(target=start_and_stop_from_a_thread, daemon=True)
    worker.start()
    worker.join(timeout=20)
    check("start from a worker thread returns", worker_result.get("done") is True)
    check("it bound a socket", isinstance(worker_result.get("endpoint"), str))

    # A path of the caller's choosing.
    import shutil
    import tempfile
    directory = tempfile.mkdtemp(prefix="aui")
    try:
        chosen = os.path.join(directory, "s")
        check("a chosen path is honored", app.start_remote_server(chosen) == chosen)
        check("the chosen socket exists", os.path.exists(chosen))
        app.stop_remote_server()
    finally:
        shutil.rmtree(directory, ignore_errors=True)


# The same probe over a named pipe, for Windows: the pipe opened as a file, its read in a thread so the
# wait can end after 0.7 s, and os._exit so the reader left waiting does not hold the exit.
_REMOTE_PROBE_WINDOWS = r"""
import json, os, sys, threading
try:
    pipe = open(os.environ["ACTIONUI_REMOTE_ENDPOINT"], "r+b", buffering=0)
except FileNotFoundError:
    print("connect-failed"); sys.stdout.flush(); os._exit(0)
except OSError as error:
    # Not "no such pipe": every instance busy (ERROR_PIPE_BUSY), or refused.
    print("open-failed %s" % error.errno); sys.stdout.flush(); os._exit(0)
params = {}
token = os.environ.get("ACTIONUI_REMOTE_TOKEN")
if token:
    params["token"] = token
pipe.write(json.dumps({"jsonrpc": "2.0", "id": 1, "method": "actionui.hello",
                       "params": params}).encode("utf-8") + b"\n")
result = {}
def read():
    buffer = b""
    try:
        while b"\n" not in buffer:
            chunk = pipe.read(65536)
            if not chunk:
                result["closed"] = True
                return
            buffer += chunk
    except OSError:
        result["closed"] = True
        return
    result["line"] = buffer.split(b"\n")[0]
reader = threading.Thread(target=read, daemon=True)
reader.start()
reader.join(0.7)
if "line" in result:
    reply = json.loads(result["line"].decode("utf-8"))
    print(str(reply["error"]["code"]) if "error" in reply else "result")
else:
    print("closed" if result.get("closed") else "no-reply")
sys.stdout.flush()
os._exit(0)
"""


def _remote_probe_windows(env):
    """_remote_probe over the named pipe."""
    import subprocess
    import sys
    completed = subprocess.run([sys.executable, "-c", _REMOTE_PROBE_WINDOWS], env=env,
                               capture_output=True, text=True, timeout=30)
    return completed.stdout.strip()


def test_remote_server_windows(app: actionui.Application):
    """The remote bridge on Windows: a named pipe, and nothing exported (PROTOCOL.md section 12). A
    child gets the endpoint and a token of its own from the host, so every probe is given both."""
    print("\n=== Remote bridge (named pipe) ===")

    endpoint_before = os.environ.get(actionui.REMOTE_ENDPOINT_ENV)
    token_before = os.environ.get(actionui.REMOTE_TOKEN_ENV)
    check("endpoint is None before starting", app.remote_server_endpoint is None)

    endpoint = app.start_remote_server()
    check("start_remote_server returns a pipe name", isinstance(endpoint, str)
          and endpoint.lower().startswith("\\\\.\\pipe\\actionui-"))
    check("remote_server_endpoint reports it", app.remote_server_endpoint == endpoint)
    check("the endpoint is not exported", os.environ.get(actionui.REMOTE_ENDPOINT_ENV) == endpoint_before)
    token = app.remote_server_token
    check("remote_server_token reports a token", isinstance(token, str) and token != "")
    check("the token is not exported", os.environ.get(actionui.REMOTE_TOKEN_ENV) == token_before)
    try:
        app.enable_remote_perform_action()
        check("enable_remote_perform_action succeeds while the server runs", True)
    except RuntimeError:
        check("enable_remote_perform_action succeeds while the server runs", False)

    # A request that passes the gate hops to the main thread, which nothing is servicing here, so
    # "no reply" is what acceptance looks like; the refusals first prove that replies do come back.
    child = {**os.environ, actionui.REMOTE_ENDPOINT_ENV: endpoint}
    child.pop(actionui.REMOTE_TOKEN_ENV, None)
    check("a child with no token is refused with 1006", _remote_probe_windows(child) == "1006")
    check("a child with the wrong token is refused with 1006",
          _remote_probe_windows({**child, actionui.REMOTE_TOKEN_ENV: "not-the-token"}) == "1006")
    check("a child given the host's token passes the token gate",
          _remote_probe_windows({**child, actionui.REMOTE_TOKEN_ENV: token}) == "no-reply")
    minted = app.mint_remote_token("job-1")
    check("mint_remote_token returns a new token", isinstance(minted, str) and minted not in ("", token))
    check("a child given a minted token passes the token gate",
          _remote_probe_windows({**child, actionui.REMOTE_TOKEN_ENV: minted}) == "no-reply")
    app.revoke_remote_tokens("job-1")
    check("a revoked token is refused with 1006",
          _remote_probe_windows({**child, actionui.REMOTE_TOKEN_ENV: minted}) == "1006")
    check("unexport_remote_token finds nothing to remove", not app.unexport_remote_token())

    try:
        app.start_remote_server()
        check("starting twice raises RuntimeError", False)
    except RuntimeError:
        check("starting twice raises RuntimeError", True)

    app.stop_remote_server()
    check("endpoint is None after stopping", app.remote_server_endpoint is None)
    check("remote_server_token is None after stopping", app.remote_server_token is None)
    check("the environment is as before", os.environ.get(actionui.REMOTE_ENDPOINT_ENV) == endpoint_before
          and os.environ.get(actionui.REMOTE_TOKEN_ENV) == token_before)
    try:
        app.mint_remote_token("job-2")
        check("mint_remote_token raises when no server runs", False)
    except RuntimeError:
        check("mint_remote_token raises when no server runs", True)
    try:
        app.stop_remote_server()
        check("stopping twice does not raise", True)
    except Exception as e:
        check(f"stopping twice raised {type(e).__name__}: {e}", False)

    import threading
    worker_result = {}

    def start_and_stop_from_a_thread():
        worker_result["endpoint"] = app.start_remote_server()
        app.stop_remote_server()
        worker_result["done"] = True

    worker = threading.Thread(target=start_and_stop_from_a_thread, daemon=True)
    worker.start()
    worker.join(timeout=20)
    check("start from a worker thread returns", worker_result.get("done") is True)
    check("it made a pipe", isinstance(worker_result.get("endpoint"), str))

    chosen = "\\\\.\\pipe\\aui-%d-chosen" % os.getpid()
    check("a chosen pipe name is honored", app.start_remote_server(chosen) == chosen)
    app.stop_remote_server()
    # Checked on this pipe, which never had a client: an accepted request above still holds its
    # connection's instance (and so the name) until its main-thread wait times out (10 s).
    check("the pipe is gone", _remote_probe_windows({**child, actionui.REMOTE_ENDPOINT_ENV: chosen,
                                                     actionui.REMOTE_TOKEN_ENV: token}) == "connect-failed")
    try:
        app.start_remote_server("C:\\Temp\\a.sock")
        check("a file path is refused on Windows", False)
        app.stop_remote_server()
    except RuntimeError:
        check("a file path is refused on Windows", True)


def test_default_logger_prints_warnings_and_errors_only(app):
    print("\n--- default logger ---")
    import contextlib
    import io
    printed = io.StringIO()
    with contextlib.redirect_stdout(printed):
        for level in actionui.LogLevel:
            app.logger._log_callback(f"message at {level.name}", int(level))
    text = printed.getvalue()
    check("an error is printed", "message at ERROR" in text)
    check("a warning is printed", "message at WARNING" in text)
    check("info, debug and verbose are not printed",
          not any(f"message at {name}" in text for name in ("INFO", "DEBUG", "VERBOSE")))
    received = []
    app.logger.set_callback(lambda message, level: received.append(level))
    try:
        for level in actionui.LogLevel:
            app.logger._log_callback("message", int(level))
    finally:
        app.logger.set_callback(None)
    check("a callback receives every level", received == list(actionui.LogLevel))


# -------------------------------------------------------------------------


def main():
    print("ActionUI App API Smoke Tests")
    print("=" * 50)
    print("(No NSApplication run loop — tests the Python/C binding layer only)")

    # Create the single Application instance used by all tests.
    app = actionui.Application()

    test_module_api_surface()
    test_lifecycle_decorator_registration(app)
    test_deregistration(app)
    test_type_checking(app)
    test_url_conversion()
    test_menu_bar_api(app)
    test_file_panel_api(app)
    test_singleton_enforcement()   # expects RuntimeError from a second instance
    test_windows_dict(app)
    if sys.platform == "win32":
        test_remote_server_windows(app)
    else:
        test_remote_server(app)
    test_default_logger_prints_warnings_and_errors_only(app)

    print()
    print("=" * 50)
    if _failures:
        print(f"FAILED — {len(_failures)} assertion(s):")
        for f in _failures:
            print(f"  - {f}")
        sys.exit(1)
    else:
        print(f"All {sum(1 for line in open(__file__) if 'check(' in line)} checks PASSED.")


if __name__ == "__main__":
    main()
