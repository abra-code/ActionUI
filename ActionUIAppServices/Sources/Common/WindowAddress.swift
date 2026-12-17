// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  WindowAddress.swift
//
//  What the app layer's actionUIAppLoadAndPresentWindow opens on Linux and Windows, as the Apple hosts
//  read it (the AppKit host's windowURL, the SwiftUI App shell's guestWindowURL): an address with a
//  scheme as it is, an absolute path as a file, else the name (or relative path) of a file among the
//  app's resources. App logic that is the same on every system (a Rust or C guest) opens its window by
//  name ("Root.json").
//
//  Only a JSON file in the app's resource folder can add WindowGroup commands to the menu. That folder
//  is the one the host set, else the program's folder (on Linux Contents/Resources for a program in
//  Contents/Linux of the macOS layout, AppBundle). If the host set a resource folder, a JSON file
//  opened by name from the program's folder still opens, but its commands are left out, with a
//  warning. On Windows the same holds for the program's Resources folder. A Python or Node.js script
//  runs in an interpreter, so its program's folder is the interpreter's: keep the script's JSON files
//  in the resource folder it sets.
//
//  A name that matches only a folder, or nothing, opens no window and logs an error. The Apple hosts
//  show a window with the error instead.
//
//  This file is what both systems share. Each system's own part, in Linux/ or Windows/ (the package
//  builds one of them), gives isAbsolutePath, namesDevice (always false on Linux) and joined:
//  - Linux: a path that starts with "/".
//  - Windows: a drive path ("C:\docs\a.json", "C:/docs/a.json"), a path from the current drive's root
//    ("\docs\a.json"), or a network path ("\\server\share\a.json").
//
//  Any thread. Nothing here depends on ActionUI: the host passes its resource folders.
//

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

public enum WindowAddress {
    /// The address or path to load for `address`: `address` itself when it is an absolute path
    /// (isAbsolutePath) or has a scheme ("https://...", "file:///..."); else the path of the regular file
    /// `address` names in the first of `resourceFolders` that has one. nil for an empty address, a Windows
    /// device name (namesDevice), or a name none of them has. A relative path is not looked up in the
    /// current folder.
    public static func resolve(_ address: String, resourceFolders: [String]) -> String? {
        // A path first: on Windows "C:\docs" would otherwise read as the scheme "C".
        if isAbsolutePath(address) || hasScheme(address) {
            return address
        }
        // A name Windows opens as a device (NUL, COM1) is no file among the resources.
        guard !address.isEmpty, !namesDevice(address) else {
            return nil
        }
        for folder in resourceFolders where !folder.isEmpty {
            let candidate = joined(folder, address)
            if isRegularFile(candidate) {
                return candidate
            }
        }
        return nil
    }

    /// Whether `address` starts with a URL scheme followed by ":" (RFC 3986: a letter, then letters, digits,
    /// "+", "-" or "."). Judged from the text alone, so a name with spaces or other characters a URL
    /// cannot hold is still a name.
    static func hasScheme(_ address: String) -> Bool {
        guard let colon = address.firstIndex(of: ":") else {
            return false
        }
        let scheme = address[..<colon].unicodeScalars
        guard let first = scheme.first, first.isASCII, first.properties.isAlphabetic else {
            return false
        }
        return scheme.allSatisfy { scalar in
            scalar.isASCII && (scalar.properties.isAlphabetic || ("0"..."9").contains(scalar)
                || scalar == "+" || scalar == "-" || scalar == ".")
        }
    }

    /// Whether a regular file (not a folder) is at `path`.
    static func isRegularFile(_ path: String) -> Bool {
        var isFolder = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && !isFolder
    }
}
