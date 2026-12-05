// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  AppPreferences+Linux.swift
//
//  The preferences file's Linux part: rename(2), which replaces the old file in one step.
//

import Glibc

extension PreferencesStore {
    /// Renames `source` to `destination`, replacing a file there, in one step.
    static func replace(_ destination: String, with source: String) throws {
        let status = rename(source, destination)
        guard status == 0 else { throw StoreError.notRenamed(source, Int(errno)) }
    }

    static func join(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("/") ? folder + name : folder + "/" + name
    }
}
