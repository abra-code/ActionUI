#!/bin/bash
# Reads the revisions of AsyncImageCache and RichText that the RichText add-on pins, for the Android
# build's checkouts. Writes asyncimagecache= and richtext= to the step's outputs.
#
# Usage: read-addon-pins.sh <ActionUI checkout>
# Environment: GITHUB_OUTPUT.

resolved="$1/Add-ons/ActionUIRichText/Package.resolved"
image="$(/usr/bin/jq -r '.pins[] | select(.identity == "asyncimagecache") | .state.revision' "$resolved")"
text="$(/usr/bin/jq -r '.pins[] | select(.identity == "richtext") | .state.revision' "$resolved")"
if [ -z "$image" ] || [ "$image" = null ] || [ -z "$text" ] || [ "$text" = null ]; then
    echo "::error::cannot read AsyncImageCache's ('$image') or RichText's ('$text') pinned revision"
    exit 1
fi
{
    echo "asyncimagecache=$image"
    echo "richtext=$text"
} >> "$GITHUB_OUTPUT" || exit 1
echo "AsyncImageCache $image, RichText $text"
