// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  WindowAddress+Linux.swift
//
//  Paths on Linux, for WindowAddress: an absolute path starts with "/".
//

extension WindowAddress {
    static func isAbsolutePath(_ address: String) -> Bool {
        address.hasPrefix("/")
    }

    /// Never: a name in a Linux folder is a file, not a device (on Windows "NUL" is one, namesDevice).
    static func namesDevice(_ name: String) -> Bool {
        false
    }

    /// `name` (a name or a relative path) in `folder`.
    static func joined(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("/") ? folder + name : folder + "/" + name
    }
}
