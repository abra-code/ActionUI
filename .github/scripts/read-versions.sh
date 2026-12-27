#!/bin/bash
# Reads ActionUI's version, the MCP server's and the commit of the checkout, and checks that the ref may
# be built and attached: every file stating the version agrees, a tag must be the version, and only a
# tag's files can be attached to a release. Writes version=, mcp= and commit= to the step's outputs.
#
# Usage: read-versions.sh <ActionUI checkout>
# Environment: REF and ATTACH (the workflow's inputs), GITHUB_OUTPUT.

cd "$1" || exit 1

version="$(/usr/bin/sed -n 's/^.*static let string = "\([0-9][0-9.]*\)".*$/\1/p' ActionUI/Core/Common/ActionUIVersion.swift | /usr/bin/head -n 1)"
mcp="$(/usr/bin/sed -n 's/^let serverVersion = "\([0-9][0-9.]*\)".*$/\1/p' Apps/ActionUIMCP/Sources/ActionUIMCP/main.swift | /usr/bin/head -n 1)"
commit="$(/usr/bin/git rev-parse HEAD)"
if [ -z "$version" ] || [ -z "$mcp" ] || [ -z "$commit" ]; then
    echo "::error::cannot read ActionUI's version ('$version'), the MCP server's ('$mcp') or the commit ('$commit')"
    exit 1
fi

# The project files state the version too (release-macos.sh refuses to build when they differ): checked
# here, before the platform jobs start, with the list of files that differ in the log
Scripts/set-version.sh --check
agree=$?
if [ "$agree" -ne 0 ]; then
    echo "::error::the files stating ActionUI's version disagree with ActionUIVersion.swift ($version): run Scripts/set-version.sh $version, commit, and tag that commit"
    exit 1
fi

/usr/bin/git show-ref --verify --quiet "refs/tags/$REF"
tagged=$?
if [ "$tagged" -eq 0 ] && [ "$REF" != "$version" ]; then
    echo "::error::the tag $REF does not match the version $version in ActionUIVersion.swift (expected $version)"
    exit 1
fi
if [ "$tagged" -ne 0 ] && [ "$ATTACH" != none ]; then
    echo "::error::$REF is not a tag: only a tag's files can be attached to a release"
    exit 1
fi

{
    echo "version=$version"
    echo "mcp=$mcp"
    echo "commit=$commit"
} >> "$GITHUB_OUTPUT" || exit 1
echo "version $version, MCP server $mcp, commit $commit"
