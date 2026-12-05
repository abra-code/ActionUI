// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  AppPreferences+Windows.swift
//
//  The preferences file's Windows part: MoveFileExW, which replaces the old file in one step and, with
//  MOVEFILE_WRITE_THROUGH, returns once the move is on the disk.
//

import WinSDK

extension PreferencesStore {
    /// Renames `source` to `destination`, replacing a file there, in one step.
    static func replace(_ destination: String, with source: String) throws {
        let moved = source.withCString(encodedAs: UTF16.self) { from in
            destination.withCString(encodedAs: UTF16.self) { to in
                MoveFileExW(from, to, DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH))
            }
        }
        guard moved else { throw StoreError.notRenamed(source, Int(GetLastError())) }
    }

    static func join(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("\\") || folder.hasSuffix("/") ? folder + name : folder + "\\" + name
    }
}
