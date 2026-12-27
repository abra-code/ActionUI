#!/bin/bash
# Packs what build-linux.sh built into $RUNNER_TEMP/dist: the ActionUI package and the MCP server's,
# each a tarball with its .sha256 file.
#
# Usage: pack-linux.sh, from the ActionUI checkout
# Environment: VERSION, MCP (the MCP server's version), ARCH (x86_64 or aarch64), RUNNER_TEMP.

dist="$RUNNER_TEMP/dist"
/bin/mkdir -p "$dist" || exit 1
Scripts/make-linux-mcp-package.sh Apps/ActionUIMCP/.build/release "$dist" || exit 1
Scripts/make-linux-package.sh ActionUIAdwaita/Apps/.build/release Apps/ActionUIViewer/.build/release Apps/ActionUIVerifier/.build/release "$dist" || exit 1

# Only the tarballs and their checksums (the scripts also leave their folders there)
/usr/bin/find "$dist" -mindepth 1 -maxdepth 1 -type d -exec /bin/rm -rf {} + || exit 1
for tarball in "actionui-${VERSION}-linux-${ARCH}.tar.gz" "actionui-mcp-${MCP}-linux-${ARCH}.tar.gz"; do
    if [ ! -f "$dist/$tarball" ] || [ ! -f "$dist/$tarball.sha256" ]; then
        echo "::error::the packing made no $tarball or no $tarball.sha256"
        exit 1
    fi
done
/bin/ls -l "$dist"
