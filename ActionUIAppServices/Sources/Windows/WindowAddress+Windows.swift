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

    /// Whether `name` (a name or a relative path) names a Windows device in any of its parts: CON, PRN,
    /// AUX, NUL, COM1 to COM9 and LPT1 to LPT9 (also with a superscript 1, 2 or 3), CONIN$ or CONOUT$,
    /// in any case, with any extension and with trailing spaces. Windows opens such a name as the device
    /// in any folder ("C:\app\NUL.json" is the NUL device), so it is no resource. This refuses more than
    /// any one Windows opens as a device, never less: COM0 and LPT0 too; every part, where Windows looks
    /// at the last; the extension rule of Windows 10, where Windows 11 opens "COM1.json" as a file.
    static func namesDevice(_ name: String) -> Bool {
        let parts = name.split(whereSeparator: { $0 == "\\" || $0 == "/" })
        return parts.contains { part in
            var base = String(part.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            while base.hasSuffix(" ") {
                base.removeLast()
            }
            base = base.uppercased()
            if ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"].contains(base) {
                return true
            }
            guard base.hasPrefix("COM") || base.hasPrefix("LPT") else {
                return false
            }
            let number = base.unicodeScalars.dropFirst(3)
            guard number.count == 1, let digit = number.first else {
                return false
            }
            // The digits, and the superscripts 1, 2 and 3 (U+00B9, U+00B2, U+00B3).
            return ("0"..."9").contains(digit) || digit.value == 0xB9 || digit.value == 0xB2 || digit.value == 0xB3
        }
    }

    /// `name` (a name or a relative path, with "\" or "/") in `folder`.
    static func joined(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("\\") || folder.hasSuffix("/") ? folder + name : folder + "\\" + name
    }
}
