// Add-ons/ActionUIRichText/Sources/RichTextView+RemoteImages.swift
//
// The "remoteImages" property, read the same way on every platform.

import ActionUI
import RichText

extension RichTextView {
    // The policy a "remoteImages" property value gives under the host's configuration. Absent is the
    // host's default ("on-click" unless the host set another). A value that is present and not one of
    // the three names is "on-click": whoever set the key meant to restrict fetching, so a misspelling
    // must not turn into fetching at once. The host's limit holds for all of them.
    static func effectiveRemoteImagesPolicy(_ value: Any?) -> RichTextRemoteImages {
        effectiveRemoteImagesPolicy(value, trust: ActionUIConfiguration.current.trust)
    }

    static func effectiveRemoteImagesPolicy(_ value: Any?, trust: ActionUIConfiguration.Trust) -> RichTextRemoteImages {
        let asked: ActionUIConfiguration.Trust.RemoteImages?
        switch remoteImagesPolicy(value) {
        case .automatic?: asked = .automatic
        case .onClick?: asked = .onClick
        case .never?: asked = .never
        case nil: asked = value == nil ? nil : .onClick
        }
        switch trust.remoteImages(asked: asked) {
        case .automatic: return .automatic
        case .onClick: return .onClick
        case .never: return .never
        }
    }

    // The document spelling of RichTextRemoteImages, the same as the Chat element's "remoteImages";
    // nil for anything else.
    static func remoteImagesPolicy(_ value: Any?) -> RichTextRemoteImages? {
        switch value as? String {
        case "automatic": return .automatic
        case "on-click": return .onClick
        case "never": return .never
        default: return nil
        }
    }
}
