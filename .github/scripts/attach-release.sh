#!/bin/bash
# Uploads the files in $RUNNER_TEMP/release to the GitHub release of the tag, which must exist; files of
# the same name are replaced.
#
# Usage: attach-release.sh <tag> <"all but macOS" or "all, macOS unsigned too">
# Environment: GH_TOKEN, GITHUB_REPOSITORY, RUNNER_TEMP.

cd "$RUNNER_TEMP/release" || exit 1
if [ "$2" = "all but macOS" ]; then
    # The macOS files of a release are the signed ones made on a Mac; SHA256SUMS lists only what is attached
    /bin/rm -f ./*macos_unsigned* ./*macos-unsigned* || exit 1
    /usr/bin/grep -v 'macos[_-]unsigned' SHA256SUMS > SHA256SUMS.attached || exit 1
    /bin/mv SHA256SUMS.attached SHA256SUMS || exit 1
fi
/usr/bin/gh release upload "$1" ./* --clobber -R "$GITHUB_REPOSITORY"
