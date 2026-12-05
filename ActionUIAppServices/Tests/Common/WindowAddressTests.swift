// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  WindowAddressTests.swift
//
//  What actionUIAppLoadAndPresentWindow opens for an address (WindowAddress). Each test works in a
//  folder of its own under the temporary folder and removes it. Each system's absolute paths are tested
//  in Linux/ or Windows/.
//

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import XCTest
@testable import ActionUIAppServices

final class WindowAddressTests: XCTestCase {
    /// The folder of this test's own, under the temporary folder.
    var folder = ""

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("actionui-window-address-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)").path
    }

    override func tearDown() {
        // Only the folder this test named: never a wildcard.
        try? FileManager.default.removeItem(atPath: folder)
        super.tearDown()
    }

    /// Makes the folder `name` in this test's folder, and returns its path.
    func makeFolder(_ name: String) throws -> String {
        let path = URL(fileURLWithPath: folder).appendingPathComponent(name).path
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    /// Writes a small file at `name` in `inside`, and returns the path WindowAddress gives for it.
    @discardableResult
    func makeFile(_ name: String, in inside: String) throws -> String {
        let path = WindowAddress.joined(inside, name)
        try Data("{}".utf8).write(to: URL(fileURLWithPath: path))
        return path
    }

    func testAnAddressWithASchemeIsKept() {
        for address in ["https://example.com/Root.json", "http://localhost:8080/a.json", "file:///tmp/Root.json", "x-app+v1.2:Root"] {
            XCTAssertEqual(WindowAddress.resolve(address, resourceFolders: []), address)
        }
    }

    func testANameIsFoundInTheFirstFolderThatHasIt() throws {
        let resources = try makeFolder("resources")
        let program = try makeFolder("program")
        let inProgram = try makeFile("Root.json", in: program)
        XCTAssertEqual(WindowAddress.resolve("Root.json", resourceFolders: [resources, program]), inProgram)
        // The resource folder comes first.
        let inResources = try makeFile("Root.json", in: resources)
        XCTAssertEqual(WindowAddress.resolve("Root.json", resourceFolders: [resources, program]), inResources)
    }

    func testARelativePathIsFoundInAFolder() throws {
        let resources = try makeFolder("resources")
        _ = try makeFolder("resources/Windows")
        let file = try makeFile("Windows/Settings.json", in: resources)
        XCTAssertEqual(WindowAddress.resolve("Windows/Settings.json", resourceFolders: [resources]), file)
    }

    func testANameWithASpaceOrColonLaterIsStillAName() throws {
        let resources = try makeFolder("resources")
        let file = try makeFile("My Window.json", in: resources)
        XCTAssertEqual(WindowAddress.resolve("My Window.json", resourceFolders: [resources]), file)
        // Not a scheme: a scheme has no space.
        XCTAssertFalse(WindowAddress.hasScheme("my file:1.json"))
        XCTAssertFalse(WindowAddress.hasScheme("1x:y"))
        XCTAssertFalse(WindowAddress.hasScheme(":y"))
        XCTAssertTrue(WindowAddress.hasScheme("data:,{}"))
    }

    func testNothingIsOpenedForAMissingNameAFolderOrAnEmptyAddress() throws {
        let resources = try makeFolder("resources")
        _ = try makeFolder("resources/Root.json")
        XCTAssertNil(WindowAddress.resolve("Missing.json", resourceFolders: [resources]))
        // A folder of that name is no file.
        XCTAssertNil(WindowAddress.resolve("Root.json", resourceFolders: [resources]))
        XCTAssertNil(WindowAddress.resolve("", resourceFolders: [resources]))
        // No folder known: nothing is looked up, not even the current folder.
        XCTAssertNil(WindowAddress.resolve("Root.json", resourceFolders: []))
        XCTAssertNil(WindowAddress.resolve("Root.json", resourceFolders: [""]))
    }
}
