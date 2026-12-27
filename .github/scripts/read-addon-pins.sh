#!/bin/bash
# Reads the revisions of AsyncImageCache, RichText, ChatView and DiffView that the add-ons pin, for the Android
# build's checkouts. Writes asyncimagecache=, richtext=, chatview= and diffview= to the step's outputs.
#
# Usage: read-addon-pins.sh <ActionUI checkout>
# Environment: GITHUB_OUTPUT.

addons="$1/Add-ons"

# The revision that the Package.resolved file $1 pins for the package $2.
pin() {
    /usr/bin/jq -r --arg name "$2" '.pins[] | select(.identity == $name) | .state.revision' "$1"
}

image="$(pin "$addons/ActionUIRichText/Package.resolved" asyncimagecache)"
text="$(pin "$addons/ActionUIRichText/Package.resolved" richtext)"
if [ -f "$addons/ActionUIDiff/Package.resolved" ]; then
    chat="$(pin "$addons/ActionUIChat/Package.resolved" chatview)"
    diff="$(pin "$addons/ActionUIDiff/Package.resolved" diffview)"
else
    # A tag up to 0.14.1: it has no pin for DiffView, and one for ChatView that is older than its Android code
    # needs. These are the revisions the workflow named before it read them from the pins.
    chat=1ddc46c9f290f8c04d66d740cc43547972f5c91d
    diff=d1c58c7ad6403512ef7faae6f5ee7497c8a68a2f
fi

for revision in "$image" "$text" "$chat" "$diff"; do
    if [ -z "$revision" ] || [ "$revision" = null ]; then
        echo "::error::cannot read the pinned revision of AsyncImageCache ('$image'), RichText ('$text'), ChatView ('$chat') or DiffView ('$diff')"
        exit 1
    fi
done
{
    echo "asyncimagecache=$image"
    echo "richtext=$text"
    echo "chatview=$chat"
    echo "diffview=$diff"
} >> "$GITHUB_OUTPUT" || exit 1
echo "AsyncImageCache $image, RichText $text, ChatView $chat, DiffView $diff"
