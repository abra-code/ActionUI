#!/bin/bash
# Builds the programs of the Linux packages: release builds with the Swift runtime linked in, as the
# package scripts require.
#
# Usage: build-linux.sh, from the ActionUI checkout

swift build -c release --static-swift-stdlib --package-path Apps/ActionUIMCP --only-use-versions-from-resolved-file --manifest-cache none || exit 1
swift build -c release --static-swift-stdlib --package-path ActionUIAdwaita/Apps --product ActionUIAdwaitaDemo || exit 1
swift build -c release --static-swift-stdlib --package-path Apps/ActionUIViewer --only-use-versions-from-resolved-file --manifest-cache none || exit 1
swift build -c release --static-swift-stdlib --package-path Apps/ActionUIVerifier || exit 1
