// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  AppPlaces+Linux.swift
//
//  The app's folders on Linux, as the XDG Base Directory specification says: data in
//  $XDG_DATA_HOME/<name> (by default ~/.local/share/<name>), preferences in $XDG_CONFIG_HOME/<name> (by
//  default ~/.config/<name>). A relative XDG_DATA_HOME or XDG_CONFIG_HOME is ignored, as the
//  specification says.
//

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

extension AppPlaces {
    /// The running program's name.
    public static var programName: String {
        ProcessInfo.processInfo.processName
    }

    /// The folder of the app's own files; nil when there is no home folder. Not made: dataFolder()
    /// makes it.
    public static func dataFolderPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        xdgFolder("XDG_DATA_HOME", default: ".local/share", environment: environment)
    }

    /// The folder of the app's preferences; nil when there is no home folder. Not made: the
    /// preferences make it when they first save.
    public static func configFolderPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        xdgFolder("XDG_CONFIG_HOME", default: ".config", environment: environment)
    }

    /// Why dataFolderPath and configFolderPath can be nil (PlacesError.unknown).
    static let unknownFolderDescription = "there is no home folder"

    private static func xdgFolder(_ variable: String, default relative: String, environment: [String: String]) -> String? {
        if let base = environment[variable], base.hasPrefix("/") {
            return join(base, folderName)
        }
        guard let home = environment["HOME"].flatMap({ $0.isEmpty ? nil : $0 })
                ?? FileManager.default.homeDirectoryForCurrentUser.path.nonEmpty else { return nil }
        return join(join(home, relative), folderName)
    }

    private static func join(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("/") ? folder + name : folder + "/" + name
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
