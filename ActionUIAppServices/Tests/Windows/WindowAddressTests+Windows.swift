// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  WindowAddressTests+Windows.swift
//
//  The Windows part of WindowAddressTests: drive, root and network paths are absolute; a drive letter
//  is no scheme.
//

import XCTest
@testable import ActionUIAppServices

extension WindowAddressTests {
    func testWindowsKeepsDriveRootAndNetworkPaths() {
        for path in ["C:\\Program Files\\App\\Root.json", "c:/app/Root.json", "D:Root.json", "\\app\\Root.json", "/app/Root.json",
                     "\\\\server\\share\\Root.json"] {
            XCTAssertEqual(WindowAddress.resolve(path, resourceFolders: []), path, path)
        }
        XCTAssertEqual(WindowAddress.joined("C:\\app", "Root.json"), "C:\\app\\Root.json")
        XCTAssertEqual(WindowAddress.joined("C:\\app\\", "Root.json"), "C:\\app\\Root.json")
    }
}
