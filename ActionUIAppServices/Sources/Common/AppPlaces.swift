// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  AppPlaces.swift
//
//  The folders an app keeps its own files in on Linux and Windows, for the app layer's
//  actionUIAppGetDataFolder and for the preferences (AppPreferences). Each is named after the app
//  (folderName): the application ID the app layer passes on, else the program's name.
//
//  This file is what both systems share. Each system's own part, in Linux/ or Windows/ (the package
//  builds one of them), gives programName, dataFolderPath, configFolderPath and
//  unknownFolderDescription:
//  - Linux, as the XDG Base Directory specification says: data in $XDG_DATA_HOME/<name> (by default
//    ~/.local/share/<name>), preferences in $XDG_CONFIG_HOME/<name> (by default ~/.config/<name>).
//  - Windows: %LOCALAPPDATA%\<name> for both (not the registry, and not ApplicationData's settings,
//    which only a packaged app has).
//
//  Any thread. Nothing here depends on ActionUI or on Linux or Windows types, so the Apple app layers
//  could use the same interface.
//

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import Synchronization

public enum AppPlaces {
    /// The application ID the folders are named after; nil: the program's name. The app layer sets it
    /// whenever its application ID changes.
    public static var applicationID: String? {
        get { storedApplicationID.withLock { $0 } }
        set { storedApplicationID.withLock { $0 = newValue } }
    }
    private static let storedApplicationID = Mutex<String?>(nil)

    /// The name of the app's folders: the application ID, else `programName`, made a single plain
    /// folder name (folderName(for:)).
    public static var folderName: String {
        folderName(for: applicationID, programName: programName)
    }

    /// `applicationID` (when it is not empty), else `programName`, as one plain folder name: a path
    /// separator, a drive or stream colon or a control character becomes "-", and a name that is then
    /// empty, "." or ".." becomes "ActionUI app".
    public static func folderName(for applicationID: String?, programName: String) -> String {
        let given = applicationID.flatMap { $0.isEmpty ? nil : $0 } ?? programName
        let plain = String(given.unicodeScalars.map { scalar -> Character in
            scalar == "/" || scalar == "\\" || scalar == ":" || scalar.properties.generalCategory == .control
                ? "-" : Character(scalar)
        })
        let trimmed = String(plain.drop(while: \.isWhitespace).reversed().drop(while: \.isWhitespace).reversed())
        return trimmed.isEmpty || trimmed == "." || trimmed == ".." ? "ActionUI app" : trimmed
    }

    /// The folder of the app's own files, made if needed.
    /// - Throws: PlacesError.unknown when the system does not say where, or the error making it.
    public static func dataFolder(environment: [String: String] = ProcessInfo.processInfo.environment) throws -> String {
        guard let path = dataFolderPath(environment: environment) else { throw PlacesError.unknown }
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    public enum PlacesError: Error, CustomStringConvertible {
        case unknown

        public var description: String { AppPlaces.unknownFolderDescription }
    }
}
