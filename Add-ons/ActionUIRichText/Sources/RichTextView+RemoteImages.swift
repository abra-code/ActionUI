// Add-ons/ActionUIRichText/Sources/RichTextView+RemoteImages.swift
//
// The "remoteImages" property, read the same way on every platform.

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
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
        switch trust.remoteImages(asked: asked(value)) {
        case .automatic: return .automatic
        case .onClick: return .onClick
        case .never: return .never
        }
    }

    // What the property asks for in the configuration's terms; nil for no property.
    private static func asked(_ value: Any?) -> ActionUIConfiguration.Trust.RemoteImages? {
        switch remoteImagesPolicy(value) {
        case .automatic?: return .automatic
        case .onClick?: return .onClick
        case .never?: return .never
        case nil: return value == nil ? nil : .onClick
        }
    }

    // The rule for single images that the host's "remoteImageOrigins" give: an image from one of them loads
    // at once where the element holds images for a click. nil where there is nothing to say: no origin is
    // named, or the element loads all images or none.
    static func remoteImageRule(_ value: Any?) -> (@MainActor (URL) -> RichTextRemoteImages?)? {
        remoteImageRule(value, trust: ActionUIConfiguration.current.trust)
    }

    static func remoteImageRule(_ value: Any?, trust: ActionUIConfiguration.Trust) -> (@MainActor (URL) -> RichTextRemoteImages?)? {
        let asked = asked(value)
        guard !trust.remoteImageOrigins.isEmpty, trust.remoteImages(asked: asked) == .onClick else {
            return nil
        }
        return { url in
            trust.remoteImages(asked: asked, for: url) == .automatic ? .automatic : nil
        }
    }

    // Names what remoteImageRule would answer, so that a view is given a new rule only when it changed.
    static func remoteImageRuleKey(_ value: Any?) -> String {
        let trust = ActionUIConfiguration.current.trust
        guard remoteImageRule(value, trust: trust) != nil else {
            return ""
        }
        return trust.remoteImageOrigins.map(\.absoluteString).joined(separator: " ")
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
