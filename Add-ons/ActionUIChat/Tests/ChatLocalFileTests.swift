// Add-ons/ActionUIChat/Tests/ChatLocalFileTests.swift
//
// The trust policy decides which local files the chat of less-trusted JSON may show as a picture or play as a voice
// message. That ChatView asks before it does either is tested in the ChatView repo.

#if canImport(SwiftUI)
import XCTest
@testable import ActionUIChatCore
@testable import ActionUI

@MainActor
final class ChatLocalFileTests: XCTestCase {

    /// Lets less-trusted content read the files of one folder.
    private struct OneFolderPolicy: ActionUITrustPolicy {
        func allows(_ capability: ActionUICapability, for origin: JSONContentOrigin) -> Bool {
            if case .readLocalFile(let path) = capability { return path.hasPrefix("/allowed/") }
            return true
        }
    }

    func testTheTrustPolicyDecidesWhichFilesAreRead() {
        let saved = ActionUIModel.shared.trustPolicy
        defer { ActionUIModel.shared.trustPolicy = saved }
        ActionUIModel.shared.trustPolicy = OneFolderPolicy()

        // The window is not known, so its content counts as less trusted.
        let readsFile = Chat.readsFile(windowUUID: "no such window", elementID: 7, model: ViewModel())
        XCTAssertTrue(readsFile(URL(fileURLWithPath: "/allowed/a.m4a")))
        XCTAssertFalse(readsFile(URL(fileURLWithPath: "/other/a.m4a")))
    }
}
#endif
