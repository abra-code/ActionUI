#!/bin/bash
#
# Scripts/check-linux-glibc-floor.sh - checks that the programs in Linux release tarballs run with
# the oldest C library ActionUI supports.
#
# A program linked on Linux records the newest version of each C library function it calls, and the
# dynamic loader refuses to start it on a system whose glibc is older. Linking on a newer system
# raises that floor silently: glibc 2.43 (Ubuntu 26.04) gave float math functions such as sqrtf and
# atan2f new versions, so a program built there needs glibc 2.43 and does not start on Debian 13
# (glibc 2.41), although Debian 13 has every library ActionUI needs. The release builds on Debian 13
# for that reason, and this check keeps it so.
#
# Usage: Scripts/check-linux-glibc-floor.sh <glibc floor> <tarball or folder>...
#   glibc floor   the newest glibc version a program may need, such as 2.41
#   tarball       a .tar.gz release tarball (unpacked into a temporary folder), or a folder
# Prints, for every ELF program and library found, the newest glibc (GLIBC_) and C++ library
# (GLIBCXX_) versions it needs.
# Exit status: 0 every program fits the floor, 1 one needs a newer glibc or a step failed,
# 64 bad arguments. Linux only (GNU sort -V, binutils objdump).

usage() {
    printf 'usage: %s <glibc floor> <tarball or folder>...\n' "$0" >&2
    exit 64
}

if [ "$#" -lt 2 ]; then
    usage
fi
floor="$1"
shift
case "$floor" in
    [0-9]*.[0-9]*) ;;
    *) printf 'check-linux-glibc-floor: "%s" is not a glibc version such as 2.41\n' "$floor" >&2
       usage ;;
esac
if [ ! -x /usr/bin/objdump ]; then
    printf 'check-linux-glibc-floor: no /usr/bin/objdump (install binutils)\n' >&2
    exit 1
fi

work="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/check-linux-glibc-floor.XXXXXX")"
if [ -z "$work" ] || [ ! -d "$work" ]; then
    printf 'check-linux-glibc-floor: could not make a temporary folder\n' >&2
    exit 1
fi
trap '/bin/rm -rf "$work"' EXIT

# The newest version with the prefix $1 (GLIBC_, GLIBCXX_) in the dynamic symbol table $2, or "-".
newest_version() {
    local _versions
    _versions="$(/usr/bin/grep -o "$1[0-9][0-9.]*" "$2" | /usr/bin/sed "s/^$1//" | /usr/bin/sort -u -V)"
    if [ -z "$_versions" ]; then
        printf '%s' '-'
        return
    fi
    printf '%s' "$_versions" | /usr/bin/tail -n 1
}

# Status 0 when the version $1 is newer than $2.
is_newer() {
    local _newest
    _newest="$(printf '%s\n%s\n' "$1" "$2" | /usr/bin/sort -V | /usr/bin/tail -n 1)"
    [ "$_newest" = "$1" ] && [ "$1" != "$2" ]
}

# Checks every ELF file under the folder $1; names it by its path below $1. Returns 1 when one
# needs a glibc newer than the floor or cannot be read.
check_folder() {
    local _failed=0
    local _found=0
    local _files
    _files="$(/usr/bin/find "$1" -type f)"
    local _file
    local _status
    while IFS= read -r _file; do
        if [ -z "$_file" ]; then
            continue
        fi
        local _magic
        _magic="$(/usr/bin/head -c 4 "$_file" | /usr/bin/od -An -c | /usr/bin/tr -d ' ')"
        if [ "$_magic" != '177ELF' ]; then
            continue
        fi
        _found=$((_found + 1))
        local _symbols="$work/symbols.txt"
        /usr/bin/objdump -T "$_file" > "$_symbols" 2> "$work/objdump-errors.txt"
        _status=$?
        if [ "$_status" -ne 0 ]; then
            printf 'check-linux-glibc-floor: objdump could not read %s (status %s):\n' "${_file#$1/}" "$_status" >&2
            /bin/cat "$work/objdump-errors.txt" >&2
            _failed=1
            continue
        fi
        local _glibc
        _glibc="$(newest_version GLIBC_ "$_symbols")"
        local _glibcxx
        _glibcxx="$(newest_version GLIBCXX_ "$_symbols")"
        printf '  %s: glibc %s, libstdc++ GLIBCXX %s\n' "${_file#$1/}" "$_glibc" "$_glibcxx"
        if [ "$_glibc" != '-' ]; then
            is_newer "$_glibc" "$floor"
            _status=$?
            if [ "$_status" -eq 0 ]; then
                printf 'check-linux-glibc-floor: %s needs glibc %s, newer than the floor %s; these functions need it:\n' "${_file#$1/}" "$_glibc" "$floor" >&2
                /usr/bin/grep -F "GLIBC_$_glibc" "$_symbols" | /usr/bin/sed 's/.* //' | /usr/bin/sort -u | /usr/bin/head -n 20 >&2
                _failed=1
            fi
        fi
    done <<EOF
$_files
EOF
    if [ "$_found" -eq 0 ]; then
        printf 'check-linux-glibc-floor: no ELF program or library in %s\n' "$1" >&2
        return 1
    fi
    return "$_failed"
}

failed=0
count=0
for target in "$@"; do
    count=$((count + 1))
    if [ -d "$target" ]; then
        printf '%s (glibc floor %s):\n' "$target" "$floor"
        check_folder "$target"
        status=$?
    elif [ -f "$target" ]; then
        folder="$work/unpacked-$count"
        /bin/mkdir -p "$folder"
        status=$?
        if [ "$status" -ne 0 ]; then
            printf 'check-linux-glibc-floor: could not make %s\n' "$folder" >&2
            exit 1
        fi
        /usr/bin/tar -xzf "$target" -C "$folder"
        status=$?
        if [ "$status" -ne 0 ]; then
            printf 'check-linux-glibc-floor: could not unpack %s (tar status %s)\n' "$target" "$status" >&2
            failed=1
            continue
        fi
        printf '%s (glibc floor %s):\n' "$(/usr/bin/basename "$target")" "$floor"
        check_folder "$folder"
        status=$?
    else
        printf 'check-linux-glibc-floor: no such tarball or folder: %s\n' "$target" >&2
        failed=1
        continue
    fi
    if [ "$status" -ne 0 ]; then
        failed=1
    fi
done
exit "$failed"
