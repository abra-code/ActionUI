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

    func testWindowsDeviceNamesAreNoResources() throws {
        let resources = try makeFolder("Resources")
        for name in ["NUL", "nul.json", "Con.json", "AUX", "prn.txt", "COM1.json", "com9", "LPT1", "lpt0.json",
                     "COM\u{B9}.json", "CONIN$", "conout$.json", "NUL .json", "views\\NUL.json", "views/COM3"] {
            XCTAssertTrue(WindowAddress.namesDevice(name), name)
            XCTAssertNil(WindowAddress.resolve(name, resourceFolders: [resources]), name)
        }
        for name in ["Null.json", "CONSOLE.json", "COM10.json", "COMA.json", "LPT.json", "AUXILIARY", "Root.json",
                     "views\\Main.json"] {
            XCTAssertFalse(WindowAddress.namesDevice(name), name)
        }
        // A file whose name only starts like a device is found.
        let file = try makeFile("Null.json", in: resources)
        XCTAssertEqual(WindowAddress.resolve("Null.json", resourceFolders: [resources]), file)
    }
}
