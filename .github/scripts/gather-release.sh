#!/bin/bash
# Gathers the files of every platform in $RUNNER_TEMP/release, checks them against their .sha256 files,
# and lists them in one SHA256SUMS.
#
# Usage: gather-release.sh
# Environment: VERSION, RUNNER_TEMP; the parts are in $RUNNER_TEMP/parts/release-<version>-<platform>.

release="$RUNNER_TEMP/release"
/bin/mkdir -p "$release" || exit 1
for part in "$RUNNER_TEMP/parts/release-$VERSION-"*; do
    case "$part" in
        */release-"$VERSION"-all|*-logs) continue ;;
    esac
    /bin/cp "$part"/* "$release/" || exit 1
done
cd "$release" || exit 1
/usr/bin/sha256sum -c ./*.sha256 || exit 1

# Written outside the folder, then moved in, and left out by name: written in place, the file exists
# while ls runs and lists itself
/bin/ls | /usr/bin/grep -v -e '\.sha256$' -e '^SHA256SUMS$' | /usr/bin/xargs /usr/bin/sha256sum > "$RUNNER_TEMP/SHA256SUMS" || exit 1
/bin/mv "$RUNNER_TEMP/SHA256SUMS" SHA256SUMS || exit 1
/bin/cat SHA256SUMS
