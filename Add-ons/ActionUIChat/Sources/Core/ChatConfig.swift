// Add-ons/ActionUIChat/Sources/Core/ChatConfig.swift
//
// The ADD-ON side of the Chat element's `properties` block: parses the host-facing action
// IDs and delegates the visual / behavioral keys to the component's ChatConfiguration.
// Both read the raw properties and ignore a value of the wrong type.
//
// The element's OPERATIONAL settings (`protocol` + `transport`) are NOT here and are NOT
// document-declared: a host injects them at runtime into states["config"] (see ChatStore),
// where the transport is built once the config is viable. Keeping the wire protocol and
// the (subprocess-spawning) transport command out of the document is the security
// boundary - a document is data and must not name what the host executes or connects to.

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import ActionUI
import ChatView

struct ChatConfig {

    /// The component's typed configuration, parsed from the same `properties` dictionary.
    /// attachEnabled / emitsEntryEvents derive from the matching action IDs being configured.
    let configuration: ChatConfiguration

    // Host-facing event IDs. The component emits ChatHostEvents; the sink installed by
    // Chat.buildView maps each event to its configured action ID and dispatches through
    // ActionUIModel.actionHandler.
    let sendActionID: String?
    let stopActionID: String?
    let messageActionID: String?
    let errorActionID: String?
    let approveToolActionID: String?  // fired when an agent requests tool permission
    let entryActionID: String?        // fired per finalized transcript entry (incremental persistence)
    let resumeCheckpointActionID: String?  // fired at turn boundaries with the resume cursor that pairs with
                                      // entryActionID. The component only OFFERS a checkpoint when
                                      // emitsEntryEvents is true, and that derives from entryActionID below -
                                      // so configuring this alone yields nothing, by the component's contract
                                      // ("a host that is not storing entries is not offered one").
    /// The host's pass for the pictures of the servers it named ("remoteImageOrigins"); nil where there is nothing to say.
    let remoteImageRule: (@MainActor (URL) -> ChatConfiguration.RemoteImages?)?

    let attachActionID: String?       // fired by the composer's attach (paperclip) button; the host mediates
                                      // the file picker and hands the file to its transport out of band. The
                                      // button appears only when this is configured. The ONLY new v2 host action ID -
                                      // every other v2 affordance flows as a ChatCommand to the transport.

    init(properties: [String: Any], logger: any ChatLogger) {
        sendActionID = properties["sendActionID"] as? String
        stopActionID = properties["stopActionID"] as? String
        messageActionID = properties["messageActionID"] as? String
        errorActionID = properties["errorActionID"] as? String
        approveToolActionID = properties["approveToolActionID"] as? String
        entryActionID = properties["entryActionID"] as? String
        resumeCheckpointActionID = properties["resumeCheckpointActionID"] as? String
        attachActionID = properties["attachActionID"] as? String

        // The component reads "remoteImages" itself; it is given the mode the host's configuration allows.
        let trust = ActionUIConfiguration.current.trust
        var allowed = properties
        allowed["remoteImages"] = Self.remoteImages(properties["remoteImages"], trust: trust).rawValue
        // Avatars have their own property ("remoteAvatars"), which the component reads. A host that loads no
        // web images at all loads no avatars either.
        if trust.remoteImagesLimit == .never {
            allowed["remoteAvatars"] = "never"
        }
        remoteImageRule = Self.remoteImageRule(properties["remoteImages"], trust: trust)
        var configuration = ChatConfiguration(dictionary: allowed, logger: logger)
        configuration.attachEnabled = !(attachActionID?.isEmpty ?? true)
        configuration.emitsEntryEvents = !(entryActionID?.isEmpty ?? true)
        self.configuration = configuration
    }

    /// What the conversation's pictures do under the host's configuration, for the "remoteImages"
    /// property's `value`: absent is the host's default, a value that is not one of the three names is
    /// "on-click" (as the component reads it: a misspelling must not turn into loading at once), and
    /// the host's limit holds for all of them.
    static func remoteImages(_ value: Any?, trust: ActionUIConfiguration.Trust) -> ActionUIConfiguration.Trust.RemoteImages {
        trust.remoteImages(asked: asked(value))
    }

    private static func asked(_ value: Any?) -> ActionUIConfiguration.Trust.RemoteImages? {
        guard let value else { return nil }
        return (value as? String).flatMap(ActionUIConfiguration.Trust.RemoteImages.init(rawValue:)) ?? .onClick
    }

    /// The rule for single pictures that the host's "remoteImageOrigins" give: a picture from one of them loads
    /// at once where the chat holds pictures for a click. nil where there is nothing to say: no origin is
    /// named, or the chat loads all pictures or none.
    static func remoteImageRule(_ value: Any?, trust: ActionUIConfiguration.Trust) -> (@MainActor (URL) -> ChatConfiguration.RemoteImages?)? {
        let asked = asked(value)
        guard !trust.remoteImageOrigins.isEmpty, trust.remoteImages(asked: asked) == .onClick else {
            return nil
        }
        return { url in
            trust.remoteImages(asked: asked, for: url) == .automatic ? .automatic : nil
        }
    }
}
