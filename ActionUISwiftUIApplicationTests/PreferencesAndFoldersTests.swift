// ActionUISwiftUIApplicationTests/PreferencesAndFoldersTests.swift
// The app's preferences, folders and resource files (ActionUIApp.h), called as a C program calls them. The AppKit host has
// the same code (ActionUIApp+Preferences.swift and ActionUIApp+Resources.swift).

import XCTest
import Foundation
@testable import ActionUI
@testable import ActionUISwiftUIApplication

final class PreferencesAndFoldersTests: XCTestCase {
    private func take(_ string: UnsafeMutablePointer<CChar>?) -> String? {
        guard let string else { return nil }
        defer { free(string) }
        return String(cString: string)
    }

    func testAPreferenceIsSetReadAndRemoved() {
        let key = "actionui.test.\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        XCTAssertNil(take(actionUIAppGetPreference(key)))
        XCTAssertTrue(actionUIAppSetPreference(key, #"["9414290","8443970"]"#))
        XCTAssertEqual(take(actionUIAppGetPreference(key)), #"["9414290","8443970"]"#)
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), #"["9414290","8443970"]"#, "shared with the app's own Swift code")
        XCTAssertTrue(actionUIAppSetPreference(key, nil))
        XCTAssertNil(take(actionUIAppGetPreference(key)))
    }

    func testOtherValuesReadAsTextOrNothing() {
        let number = "actionui.test.number.\(UUID().uuidString)"
        let data = "actionui.test.data.\(UUID().uuidString)"
        defer {
            UserDefaults.standard.removeObject(forKey: number)
            UserDefaults.standard.removeObject(forKey: data)
        }
        UserDefaults.standard.set(2, forKey: number)
        UserDefaults.standard.set(Data([1, 2, 3]), forKey: data)
        XCTAssertEqual(take(actionUIAppGetPreference(number)), "2")
        XCTAssertNil(take(actionUIAppGetPreference(data)))
    }

    func testAPreferenceNeedsAKey() {
        XCTAssertFalse(actionUIAppSetPreference("", "value"))
        XCTAssertFalse(actionUIAppSetPreference(nil, "value"))
        XCTAssertNil(take(actionUIAppGetPreference(nil)))
        XCTAssertNil(take(actionUIAppGetPreference("")))
    }

    @MainActor
    func testTheResourceFolderIsTheConfiguredOneElseTheBundles() throws {
        // Through updateForTesting: another test may have fixed the configuration, which refuses a new folder.
        let saved = ActionUIResourceFolder.path
        defer { ActionUIConfiguration.updateForTesting { $0.resourceFolder = saved } }
        ActionUIConfiguration.updateForTesting { $0.resourceFolder = nil }
        XCTAssertEqual(take(actionUIAppGetResourceFolder()), Bundle.main.resourcePath)
        ActionUIConfiguration.updateForTesting { $0.resourceFolder = NSTemporaryDirectory() }
        XCTAssertEqual(take(actionUIAppGetResourceFolder()), NSTemporaryDirectory())
    }

    @MainActor
    func testAResourceIsReadByNameFromTheResourceFolder() throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ActionUIResources-\(getpid())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("one\ntwo\n".utf8).write(to: folder.appendingPathComponent("stations.txt"))
        let saved = ActionUIResourceFolder.path
        defer { ActionUIConfiguration.updateForTesting { $0.resourceFolder = saved } }
        ActionUIConfiguration.updateForTesting { $0.resourceFolder = folder.path }

        var length = -1
        let bytes = try XCTUnwrap(actionUIAppReadResource("stations.txt", &length))
        XCTAssertEqual(length, 8)
        XCTAssertEqual(String(cString: bytes), "one\ntwo\n", "the bytes, then a NUL")
        free(bytes)

        length = -1
        XCTAssertNil(actionUIAppReadResource("missing.txt", &length))
        XCTAssertEqual(length, 0)
        XCTAssertNil(actionUIAppReadResource("../\(folder.lastPathComponent)/stations.txt", &length), "a name, not a path")
        XCTAssertNil(actionUIAppReadResource("", nil))
        XCTAssertNil(actionUIAppReadResource(nil, nil))
    }

    func testTheDataFolderIsMade() throws {
        // The data folder of the test runner: removed after the test if the test made it.
        let expected = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName)
        let existed = FileManager.default.fileExists(atPath: expected.path)
        defer { if !existed { try? FileManager.default.removeItem(at: expected) } }
        let data = try XCTUnwrap(take(actionUIAppGetDataFolder()))
        XCTAssertEqual(data, expected.path)
        var isFolder: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: data, isDirectory: &isFolder))
        XCTAssertTrue(isFolder.boolValue)
    }
}
