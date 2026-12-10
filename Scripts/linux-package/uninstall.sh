#!/bin/bash
#
# uninstall.sh - takes away what install.sh installed for the current user: the desktop entries, the program
# links it recorded in installed-links.txt (only those still linking into this folder), and this folder.
# Run the copy in the installed folder: ~/.local/opt/<name>/uninstall.sh
#
# Usage: ~/.local/opt/<name>/uninstall.sh
# Exit status: 0 uninstalled, 1 a step failed, 64 bad arguments.

fail() {
    printf 'uninstall: %s\n' "$1" >&2
    exit 1
}

if [ "$#" -ne 0 ]; then
    /usr/bin/sed -n '3,8s/^# \{0,1\}//p' "$0" >&2
    exit 64
fi

here="$(CDPATH= cd "$(/usr/bin/dirname "$0")" && pwd -P)"
if [ -z "$here" ]; then
    fail "could not find the folder of $0"
fi
name="$(/usr/bin/sed -n 's/^name=//p' "$here/package.info" 2>/dev/null)"
case "$name" in
    ''|*[!a-z0-9-]*)
        fail "$here/package.info names no package: this is not an installed ActionUI package"
        ;;
esac
# install.sh writes the record into the installed copy only: an unpacked tarball has none.
if [ ! -f "$here/installed-links.txt" ]; then
    fail "$here is not an installed copy (no installed-links.txt): run the uninstall.sh of the installed folder, ~/.local/opt/$name/uninstall.sh. If this is that folder and its installed-links.txt was deleted, run ./install.sh here first: it writes the record again."
fi
case "$here" in
    /|"$HOME"|"$HOME/") fail "refusing to remove $here" ;;
esac

printf 'Uninstalling %s from %s\n' "$name" "$here"

for app in "$here"/*.app; do
    if [ ! -f "$app/Info.plist" ]; then
        continue
    fi
    if [ -x /usr/bin/python3 ]; then
        /usr/bin/python3 -I "$here/linux-app-entry.py" uninstall "$app"
        status=$?
        if [ "$status" -ne 0 ]; then
            printf '  could not take %s off the app list (linux-app-entry.py failed)\n' "${app##*/}" >&2
        else
            printf '  took %s off the app list\n' "${app##*/}"
        fi
    fi
done
if [ -x "$here/bin/actionui-mcp" ]; then
    "$here/bin/actionui-mcp" --uninstall-desktop-entry > /dev/null
    status=$?
    if [ "$status" -ne 0 ]; then
        printf '  could not remove the server desktop entry (actionui-mcp --uninstall-desktop-entry failed)\n' >&2
    else
        printf '  removed the server desktop entry\n'
    fi
fi

while IFS= read -r link; do
    if [ -z "$link" ] || [ ! -L "$link" ]; then
        continue
    fi
    target="$(/usr/bin/readlink "$link")"
    case "$target" in
        "$here"/*)
            /usr/bin/rm -f "$link"
            status=$?
            if [ "$status" -ne 0 ]; then
                printf '  could not remove the link %s\n' "$link" >&2
            else
                printf '  removed the link %s\n' "$link"
            fi
            ;;
    esac
done < "$here/installed-links.txt"

cd / || fail "could not leave $here"
/usr/bin/rm -rf "$here"
status=$?
if [ "$status" -ne 0 ]; then
    fail "could not remove $here"
fi
printf 'Uninstalled: removed %s\n' "$here"
exit 0
