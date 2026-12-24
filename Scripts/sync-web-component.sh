#!/bin/bash
# Copies the web version of a component from its own repository into the ActionUI add-on that uses it, or checks that the
# copies are current. The components are standalone packages under the Apache License 2.0, which stays the license of the
# copies: the LICENSE of the repository is copied beside them. They are copied rather than depended on, so that a page
# needs no package manager and no import map.
#
# Usage: Scripts/sync-web-component.sh [--check] COMPONENT [REPOSITORY_DIR]
#   COMPONENT       diffview (github.com/abra-code/DiffView) or chatview (github.com/abra-code/ChatView)
#   REPOSITORY_DIR  the checkout; default: the repository beside this one
#   --check         compare only; exit 1 and name the stale files when a copy differs
# The copies differ from the originals only in a first line that names this script. ChatView imports RichText and DiffView
# in two files, which are not copied: ActionUI has its own, for the copies it has already. Change a file in its repository, then
# run this script; never edit the copies.

script_dir="$(cd "$(/usr/bin/dirname "$0")" && pwd)"
if [ -z "$script_dir" ]; then
    printf 'error: cannot find the folder of %s\n' "$0" >&2
    exit 2
fi
repo="$(/usr/bin/dirname "$script_dir")"

check=0
component=""
checkout=""
own="" # files that ActionUI has its own version of
for argument in "$@"; do
    case "$argument" in
        --check) check=1 ;;
        -h|--help)
            /usr/bin/sed -n '2,14p' "$0"
            exit 0
            ;;
        -*)
            printf 'error: unknown option %s\n' "$argument" >&2
            exit 2
            ;;
        *)
            if [ -z "$component" ]; then
                component="$argument"
            elif [ -z "$checkout" ]; then
                checkout="$argument"
            else
                printf 'error: too many arguments: %s\n' "$argument" >&2
                exit 2
            fi
            ;;
    esac
done
case "$component" in
    diffview)
        name="DiffView"
        destination="$repo/ActionUIWeb/add-ons/ActionUIDiff/DiffView"
        ;;
    chatview)
        name="ChatView"
        destination="$repo/ActionUIWeb/add-ons/ActionUIChat/ChatView"
        own="ChatRichText.js ChatDiffView.js"
        ;;
    *)
        printf 'error: "%s" is no component; there are diffview and chatview\n' "$component" >&2
        exit 2
        ;;
esac
if [ -z "$checkout" ]; then
    checkout="$(/usr/bin/dirname "$repo")/$name"
fi
source_dir="$checkout/web/$component/src"
if [ ! -d "$source_dir" ] || [ ! -f "$checkout/LICENSE" ]; then
    printf 'error: no %s checkout with web/%s/src and LICENSE at %s; pass its path as an argument\n' "$name" "$component" "$checkout" >&2
    exit 2
fi

work="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/sync-web-component.XXXXXX")"
status=$?
if [ "$status" -ne 0 ] || [ -z "$work" ]; then
    printf 'error: cannot create a temporary folder\n' >&2
    exit 2
fi
fail() {
    printf 'error: %s\n' "$1" >&2
    /bin/rm -rf "$work"
    exit 2
}

files="$(cd "$source_dir" && /usr/bin/find . -type f \( -name '*.js' -o -name '*.css' \) | /usr/bin/sed 's#^\./##' | LC_ALL=C /usr/bin/sort)"
if [ -z "$files" ]; then
    fail "$source_dir has no files"
fi
for file in $own; do
    if [ ! -f "$source_dir/$file" ]; then
        fail "$source_dir has no $file any more, which ActionUI has its own version of"
    fi
    files="$(printf '%s\n' "$files" | /usr/bin/grep -vxF "$file")"
done
header="Copied from the $name repository (Apache License 2.0) by Scripts/sync-web-component.sh: edit it there."

# The copies as they have to be, in $work/new.
/bin/mkdir -p "$work/new"
/bin/cp "$checkout/LICENSE" "$work/new/LICENSE"
status=$?
if [ "$status" -ne 0 ]; then
    fail "cannot copy $checkout/LICENSE"
fi
while IFS= read -r file; do
    /bin/mkdir -p "$(/usr/bin/dirname "$work/new/$file")"
    case "$file" in
        *.css) line="/* $header */" ;;
        *) line="// $header" ;;
    esac
    {
        printf '%s\n' "$line"
        /bin/cat "$source_dir/$file"
    } > "$work/new/$file"
    status=$?
    if [ "$status" -ne 0 ]; then
        fail "cannot copy $source_dir/$file"
    fi
done <<EOF
$files
EOF

stale=0
# A file that the component does not have any more.
if [ -d "$destination" ]; then
    # Not the folder settings that the Finder leaves.
    copies="$(cd "$destination" && /usr/bin/find . -type f ! -name .DS_Store | /usr/bin/sed 's#^\./##' | LC_ALL=C /usr/bin/sort)"
    while IFS= read -r file; do
        if [ -z "$file" ] || [ -f "$work/new/$file" ]; then
            continue
        fi
        case " $own " in
            *" $file "*) continue ;;
        esac
        printf 'stale: %s is not in %s any more; delete it\n' "$destination/$file" "$name"
        stale=1
    done <<EOF
$copies
EOF
fi
while IFS= read -r file; do
    /usr/bin/cmp -s "$work/new/$file" "$destination/$file"
    status=$?
    if [ "$status" -eq 0 ]; then
        continue
    fi
    if [ "$check" -eq 1 ]; then
        printf 'stale: %s differs from %s\n' "$destination/$file" "$name"
        stale=1
        continue
    fi
    /bin/mkdir -p "$(/usr/bin/dirname "$destination/$file")"
    /bin/cp "$work/new/$file" "$destination/$file"
    status=$?
    if [ "$status" -ne 0 ]; then
        fail "cannot write $destination/$file; the copies may now be partly updated: run the script again once it can write"
    fi
    printf 'updated: %s\n' "$destination/$file"
done <<EOF
LICENSE
$files
EOF
/bin/rm -rf "$work"

if [ "$stale" -eq 1 ]; then
    if [ "$check" -eq 1 ]; then
        printf 'Run Scripts/sync-web-component.sh %s to update the copies.\n' "$component"
    fi
    exit 1
fi
exit 0
