// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  AppPlaces+Windows.swift
//
//  The app's folders on Windows: %LOCALAPPDATA%\<name> for both its own files and its preferences
//  (not the registry, and not ApplicationData's settings, which only a packaged app has).
//

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

extension AppPlaces {
    /// The running program's name, without ".exe".
    public static var programName: String {
        let name = ProcessInfo.processInfo.processName
        return name.lowercased().hasSuffix(".exe") ? String(name.dropLast(4)) : name
    }

    /// The folder of the app's own files; nil when %LOCALAPPDATA% is not set. Not made: dataFolder()
    /// makes it.
    public static func dataFolderPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        localAppDataFolder(environment: environment)
    }

    /// The folder of the app's preferences, the same as dataFolderPath; nil when %LOCALAPPDATA% is not
    /// set. Not made: the preferences make it when they first save.
    public static func configFolderPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        localAppDataFolder(environment: environment)
    }

    /// Why dataFolderPath and configFolderPath can be nil (PlacesError.unknown).
    static let unknownFolderDescription = "%LOCALAPPDATA% is not set"

    private static func localAppDataFolder(environment: [String: String]) -> String? {
        // Environment names are not case-sensitive on Windows.
        guard let base = environment.first(where: { $0.key.uppercased() == "LOCALAPPDATA" })?.value,
              !base.isEmpty else { return nil }
        return base.hasSuffix("\\") ? base + folderName : base + "\\" + folderName
    }
}
