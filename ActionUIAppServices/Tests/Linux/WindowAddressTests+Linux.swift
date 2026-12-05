// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  WindowAddressTests+Linux.swift
//
//  The Linux part of WindowAddressTests: an absolute path starts with "/".
//

import XCTest
@testable import ActionUIAppServices

extension WindowAddressTests {
    func testLinuxKeepsAnAbsolutePath() {
        // Kept as it is, whether the file is there or not: loading it reports what is wrong.
        XCTAssertEqual(WindowAddress.resolve("/usr/share/app/Root.json", resourceFolders: []), "/usr/share/app/Root.json")
        XCTAssertEqual(WindowAddress.joined("/opt/app/", "Root.json"), "/opt/app/Root.json")
        XCTAssertEqual(WindowAddress.joined("/opt/app", "Root.json"), "/opt/app/Root.json")
    }
}
