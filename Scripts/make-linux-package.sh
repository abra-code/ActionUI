#!/bin/bash
#
# Scripts/make-linux-package.sh - assembles ActionUI's Linux release package, the counterpart of the Windows
# actionui-<version>-windows-<arch>.zip: the demo, the viewer and the verifier with an installer, as a folder
# and a tarball:
#
#   actionui-<version>-linux-<arch>/
#     ActionUIDemo.app/                    the demo app (Scripts/make-linux-demo-bundle.sh)
#     bin/ActionUIViewer                   shows an ActionUI JSON file in a window, stripped
#     bin/actionui-verify                  checks ActionUI JSON against the schemas, stripped
#     share/actionui/schemas/              the element schemas and the add-ons' (add-ons/<AddOn>/), where the
#                                          verifier finds them (Scripts/make-linux-verifier-package.sh)
#     LICENSE*.txt                         ActionUI's, the symbol icons', the linked packages' and the Swift
#                                          runtime's licenses (the demo app's; the viewer links the same)
#     README.txt, install.sh, uninstall.sh, package.info, linux-app-entry.py
#                                          the installer for the current user, into ~/.local/opt/actionui, with
#                                          the program links in ~/.local/bin and the demo in the app list
#                                          (Scripts/linux-package/add-installer.sh)
#   actionui-<version>-linux-<arch>.tar.gz          the folder, packed
#   actionui-<version>-linux-<arch>.tar.gz.sha256   its checksum, as sha256sum -c reads it
#
# Every program must be built with the Swift runtime linked in; they then need only the system's GTK 4,
# libadwaita and libsoup 3 (the verifier only the C and C++ libraries). Build them with
#   swift build -c release --static-swift-stdlib --package-path ActionUIAdwaita/Apps --product ActionUIAdwaitaDemo
#   swift build -c release --static-swift-stdlib --package-path Apps/ActionUIViewer \
#       --only-use-versions-from-resolved-file --manifest-cache none
#   swift build -c release --static-swift-stdlib --package-path Apps/ActionUIVerifier
# after Scripts/prepare-linux-symbols.sh (the symbol icons).
#
# Usage: Scripts/make-linux-package.sh <demo products> <viewer products> <verifier products> <output folder>
#   each products folder: where swift build put that program, such as ActionUIAdwaita/Apps/.build/release
#   output folder:        where the folder and the tarball are made; ones already there are replaced
# Exit status: 0 made, 1 a step failed, 64 bad arguments.

script_dir="$(CDPATH= cd "$(/usr/bin/dirname "$0")" && pwd)"
if [ -z "$script_dir" ]; then
    printf 'make-linux-package: could not find the folder of %s\n' "$0" >&2
    exit 1
fi
repo="$(/usr/bin/dirname "$script_dir")"

if [ "$#" -ne 4 ]; then
    printf 'usage: %s <demo products> <viewer products> <verifier products> <output folder>\n' "$0" >&2
    exit 64
fi
demo_products="$1"
viewer="$2/ActionUIViewer"
verifier_products="$3"
output="$4"

if [ ! -x "$viewer" ]; then
    printf 'make-linux-package: no viewer at %s; build Apps/ActionUIViewer on Linux first\n' "$viewer" >&2
    exit 1
fi
if [ ! -d "$output" ]; then
    printf 'make-linux-package: the output folder %s does not exist\n' "$output" >&2
    exit 1
fi
output="$(CDPATH= cd "$output" && pwd)"
if [ -z "$output" ]; then
    printf 'make-linux-package: could not open the output folder %s\n' "$4" >&2
    exit 1
fi

# The version ActionUI states (ActionUIVersion.string), and the machine.
version="$(/usr/bin/sed -n 's/.*public static let string = "\([^"]*\)".*/\1/p' "$repo/ActionUI/Core/Common/ActionUIVersion.swift")"
if [ -z "$version" ]; then
    printf 'make-linux-package: could not read the version from ActionUI/Core/Common/ActionUIVersion.swift\n' >&2
    exit 1
fi
# The version names the folder and the tarball, and the folder is removed and replaced: only letters,
# digits, dots, plus signs and hyphens, so a "/" or ".." in it cannot move what is removed.
case "$version" in
    *[!A-Za-z0-9.+-]*|.*)
        printf 'make-linux-package: the version "%s" has characters a file name must not have\n' "$version" >&2
        exit 1
        ;;
esac
arch="$(/usr/bin/uname -m)"
name="actionui-$version-linux-$arch"
package="$output/$name"
tarball="$output/$name.tar.gz"
# The verifier's own package script makes its folder here first; its bin and share go into the package.
work="$output/.$name.work"

# The viewer: the Swift runtime linked in, and the symbol icons in it (the other two scripts check their programs).
linked="$(/usr/bin/ldd "$viewer" 2>&1)"
status=$?
if [ "$status" -ne 0 ]; then
    printf 'make-linux-package: ldd could not read %s: %s\n' "$viewer" "$linked" >&2
    exit 1
fi
case "$linked" in
    *libswift*|*libdispatch*|*libFoundation*)
        printf 'make-linux-package: %s uses the Swift runtime of the toolchain that built it; build it with --static-swift-stdlib\n' "$viewer" >&2
        exit 1
        ;;
esac
if [ ! -x /usr/bin/gresource ]; then
    printf 'make-linux-package: no /usr/bin/gresource to check the symbol icons with (install libglib2.0-bin)\n' >&2
    exit 1
fi
sections="$(/usr/bin/gresource sections "$viewer" 2>&1)"
case "$sections" in
    *actionui_symbols*) ;;
    *)
        printf 'make-linux-package: %s has no symbol icons; run Scripts/prepare-linux-symbols.sh, then build it again (gresource: %s)\n' "$viewer" "$sections" >&2
        exit 1
        ;;
esac

for old in "$package" "$tarball" "$tarball.sha256" "$work"; do
    if [ -e "$old" ]; then
        /bin/rm -rf "$old"
        status=$?
        if [ "$status" -ne 0 ]; then
            printf 'make-linux-package: could not remove the old %s\n' "$old" >&2
            exit 1
        fi
    fi
done
# A step that fails after this leaves no partial folder or tarball behind.
discard_package() {
    /bin/rm -rf "$package" "$tarball" "$tarball.sha256" "$work"
    local _status=$?
    if [ "$_status" -ne 0 ]; then
        printf 'make-linux-package: could not remove the partial %s\n' "$package" >&2
    fi
}

/bin/mkdir -p "$package/bin" "$work"
status=$?
if [ "$status" -ne 0 ]; then
    printf 'make-linux-package: could not make %s and %s\n' "$package/bin" "$work" >&2
    discard_package
    exit 1
fi

# The demo app.
/bin/bash "$script_dir/make-linux-demo-bundle.sh" "$demo_products" "$package"
status=$?
if [ "$status" -ne 0 ]; then
    discard_package
    exit 1
fi

# The verifier with the schemas.
/bin/bash "$script_dir/make-linux-verifier-package.sh" "$verifier_products" "$work" > /dev/null
status=$?
if [ "$status" -ne 0 ]; then
    discard_package
    exit 1
fi
verifier_package="$work/actionui-verify-$version-linux-$arch"
if [ ! -x "$verifier_package/bin/actionui-verify" ] || [ ! -f "$verifier_package/share/actionui/schemas/View.json" ]; then
    printf 'make-linux-package: the verifier package at %s has no bin/actionui-verify or schemas\n' "$verifier_package" >&2
    discard_package
    exit 1
fi
/bin/cp "$verifier_package/bin/actionui-verify" "$package/bin/"
status=$?
if [ "$status" -eq 0 ]; then
    /bin/cp -R "$verifier_package/share" "$package/"
    status=$?
fi
if [ "$status" -ne 0 ]; then
    printf 'make-linux-package: could not copy the verifier and its schemas from %s\n' "$verifier_package" >&2
    discard_package
    exit 1
fi
/bin/rm -rf "$work"

# The viewer, stripped of symbols: the Swift toolchain's llvm-objcopy (beside swift), else the system's tools.
/bin/cp "$viewer" "$package/bin/ActionUIViewer"
status=$?
if [ "$status" -ne 0 ]; then
    printf 'make-linux-package: could not copy %s\n' "$viewer" >&2
    discard_package
    exit 1
fi
stripper=""
swift_path="$(/usr/bin/readlink -f /usr/local/bin/swift 2>/dev/null)"
for candidate in "${swift_path%/*}/llvm-objcopy" /usr/bin/llvm-objcopy /usr/bin/objcopy /usr/bin/strip; do
    if [ -x "$candidate" ]; then
        stripper="$candidate"
        break
    fi
done
if [ -n "$stripper" ]; then
    "$stripper" --strip-all "$package/bin/ActionUIViewer"
    status=$?
    if [ "$status" -ne 0 ]; then
        printf 'make-linux-package: %s could not strip %s\n' "$stripper" "$package/bin/ActionUIViewer" >&2
        discard_package
        exit 1
    fi
else
    printf 'make-linux-package: note: no llvm-objcopy, objcopy or strip found; the viewer keeps its symbols\n'
fi

# The licenses, at the top for the viewer and the verifier: the demo app's, which links the same packages and
# icons as the viewer, and ActionUI's and the Swift runtime's, which are all the verifier has.
for license in "$package"/ActionUIDemo.app/LICENSE*.txt; do
    /bin/cp "$license" "$package/"
    status=$?
    if [ "$status" -ne 0 ]; then
        printf 'make-linux-package: could not copy %s\n' "$license" >&2
        discard_package
        exit 1
    fi
done
if [ ! -f "$package/LICENSE.txt" ] || [ ! -f "$package/LICENSE-Swift.txt" ]; then
    printf 'make-linux-package: the demo app has no LICENSE.txt or LICENSE-Swift.txt to copy\n' >&2
    discard_package
    exit 1
fi

/bin/bash "$script_dir/linux-package/add-installer.sh" "$package" actionui \
    "ActionUI $version for Linux ($arch)" README-actionui.txt "$version" "$arch"
status=$?
if [ "$status" -ne 0 ]; then
    discard_package
    exit 1
fi

# Owned by root in the archive, whoever packed it, and readable by all whatever the umask was (GNU tar).
/usr/bin/tar --owner=0 --group=0 --numeric-owner --mode='u+rwX,go+rX,go-w' -czf "$tarball" -C "$output" "$name"
status=$?
if [ "$status" -ne 0 ]; then
    printf 'make-linux-package: could not pack %s\n' "$tarball" >&2
    discard_package
    exit 1
fi

# A checksum beside the tarball, in the form `sha256sum -c` reads.
digest="$(/usr/bin/sha256sum "$tarball")"
status=$?
if [ "$status" -ne 0 ]; then
    printf 'make-linux-package: could not checksum %s\n' "$tarball" >&2
    discard_package
    exit 1
fi
printf '%s  %s\n' "${digest%% *}" "$name.tar.gz" > "$tarball.sha256"
status=$?
if [ "$status" -ne 0 ]; then
    printf 'make-linux-package: could not write %s\n' "$tarball.sha256" >&2
    discard_package
    exit 1
fi

printf 'make-linux-package: made %s, %s and %s\n' "$package" "$tarball" "$tarball.sha256"
