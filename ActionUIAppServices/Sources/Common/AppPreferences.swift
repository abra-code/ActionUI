// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  AppPreferences.swift
//
//  The app's preferences on Linux and Windows, for the app layer's actionUIAppGetPreference and
//  actionUIAppSetPreference: strings by key, kept in preferences.json in the app's config folder
//  (AppPlaces.configFolderPath) as one JSON object of strings.
//
//  - The file is read once, when a preference is first asked for or set, then kept in memory behind a
//    lock: any thread.
//  - Each change writes the whole file: a temporary file in the same folder, then a rename over the old
//    one, so a crash leaves the old file or the new one, never half of one. The folder is made then.
//  - A file that is not a JSON object of strings (damaged, written by hand, or not readable) reads as no preferences;
//    the next change first renames it to preferences.json.damaged, so nothing is lost to the overwrite.
//  - One process per file: two processes of one app that both change preferences keep the last one's
//    whole file.
//  - The application ID decides the folder (AppPlaces): a change of it opens the other folder's file.
//
//  This file is what both systems share. Each system's own part, in Linux/ or Windows/ (the package builds
//  one of them), gives replace (the rename over the old file: rename(2) on Linux, MoveFileExW on
//  Windows) and join.
//

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import Synchronization

/// One preferences file, read once and then kept in memory. Any thread.
public final class PreferencesStore: Sendable {
    public static let fileName = "preferences.json"
    public static let damagedFileName = "preferences.json.damaged"

    /// The folder the file is in.
    public let folder: String
    private let state = Mutex<State>(State())

    private struct State {
        var values: [String: String] = [:]
        var loaded = false
        /// The file was there but held no JSON object of strings; it is set aside at the next save.
        var damaged = false
        /// takeDamageReport answered true once.
        var damageReported = false
    }

    public init(folder: String) {
        self.folder = folder
    }

    public var filePath: String { Self.join(folder, Self.fileName) }

    /// The preference `key`; nil when there is none.
    public func string(forKey key: String) -> String? {
        state.withLock { state in
            load(&state)
            return state.values[key]
        }
    }

    /// Sets the preference `key` to `value`, or removes it when `value` is nil, and saves the file. The
    /// value stays set in memory when the save fails.
    /// - Throws: the error writing the file (or setting a damaged one aside).
    public func set(_ value: String?, forKey key: String) throws {
        try state.withLock { state in
            load(&state)
            guard state.values[key] != value else { return }
            state.values[key] = value
            try save(&state)
        }
    }

    /// Whether the file was found damaged and not yet set aside: a host may log it.
    public var isDamaged: Bool {
        state.withLock { state in
            load(&state)
            return state.damaged
        }
    }

    /// True the first time it is asked after the file was found damaged, so a host logs it once.
    public func takeDamageReport() -> Bool {
        state.withLock { state in
            load(&state)
            guard state.damaged, !state.damageReported else { return false }
            state.damageReported = true
            return true
        }
    }

    private func load(_ state: inout State) {
        guard !state.loaded else { return }
        state.loaded = true
        guard let data = FileManager.default.contents(atPath: filePath) else {
            // There but not readable (no permission; on Windows, held open by another program): set it
            // aside like a damaged one rather than overwrite it with only the next change.
            state.damaged = FileManager.default.fileExists(atPath: filePath)
            return
        }
        if let values = try? JSONDecoder().decode([String: String].self, from: data) {
            state.values = values
        } else {
            state.damaged = true
        }
    }

    private func save(_ state: inout State) throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        if state.damaged {
            try Self.replace(Self.join(folder, Self.damagedFileName), with: filePath)
            state.damaged = false
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state.values)
        let temporary = Self.join(folder, ".\(Self.fileName).\(ProcessInfo.processInfo.processIdentifier).tmp")
        guard FileManager.default.createFile(atPath: temporary, contents: data) else {
            throw StoreError.notWritten(temporary)
        }
        do {
            try Self.replace(filePath, with: temporary)
        } catch {
            try? FileManager.default.removeItem(atPath: temporary)
            throw error
        }
    }

    public enum StoreError: Error, CustomStringConvertible {
        case notWritten(String)
        case notRenamed(String, Int)

        public var description: String {
            switch self {
            case .notWritten(let path): "\(path) could not be written"
            case .notRenamed(let path, let code): "\(path) could not be renamed (error \(code))"
            }
        }
    }

}

/// The app's preferences: the store of the config folder AppPlaces names now. Any thread.
public enum AppPreferences {
    private static let current = Mutex<PreferencesStore?>(nil)

    /// The store of the app's config folder; nil when the system does not say where it is.
    public static var store: PreferencesStore? { store() }

    /// The store of the config folder AppPlaces names with `environment`.
    static func store(environment: [String: String] = ProcessInfo.processInfo.environment) -> PreferencesStore? {
        guard let folder = AppPlaces.configFolderPath(environment: environment) else { return nil }
        return current.withLock { current in
            if let store = current, store.folder == folder {
                return store
            }
            let store = PreferencesStore(folder: folder)
            current = store
            return store
        }
    }
}
