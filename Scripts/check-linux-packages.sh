#!/bin/bash
#
# Scripts/check-linux-packages.sh - checks Linux release tarballs as a user gets them: each is unpacked into a
# scratch folder and installed with its own install.sh into a scratch home (HOME, XDG_DATA_HOME), its programs are
# run through the links in ~/.local/bin, it is installed again (an update), and uninstalled with the installed
# uninstall.sh, which must leave no folder and no link behind.
#
#   actionui-<version>-linux-<arch>.tar.gz   actionui-verify checks the demo apps' documents with the shipped
#                                            schemas, ActionUIViewer starts (its usage), the demo app's folder is
#                                            in place
#   actionui-mcp-<version>-linux-<arch>.tar.gz   actionui-mcp --version names the version
#
# install.sh checks the programs' libraries with ldd, so a program that would not start fails here too. No
# display is needed: no window opens. Desktop entries are written into the scratch home when python3 is there.
#
# Usage: Scripts/check-linux-packages.sh <tarball>...
# Exit status: 0 every package passed, 1 one failed, 64 bad arguments.

script_dir="$(CDPATH= cd "$(/usr/bin/dirname "$0")" && pwd)"
if [ -z "$script_dir" ]; then
    printf 'check-linux-packages: could not find the folder of %s\n' "$0" >&2
    exit 1
fi
repo="$(/usr/bin/dirname "$script_dir")"

if [ "$#" -eq 0 ]; then
    printf 'usage: %s <tarball>...\n' "$0" >&2
    exit 64
fi

failures=0
fail() {
    printf 'check-linux-packages: FAILED: %s\n' "$1" >&2
    failures=$((failures + 1))
}

check_package() {
    local _tarball="$1"
    local _file="${_tarball##*/}"
    local _name="${_file%.tar.gz}"
    local _kind
    case "$_name" in
        actionui-mcp-*) _kind="actionui-mcp" ;;
        actionui-verify-*) printf 'check-linux-packages: %s is not a release package, skipped\n' "$_file"; return 0 ;;
        actionui-*) _kind="actionui" ;;
        *) fail "$_file: not an ActionUI package name"; return 0 ;;
    esac
    printf '== %s\n' "$_file"

    local _scratch
    _scratch="$(/usr/bin/mktemp -d)"
    local _status=$?
    if [ "$_status" -ne 0 ] || [ -z "$_scratch" ]; then
        fail "$_file: could not make a scratch folder"
        return 0
    fi
    local _home="$_scratch/home"
    /usr/bin/mkdir -p "$_home" "$_scratch/unpacked"
    /usr/bin/tar -xzf "$_tarball" -C "$_scratch/unpacked"
    _status=$?
    if [ "$_status" -ne 0 ]; then
        fail "$_file: could not unpack it"
        /usr/bin/rm -rf "$_scratch"
        return 0
    fi
    local _package="$_scratch/unpacked/$_name"
    local _file_name
    for _file_name in README.txt install.sh uninstall.sh package.info LICENSE.txt LICENSE-Swift.txt; do
        if [ ! -f "$_package/$_file_name" ]; then
            fail "$_file: no $_file_name in the package"
        fi
    done

    # The user's environment, in the scratch home: XDG_DATA_HOME and PATH as a login would set them.
    local _bin="$_home/.local/bin"
    local _dest="$_home/.local/opt/$_kind"
    local _env="HOME=$_home XDG_DATA_HOME=$_home/.local/share PATH=$_bin:/usr/local/bin:/usr/bin:/bin"

    /usr/bin/env -i $_env /bin/bash "$_package/install.sh"
    _status=$?
    if [ "$_status" -ne 0 ]; then
        fail "$_file: install.sh failed (status $_status)"
        /usr/bin/rm -rf "$_scratch"
        return 0
    fi
    if [ ! -f "$_dest/installed-links.txt" ] || [ ! -x "$_dest/uninstall.sh" ]; then
        fail "$_file: $_dest has no installed-links.txt or uninstall.sh"
    fi

    local _output
    if [ "$_kind" = "actionui" ]; then
        if [ ! -x "$_dest/ActionUIDemo.app/ActionUIDemo" ]; then
            fail "$_file: no ActionUIDemo.app/ActionUIDemo in $_dest"
        fi
        # The verifier through its link: it finds the schemas beside its real folder, and with --schemas reads only
        # those (without it, it would also read add-on schemas from an ActionUI checkout it was built from).
        _output="$(/usr/bin/env -i $_env "$_bin/actionui-verify" "$repo/ActionUISwiftTestApp/Resources/" "$repo/Add-ons/ActionUIAddOnTestApp/Resources/" 2>&1)"
        _status=$?
        if [ "$_status" -ne 0 ]; then
            printf '%s\n' "$_output" | /usr/bin/grep -v '^\[OK\]' >&2
            fail "$_file: actionui-verify through its link failed on the demo documents (status $_status)"
        fi
        _output="$(/usr/bin/env -i $_env "$_bin/actionui-verify" --schemas "$_dest/share/actionui/schemas" "$repo/ActionUISwiftTestApp/Resources/" "$repo/Add-ons/ActionUIAddOnTestApp/Resources/" 2>&1)"
        _status=$?
        if [ "$_status" -ne 0 ]; then
            printf '%s\n' "$_output" | /usr/bin/grep -v '^\[OK\]' >&2
            fail "$_file: actionui-verify with only the shipped schemas failed on the demo documents (status $_status)"
        fi
        # The viewer starts (its libraries load) and answers an unknown option with its usage.
        _output="$(/usr/bin/env -i $_env "$_bin/ActionUIViewer" --not-an-option 2>&1)"
        _status=$?
        case "$_output" in
            *"usage: ActionUIViewer"*) ;;
            *) fail "$_file: ActionUIViewer through its link did not answer with its usage (status $_status): $_output" ;;
        esac
    else
        _output="$(/usr/bin/env -i $_env "$_bin/actionui-mcp" --version 2>&1)"
        _status=$?
        case "$_output" in
            "actionui-mcp "[0-9]*) ;;
            *) fail "$_file: actionui-mcp --version through its link said: $_output (status $_status)" ;;
        esac
    fi

    # Again, as an update over the installation.
    /usr/bin/env -i $_env /bin/bash "$_package/install.sh" > /dev/null
    _status=$?
    if [ "$_status" -ne 0 ]; then
        fail "$_file: install.sh over an installation failed (status $_status)"
    fi

    local _links
    _links="$(/usr/bin/cat "$_dest/installed-links.txt" 2>/dev/null)"
    /usr/bin/env -i $_env /bin/bash "$_dest/uninstall.sh"
    _status=$?
    if [ "$_status" -ne 0 ]; then
        fail "$_file: uninstall.sh failed (status $_status)"
    fi
    if [ -e "$_dest" ]; then
        fail "$_file: uninstall.sh left $_dest"
    fi
    local _link
    for _link in $_links; do
        if [ -L "$_link" ] || [ -e "$_link" ]; then
            fail "$_file: uninstall.sh left the link $_link"
        fi
    done
    local _entries
    _entries="$(/usr/bin/find "$_home/.local/share/applications" -name '*.desktop' 2>/dev/null)"
    if [ -n "$_entries" ]; then
        fail "$_file: uninstall.sh left desktop entries: $_entries"
    fi

    /usr/bin/rm -rf "$_scratch"
    return 0
}

for tarball in "$@"; do
    if [ ! -f "$tarball" ]; then
        fail "no tarball at $tarball"
        continue
    fi
    check_package "$tarball"
done

if [ "$failures" -ne 0 ]; then
    printf 'check-linux-packages: %s check(s) failed\n' "$failures" >&2
    exit 1
fi
printf 'check-linux-packages: every package installed, ran and uninstalled\n'
exit 0
