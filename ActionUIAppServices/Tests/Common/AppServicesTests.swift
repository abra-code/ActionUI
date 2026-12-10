// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  AppServicesTests.swift
//
//  The preferences file and the app's folders (ActionUIAppServices), on Linux and Windows. Each test
//  works in a folder of its own under the temporary folder and removes it.
//
//  The tests both systems share; each system's own, and environmentBasedIn, are in Linux/ or Windows/.
//

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
#if canImport(Glibc)
import Glibc
#elseif canImport(ucrt)
import ucrt
#endif
import XCTest
@testable import ActionUIAppServices

final class AppServicesTests: XCTestCase {
    /// The folder of this test's own, under the temporary folder.
    var folder = ""

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("actionui-app-services-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)").path
    }

    override func tearDown() {
        // Only the folder this test named: never a wildcard.
        try? FileManager.default.removeItem(atPath: folder)
        AppPlaces.applicationID = nil
        super.tearDown()
    }

    func path(_ name: String) -> String {
        URL(fileURLWithPath: folder).appendingPathComponent(name).path
    }

    // MARK: Preferences

    func testAPreferenceIsSetReadAndRemovedAndKeptInTheFile() throws {
        let store = PreferencesStore(folder: folder)
        XCTAssertNil(store.string(forKey: "stations"))
        try store.set(#"["9414290","8443970"]"#, forKey: "stations")
        try store.set("metric", forKey: "units")
        XCTAssertEqual(store.string(forKey: "stations"), #"["9414290","8443970"]"#)
        // A new store reads what the first one wrote.
        let reread = PreferencesStore(folder: folder)
        XCTAssertEqual(reread.string(forKey: "stations"), #"["9414290","8443970"]"#)
        XCTAssertEqual(reread.string(forKey: "units"), "metric")
        try reread.set(nil, forKey: "stations")
        XCTAssertNil(reread.string(forKey: "stations"))
        XCTAssertNil(PreferencesStore(folder: folder).string(forKey: "stations"))
        XCTAssertEqual(PreferencesStore(folder: folder).string(forKey: "units"), "metric")
    }

    func testTheFileIsOneJSONObjectOfStringsAndNoTemporaryFileStays() throws {
        let store = PreferencesStore(folder: folder)
        try store.set("1", forKey: "a")
        try store.set("two words", forKey: "b")
        let data = try XCTUnwrap(FileManager.default.contents(atPath: store.filePath))
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: data), ["a": "1", "b": "two words"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder), [PreferencesStore.fileName])
    }

    func testAMissingFolderReadsAsNoPreferencesAndIsMadeOnTheFirstSave() throws {
        let nested = path("config/app")
        let store = PreferencesStore(folder: nested)
        XCTAssertNil(store.string(forKey: "anything"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: nested))
        try store.set("value", forKey: "key")
        XCTAssertEqual(PreferencesStore(folder: nested).string(forKey: "key"), "value")
    }

    func testADamagedFileReadsAsNoPreferencesAndIsSetAsideOnTheNextSave() throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let damaged = Data(#"{"key": 1, "#.utf8)
        XCTAssertTrue(FileManager.default.createFile(atPath: path(PreferencesStore.fileName), contents: damaged))
        let store = PreferencesStore(folder: folder)
        XCTAssertNil(store.string(forKey: "key"))
        XCTAssertTrue(store.isDamaged)
        try store.set("new", forKey: "key")
        XCTAssertFalse(store.isDamaged)
        XCTAssertEqual(FileManager.default.contents(atPath: path(PreferencesStore.damagedFileName)), damaged)
        XCTAssertEqual(PreferencesStore(folder: folder).string(forKey: "key"), "new")
    }

    func testAFileOfOtherValuesCountsAsDamaged() throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        XCTAssertTrue(FileManager.default.createFile(atPath: path(PreferencesStore.fileName), contents: Data(#"{"n": 3}"#.utf8)))
        XCTAssertTrue(PreferencesStore(folder: folder).isDamaged)
    }

    func testSettingTheSameValueWritesNothing() throws {
        let store = PreferencesStore(folder: folder)
        try store.set(nil, forKey: "absent")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder))
    }

    func testManyThreadsSetAtOnce() throws {
        let store = PreferencesStore(folder: folder)
        DispatchQueue.concurrentPerform(iterations: 40) { index in
            try? store.set("\(index)", forKey: "key\(index)")
        }
        let reread = PreferencesStore(folder: folder)
        for index in 0..<40 {
            XCTAssertEqual(reread.string(forKey: "key\(index)"), "\(index)")
        }
    }

    // MARK: Places

    func testTheFolderNameIsTheApplicationIDElseTheProgramsName() {
        XCTAssertEqual(AppPlaces.folderName(for: "com.example.tides", programName: "tides"), "com.example.tides")
        XCTAssertEqual(AppPlaces.folderName(for: nil, programName: "tides"), "tides")
        XCTAssertEqual(AppPlaces.folderName(for: "", programName: "tides"), "tides")
    }

    func testTheFolderNameStaysOneFolder() {
        XCTAssertEqual(AppPlaces.folderName(for: "../../etc", programName: "p"), "..-..-etc")
        XCTAssertEqual(AppPlaces.folderName(for: "a\\b:c", programName: "p"), "a-b-c")
        XCTAssertEqual(AppPlaces.folderName(for: "..", programName: "p"), "ActionUI app")
        XCTAssertEqual(AppPlaces.folderName(for: "  ", programName: "p"), "ActionUI app")
        XCTAssertEqual(AppPlaces.folderName(for: " tides\n", programName: "p"), "tides-")
    }

    func testTheProgramsNameHasNoExtension() {
        XCTAssertFalse(AppPlaces.programName.isEmpty)
        XCTAssertFalse(AppPlaces.programName.lowercased().hasSuffix(".exe"))
    }

    func testTheDataFolderIsMade() throws {
        // A folder of this test's own as the base, so nothing outside it is made.
        AppPlaces.applicationID = "made-by-test"
        let environment = environmentBasedIn(folder)
        let expected = try XCTUnwrap(AppPlaces.dataFolderPath(environment: environment))
        XCTAssertEqual(try AppPlaces.dataFolder(environment: environment), expected)
        XCTAssertNotNil(try? FileManager.default.contentsOfDirectory(atPath: expected), "a folder")
    }

    func testTheStoreFollowsTheApplicationID() throws {
        AppPlaces.applicationID = "first.app"
        let first = try XCTUnwrap(AppPreferences.store(environment: environmentBasedIn(folder)))
        AppPlaces.applicationID = "second.app"
        let second = try XCTUnwrap(AppPreferences.store(environment: environmentBasedIn(folder)))
        XCTAssertNotEqual(first.folder, second.folder)
        XCTAssertTrue(second.folder.hasSuffix("second.app"))
    }

    // MARK: Resource files

    func testAResourceFileIsCopiedWithANulAfterItsBytes() throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let file = path("stations.txt")
        try Data("9414290\tSan Francisco\n".utf8).write(to: URL(fileURLWithPath: file))
        let copy = try XCTUnwrap(AppResourceFile.copyBytes(atPath: file))
        defer { free(copy.bytes) }
        XCTAssertEqual(copy.count, 22)
        XCTAssertEqual(String(cString: copy.bytes), "9414290\tSan Francisco\n")

        let empty = path("empty.txt")
        try Data().write(to: URL(fileURLWithPath: empty))
        let none = try XCTUnwrap(AppResourceFile.copyBytes(atPath: empty), "an empty file is a file")
        defer { free(none.bytes) }
        XCTAssertEqual(none.count, 0)
        XCTAssertEqual(none.bytes[0], 0)

        XCTAssertNil(AppResourceFile.copyBytes(atPath: path("missing.txt")))
    }
}
