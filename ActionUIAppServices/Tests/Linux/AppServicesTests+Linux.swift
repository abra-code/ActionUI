// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  AppServicesTests+Linux.swift
//
//  The Linux part of AppServicesTests: the XDG folders, and a preferences file that cannot be read.
//

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import XCTest
import Glibc
@testable import ActionUIAppServices

extension AppServicesTests {
    /// An environment whose data and config folders are under `base`, so a test makes nothing outside it.
    func environmentBasedIn(_ base: String) -> [String: String] {
        ["XDG_DATA_HOME": base, "XDG_CONFIG_HOME": base, "HOME": base]
    }

    func testLinuxFollowsXDG() {
        AppPlaces.applicationID = "com.example.tides"
        let home = ["HOME": "/home/someone"]
        XCTAssertEqual(AppPlaces.dataFolderPath(environment: home), "/home/someone/.local/share/com.example.tides")
        XCTAssertEqual(AppPlaces.configFolderPath(environment: home), "/home/someone/.config/com.example.tides")
        let xdg = home.merging(["XDG_DATA_HOME": "/data", "XDG_CONFIG_HOME": "/config/"]) { $1 }
        XCTAssertEqual(AppPlaces.dataFolderPath(environment: xdg), "/data/com.example.tides")
        XCTAssertEqual(AppPlaces.configFolderPath(environment: xdg), "/config/com.example.tides")
        // A relative one is ignored, as the XDG specification says.
        let relative = home.merging(["XDG_CONFIG_HOME": "config"]) { $1 }
        XCTAssertEqual(AppPlaces.configFolderPath(environment: relative), "/home/someone/.config/com.example.tides")
    }

    func testAFileThatCannotBeReadIsNotOverwritten() throws {
        // A file there but not readable must not be replaced by a file of only the new value.
        guard getuid() != 0 else { throw XCTSkip("root reads any file") }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let kept = Data(#"{"keep":"1"}"#.utf8)
        let file = path(PreferencesStore.fileName)
        XCTAssertTrue(FileManager.default.createFile(atPath: file, contents: kept))
        XCTAssertEqual(chmod(file, 0), 0)
        let store = PreferencesStore(folder: folder)
        XCTAssertNil(store.string(forKey: "keep"))
        try? store.set("new", forKey: "key")
        let damaged = path(PreferencesStore.damagedFileName)
        _ = chmod(file, 0o644)
        _ = chmod(damaged, 0o644)
        let original = FileManager.default.contents(atPath: file) == kept || FileManager.default.contents(atPath: damaged) == kept
        XCTAssertTrue(original, "the unreadable file's preferences are kept")
    }
}
