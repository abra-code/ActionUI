#!/bin/bash
# Copies RichText's markdown parser into ActionUI's renderers, or checks that the copies are current.
#
# The Linux and Windows renderers show a Text's markdown with the parser of the RichText package
# (github.com/abra-code/RichText): its document model, its parser and its URL autolinker, which use
# the Swift standard library only (ActionUIRendererShared/Sources/Markdown/RichText, built into each
# renderer). The Android library uses RichText's Kotlin port of the same parser, which uses the
# Kotlin standard library only (ActionUIAndroid/library/.../Helpers/Markdown/RichText), and the web
# renderer its JavaScript port (ActionUIWeb/src/Helpers/Markdown/RichText). The web copies also
# hold the RichText renderer for the web RichText add-on: its URL policy, its DOM renderer and its
# stylesheet. They are copied rather than depended on, so those builds have no package dependency
# and build offline.
# The copies differ from RichText's files only in a first line naming this script and in keeping
# the types internal to ActionUI: no `public` in Swift; in Kotlin, ActionUI's package, no imports of
# RichText's other packages, and `internal` on each top-level declaration; in JavaScript, imports
# of the files beside it, as the copies sit in one folder (so no two may share a file name); in
# CSS, the first line is a comment. The LICENSE of RichText (Apache License 2.0) is copied beside the web files.
#
# Usage: Scripts/sync-richtext-markdown.sh [--check] [RICHTEXT_DIR]
#   RICHTEXT_DIR  the RichText checkout; default: RichText beside this repository
#   --check       compare only; exit 1 and name the stale files when a copy differs
# Edit the parser in RichText, then run this script; never edit the copies.

script_dir="$(cd "$(/usr/bin/dirname "$0")" && pwd)"
repo="$(/usr/bin/dirname "$script_dir")"
swift_destination="$repo/ActionUIRendererShared/Sources/Markdown/RichText"
kotlin_package="com.abracode.actionui.Helpers.Markdown.RichText"
kotlin_destination="$repo/ActionUIAndroid/library/src/main/java/com/abracode/actionui/Helpers/Markdown/RichText"
web_destination="$repo/ActionUIWeb/src/Helpers/Markdown/RichText"
header='// Copied from the RichText package by Scripts/sync-richtext-markdown.sh: edit it there.'

check=0
richtext=""
for argument in "$@"; do
    case "$argument" in
        --check) check=1 ;;
        -h|--help)
            /usr/bin/sed -n '2,22p' "$0"
            exit 0
            ;;
        *) richtext="$argument" ;;
    esac
done
if [ -z "$richtext" ]; then
    richtext="$(/usr/bin/dirname "$repo")/RichText"
fi
swift_source="$richtext/Sources/RichText"
kotlin_source="$richtext/android/richtext/src/main/kotlin/com/abracode/richtext"
web_source="$richtext/web/richtext/src"
if [ ! -d "$swift_source" ] || [ ! -d "$kotlin_source" ] || [ ! -d "$web_source" ]; then
    printf 'error: no RichText checkout at %s; pass its path as an argument\n' "$richtext" >&2
    exit 2
fi

swift_files="Markdown/RichTextMarkdownParser.swift Markdown/RichTextAutolinker.swift Model/RichTextModel.swift"
kotlin_files="markdown/RichTextMarkdownParser.kt markdown/RichTextAutolinker.kt model/RichTextModel.kt RichTextHelpers.kt"
web_files="markdown/RichTextMarkdownParser.js markdown/RichTextAutolinker.js model/RichTextModel.js RichTextHelpers.js RichTextURLPolicy.js rendering/RichTextDOMRenderer.js rendering/RichTextSyntaxTokenizer.js rendering/RichTextImages.js rendering/RichTextImagePlaceholder.js model/RichTextDocumentBaseURL.js find/RichTextFindController.js find/RichTextFindHighlighter.js find/RichTextFindBar.js search/RichTextSearch.js search/RichTextPlainText.js serialization/RichTextHTMLSerializer.js RichTextSelectAll.js RichTextDocumentCopy.js"
css_files="richtext.css"

# The web and CSS copies share one folder, so their file names must differ.
seen=" "
for file in $web_files $css_files; do
    name="$(/usr/bin/basename "$file")"
    case "$seen" in
        *" $name "*)
            printf 'error: two web files are named %s, and the copies share one folder\n' "$name" >&2
            exit 2
            ;;
    esac
    seen="$seen$name "
done

work="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/sync-richtext-markdown.XXXXXX")"
status=$?
if [ "$status" -ne 0 ] || [ -z "$work" ]; then
    printf 'error: cannot create a temporary folder\n' >&2
    exit 2
fi

# Writes the converted copy of $1 (swift, kotlin, web or css) source $2 to $3.
convert() {
    local language="$1"
    local source="$2"
    local output="$3"
    if [ "$language" = "swift" ]; then
        {
            printf '%s\n' "$header"
            /usr/bin/sed -E 's/^([[:space:]]*)public /\1/' "$source"
        } > "$output"
        return $?
    fi
    if [ "$language" = "css" ]; then
        {
            printf '/* %s */\n' "${header#// }"
            /bin/cat "$source"
        } > "$output"
        return $?
    fi
    if [ "$language" = "web" ]; then
        {
            printf '%s\n' "$header"
            /usr/bin/sed -E 's#from "\.\.?/([a-z]+/)?([A-Za-z]+\.js)";$#from "./\2";#' "$source"
        } > "$output"
        return $?
    fi
    {
        printf '%s\n' "$header"
        /usr/bin/sed -E \
            -e "s/^package com\\.abracode\\.richtext(\\.[a-z]+)?\$/package $kotlin_package/" \
            -e '/^import com\.abracode\.richtext\./d' \
            -e 's/^public /internal /' \
            -e 's/^(((abstract|open|inline|const|data|enum|sealed|value|annotation|tailrec|operator|infix|suspend) )*(object|class|interface|fun|val|var|typealias)) /internal \1 /' \
            "$source"
    } > "$output"
    return $?
}

stale=0
# Brings the copy of each of the $1 (swift, kotlin, web or css) files $4 (relative to the folder $2) up to date in
# the folder $3, or names the stale ones when checking. Exits on an error.
sync_files() {
    local language="$1"
    local from="$2"
    local destination="$3"
    local file
    for file in $4; do
        local name="$(/usr/bin/basename "$file")"
        local source="$from/$file"
        if [ ! -f "$source" ]; then
            printf 'error: %s is missing\n' "$source" >&2
            /bin/rm -rf "$work"
            exit 2
        fi
        convert "$language" "$source" "$work/$name"
        local converted=$?
        if [ "$converted" -ne 0 ]; then
            printf 'error: cannot convert %s\n' "$source" >&2
            /bin/rm -rf "$work"
            exit 2
        fi
        /usr/bin/cmp -s "$work/$name" "$destination/$name"
        local same=$?
        if [ "$same" -eq 0 ]; then
            continue
        fi
        if [ "$check" -eq 1 ]; then
            printf 'stale: %s differs from %s\n' "$destination/$name" "$source"
            stale=1
            continue
        fi
        /bin/mkdir -p "$destination"
        local made=$?
        if [ "$made" -ne 0 ]; then
            printf 'error: cannot create %s\n' "$destination" >&2
            /bin/rm -rf "$work"
            exit 2
        fi
        /bin/cp "$work/$name" "$destination/$name"
        local copied=$?
        if [ "$copied" -ne 0 ]; then
            printf 'error: cannot write %s\n' "$destination/$name" >&2
            /bin/rm -rf "$work"
            exit 2
        fi
        printf 'updated: %s\n' "$destination/$name"
    done
}

sync_files swift "$swift_source" "$swift_destination" "$swift_files"
sync_files kotlin "$kotlin_source" "$kotlin_destination" "$kotlin_files"
sync_files web "$web_source" "$web_destination" "$web_files"
sync_files css "$web_source" "$web_destination" "$css_files"
if [ ! -f "$richtext/LICENSE" ]; then
    printf 'error: %s is missing\n' "$richtext/LICENSE" >&2
    /bin/rm -rf "$work"
    exit 2
fi
/usr/bin/cmp -s "$richtext/LICENSE" "$web_destination/LICENSE"
status=$?
if [ "$status" -ne 0 ]; then
    if [ "$check" -eq 1 ]; then
        printf 'stale: %s differs from %s\n' "$web_destination/LICENSE" "$richtext/LICENSE"
        stale=1
    else
        /bin/cp "$richtext/LICENSE" "$web_destination/LICENSE"
        status=$?
        if [ "$status" -ne 0 ]; then
            printf 'error: cannot write %s\n' "$web_destination/LICENSE" >&2
            /bin/rm -rf "$work"
            exit 2
        fi
        printf 'updated: %s\n' "$web_destination/LICENSE"
    fi
fi
/bin/rm -rf "$work"

if [ "$stale" -eq 1 ]; then
    printf 'Run Scripts/sync-richtext-markdown.sh to update the copies.\n'
    exit 1
fi
exit 0
