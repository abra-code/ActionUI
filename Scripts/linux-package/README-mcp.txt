ActionUI MCP server @VERSION@ for Linux (@ARCH@)

The ActionUI MCP server: an MCP client (Claude Code, Codex, opencode, ...) starts bin/actionui-mcp,
which shows native GNOME windows and dialogs for it.

To install it for yourself (no root needed), run ./install.sh in this folder. It checks that the
system has the libraries the server needs, copies the folder to ~/.local/opt/actionui-mcp, links
actionui-mcp into ~/.local/bin, and writes the desktop entry that gives the server's windows the
ActionUI icon (actionui-mcp --install-desktop-entry). Run it again to update.
~/.local/opt/actionui-mcp/uninstall.sh takes it all away again. ./install.sh --help tells the
options (another folder, no link, no desktop entry).

A version from before there was an installer was unpacked by hand into a folder of its own, such as
~/.local/opt/actionui-mcp-0.6.1-linux-x86_64. It stays there, and a client set up with its path
still starts it. Give the client the new path below, then delete the old folder.

Then add the server to the client by its full path, with no arguments; for Claude Code:
    claude mcp add --scope user actionui -- ~/.local/opt/actionui-mcp/bin/actionui-mcp
Other clients: "Configure a client" in
https://github.com/abra-code/ActionUI/blob/main/Apps/ActionUIMCP/README.md

The folder also runs where it is, without installing: give the client the path of bin/actionui-mcp
in this folder, and run bin/actionui-mcp --install-desktop-entry for the icon.

What the server needs:
- GNOME 48 or later: GTK 4.18, libadwaita 1.7 and libsoup 3, and glibc 2.41 or later (Debian 13,
  Ubuntu 25.04, Fedora 42 or later; Ubuntu 24.04 is too old). A GNOME desktop has them. Otherwise,
  on Debian and Ubuntu:  sudo apt-get update
                         sudo apt-get install libgtk-4-1 libadwaita-1-0 libsoup-3.0-0
  on Fedora:             sudo dnf install gtk4 libadwaita libsoup3
- Nothing else: the Swift runtime is linked into the server.
- Loaded only when a window needs them; without one, that element shows a placeholder naming the
  package to install. install.sh tells which are missing:
      web pages and PDF files:     libwebkitgtk-6.0-4 (Debian, Ubuntu), webkitgtk6.0 (Fedora)
      maps:                        libshumate-1.0-1 (Debian, Ubuntu), libshumate (Fedora)
- Optional: Sushi, the GNOME program that shows a file when you press Space in Files, for the
  "Preview" button of a file that the server cannot draw, such as a font; with LibreOffice also for
  Office and RTF documents. The package is gnome-sushi (Debian, Ubuntu) or sushi (Fedora).
- On Debian and Ubuntu, run sudo apt-get update before you install a package. With an old list of
  packages, apt-get install can fail with "404 Not Found".
- Without a graphical session (over SSH) the server still starts: validate_ui, actionui_docs and
  the resources work; the tools that show a window say there is no graphical session.

Check the download against the .tar.gz.sha256 file published beside it:
    sha256sum -c actionui-mcp-@VERSION@-linux-@ARCH@.tar.gz.sha256
