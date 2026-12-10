#!/bin/bash
#
# Scripts/linux-package/add-installer.sh - puts the installer into a Linux package folder made by
# Scripts/make-linux-package.sh or Scripts/make-linux-mcp-package.sh:
#
#   install.sh, uninstall.sh   install for the current user into ~/.local/opt/<name>, and take it away again
#   package.info               name=<name> and title=<title>, which the two scripts read
#   README.txt                 the README template given, with @VERSION@ and @ARCH@ filled in
#   linux-app-entry.py         when the package holds an app folder (*.app with Info.plist): adds it to the
#                              desktop's app list (Scripts/linux-app-entry.py)
#
# Usage: Scripts/linux-package/add-installer.sh <package folder> <name> <title> <README template> <version> <arch>
#   name:            the installed folder's name, lowercase letters, digits and hyphens (actionui, actionui-mcp)
#   README template: a file name in Scripts/linux-package (README-actionui.txt, README-mcp.txt)
# Exit status: 0 done, 1 a step failed, 64 bad arguments.

script_dir="$(CDPATH= cd "$(/usr/bin/dirname "$0")" && pwd)"
if [ -z "$script_dir" ]; then
    printf 'add-installer: could not find the folder of %s\n' "$0" >&2
    exit 1
fi
scripts="$(/usr/bin/dirname "$script_dir")"

if [ "$#" -ne 6 ]; then
    printf 'usage: %s <package folder> <name> <title> <README template> <version> <arch>\n' "$0" >&2
    exit 64
fi
package="$1"
name="$2"
title="$3"
template="$script_dir/$4"
version="$5"
arch="$6"

if [ ! -d "$package" ]; then
    printf 'add-installer: no package folder at %s\n' "$package" >&2
    exit 1
fi
case "$name" in
    ''|*[!a-z0-9-]*)
        printf 'add-installer: the name "%s" must be lowercase letters, digits and hyphens\n' "$name" >&2
        exit 64
        ;;
esac
# Filled into README.txt with sed: only the characters a version or a machine name has.
case "$version$arch" in
    *[!A-Za-z0-9._+-]*)
        printf 'add-installer: the version "%s" or the machine "%s" has unexpected characters\n' "$version" "$arch" >&2
        exit 64
        ;;
esac
if [ ! -f "$template" ]; then
    printf 'add-installer: no README template at %s\n' "$template" >&2
    exit 64
fi

for script in install.sh uninstall.sh; do
    /bin/cp "$script_dir/$script" "$package/$script"
    status=$?
    if [ "$status" -ne 0 ]; then
        printf 'add-installer: could not copy %s into %s\n' "$script" "$package" >&2
        exit 1
    fi
    /bin/chmod 0755 "$package/$script"
    status=$?
    if [ "$status" -ne 0 ]; then
        printf 'add-installer: could not make %s executable\n' "$package/$script" >&2
        exit 1
    fi
done

printf 'name=%s\ntitle=%s\n' "$name" "$title" > "$package/package.info"
status=$?
if [ "$status" -ne 0 ]; then
    printf 'add-installer: could not write %s\n' "$package/package.info" >&2
    exit 1
fi

/usr/bin/sed -e "s#@VERSION@#$version#g" -e "s#@ARCH@#$arch#g" "$template" > "$package/README.txt"
status=$?
if [ "$status" -ne 0 ]; then
    printf 'add-installer: could not write %s\n' "$package/README.txt" >&2
    exit 1
fi

apps=""
for app in "$package"/*.app; do
    if [ -f "$app/Info.plist" ]; then
        apps="yes"
    fi
done
if [ -n "$apps" ]; then
    /bin/cp "$scripts/linux-app-entry.py" "$package/linux-app-entry.py"
    status=$?
    if [ "$status" -ne 0 ]; then
        printf 'add-installer: could not copy linux-app-entry.py into %s\n' "$package" >&2
        exit 1
    fi
fi
exit 0
