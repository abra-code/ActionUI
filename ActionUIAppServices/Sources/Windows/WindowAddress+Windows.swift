// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  WindowAddress+Windows.swift
//
//  Paths on Windows, for WindowAddress. An absolute path is a drive path ("C:\docs\a.json",
//  "C:/docs/a.json", and "C:a.json", relative to that drive's current folder), a path from the current
//  drive's root ("\docs\a.json", "/docs/a.json"), or a network path ("\\server\share\a.json"). The app's
//  own code passes the address, so a network path is opened as given, as it was before names were looked up.
//

extension WindowAddress {
    static func isAbsolutePath(_ address: String) -> Bool {
        if address.hasPrefix("\\") || address.hasPrefix("/") {
            return true
        }
        let scalars = Array(address.unicodeScalars.prefix(2))
        return scalars.count == 2 && scalars[0].isASCII && scalars[0].properties.isAlphabetic && scalars[1] == ":"
    }

    /// `name` (a name or a relative path, with "\" or "/") in `folder`.
    static func joined(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("\\") || folder.hasSuffix("/") ? folder + name : folder + "\\" + name
    }
}
