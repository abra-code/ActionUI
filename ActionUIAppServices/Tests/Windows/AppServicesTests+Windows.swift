// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  AppServicesTests+Windows.swift
//
//  The Windows part of AppServicesTests: both folders in %LOCALAPPDATA%.
//

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import XCTest
@testable import ActionUIAppServices

extension AppServicesTests {
    /// An environment whose data and config folder is under `base`, so a test makes nothing outside it.
    func environmentBasedIn(_ base: String) -> [String: String] {
        ["LOCALAPPDATA": base]
    }

    func testWindowsKeepsBothInLocalAppData() {
        AppPlaces.applicationID = "com.example.tides"
        // Environment names are not case-sensitive on Windows.
        let environment = ["LocalAppData": "C:\\Users\\someone\\AppData\\Local"]
        XCTAssertEqual(AppPlaces.dataFolderPath(environment: environment), "C:\\Users\\someone\\AppData\\Local\\com.example.tides")
        XCTAssertEqual(AppPlaces.configFolderPath(environment: environment), "C:\\Users\\someone\\AppData\\Local\\com.example.tides")
        XCTAssertNil(AppPlaces.dataFolderPath(environment: [:]))
    }
}
