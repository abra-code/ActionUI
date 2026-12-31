---
id: visual-verification
level: 1
flavors: [claude]
---

## Visual Verification (Screenshot)

The validator catches schema errors, not clipped labels, wrapped titles or controls squeezed out of view. After validating, render the ActionUI JSON and look at the image:

- With the ActionUI MCP server connected: its `screenshot` tool (macOS, Linux and Windows).
- Otherwise ActionUIViewer: `ActionUIViewer <file.json> --screenshot out.png`, adding `--hide-window` on macOS (renders off screen: no window on the desktop, no Screen Recording permission, works with the screen locked; the Linux viewer has no such flag). Add `--screenshot-delay 5` for WebView or VideoPlayer content.

ActionUI JSON is not a picture: shown in the viewer it acts with the viewer's abilities. It can load web pages, run page scripts, read local files it names and open links. So prefer the MCP `screenshot` tool, and run ActionUIViewer only on ActionUI JSON you wrote in this session or that the user asked you to show. Do not run it on a file from a download, an archive, a web page or another tool's output unless you have read the file and the user asked you to show it.

Look for truncated or wrapping text, controls clipped at the window edge, overlaps, and empty space where an element should be. Panes the app fills at run time are empty in a preview; judge layout, not colors or tint. The viewer needs a logged-in GUI session: a run that prints nothing and never exits is usually a sandbox blocking the window server. In that case use the MCP `screenshot` tool, or ask the user before running the viewer outside the sandbox: there it has the user's full access, not the sandbox's.
