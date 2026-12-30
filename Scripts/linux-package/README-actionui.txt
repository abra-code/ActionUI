ActionUI @VERSION@ for Linux (@ARCH@)

ActionUI: native GNOME interfaces (GTK 4 and libadwaita) described in JSON.
    ActionUIDemo.app/ActionUIDemo   the demo: every element, from the demo's own JSON files
    bin/ActionUIViewer              shows an ActionUI JSON file in a window: ActionUIViewer <file.json>
    bin/actionui-verify             checks ActionUI JSON against the element schemas: actionui-verify <file.json>

To install it for yourself (no root needed), run ./install.sh in this folder. It checks that the
system has the libraries the programs need, copies the folder to ~/.local/opt/actionui, links
ActionUIViewer and actionui-verify into ~/.local/bin, and adds ActionUI Demo to the desktop's app
list. Run it again to update. ~/.local/opt/actionui/uninstall.sh takes it all away again.
./install.sh --help tells the options (another folder, no links, no app list entry).

The folder also runs where it is, without installing: ./ActionUIDemo.app/ActionUIDemo

What the programs need:
- GNOME 48 or later: GTK 4.18, libadwaita 1.7 and libsoup 3, and glibc 2.41 or later (Debian 13,
  Ubuntu 25.04, Fedora 42 or later; Ubuntu 24.04 is too old). A GNOME desktop has them. Otherwise,
  on Debian and Ubuntu:  sudo apt-get update
                         sudo apt-get install libgtk-4-1 libadwaita-1-0 libsoup-3.0-0
  on Fedora:             sudo dnf install gtk4 libadwaita libsoup3
- Nothing else: the Swift runtime is linked into the programs.
- Loaded only when an element needs them; without one, that element shows a placeholder naming
  the package to install (Debian and Ubuntu names). install.sh tells whether the first two are
  missing:
      libwebkitgtk-6.0-4           web pages (WebView)
      libshumate-1.0-1             maps (Map)
      libgtk-4-media-gstreamer     video (VideoPlayer); a GNOME desktop has it
- actionui-verify needs no GTK: it also runs on a machine without a desktop.

Check the download against the .tar.gz.sha256 file published beside it:
    sha256sum -c actionui-@VERSION@-linux-@ARCH@.tar.gz.sha256

More: https://github.com/abra-code/ActionUI
