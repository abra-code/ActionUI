#!/bin/bash
# Packs the unsigned macOS files and the web demo into $RUNNER_TEMP/dist, each with its .sha256 file: what
# release-macos.sh made in $RUNNER_TEMP/make-release, and the MCP server stage-artifacts.sh staged.
#
# Usage: pack-macos.sh, from the ActionUI checkout
# Environment: VERSION, MCP (the MCP server's version), RUNNER_TEMP.

dist="$RUNNER_TEMP/dist"
made="$RUNNER_TEMP/make-release/$VERSION"
/bin/mkdir -p "$dist" || exit 1
/bin/cp "$made/ActionUI-Demo_$VERSION.zip" "$dist/ActionUI-Demo_${VERSION}_macos_unsigned.zip" || exit 1
/bin/cp "$made/ActionUIWeb-Web_$VERSION.zip" "$dist/" || exit 1

# The MCP server and its resource bundles, as its installer would put them in place (without the dSYM)
name="actionui-mcp-${MCP}-macos-unsigned"
stage="$RUNNER_TEMP/stage/$name"
/bin/mkdir -p "$stage" || exit 1
/usr/bin/rsync -a --exclude '*.dSYM' Apps/ActionUIMCP/installer/artifacts/ "$stage/" || exit 1
/bin/cp LICENSE.txt "$stage/LICENSE.txt" || exit 1
# The licenses of the packages it links, as its Linux and Windows packages carry them
for checkout in Apps/ActionUIMCP/.build/checkouts/*; do
    if [ -f "$checkout/LICENSE" ]; then
        /bin/cp "$checkout/LICENSE" "$stage/LICENSE-$(/usr/bin/basename "$checkout").txt" || exit 1
    fi
done
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$stage" "$dist/$name.zip" || exit 1

cd "$dist" || exit 1
for file in *.zip; do
    /usr/bin/shasum -a 256 "$file" > "$file.sha256" || exit 1
done
/bin/ls -l
