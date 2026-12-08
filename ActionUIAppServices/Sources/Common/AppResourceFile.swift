// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  AppResourceFile.swift
//
//  The bytes of one of the app's resource files, as the app layer's actionUIAppReadResource gives them on
//  Linux and Windows: in memory from the C runtime's malloc, with a NUL after them, so actionUIFreeString
//  (free) releases them. Which file it is (the resource folder, the name checks) is each system's app
//  layer's to decide; this only reads the path it found. Any thread.
//

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
#if canImport(Glibc)
import Glibc
#elseif canImport(ucrt)
import ucrt
#endif

public enum AppResourceFile {
    /// The bytes of the file at `path`, then a NUL, in memory from malloc, and their count without the NUL;
    /// nil when the file cannot be read or the memory cannot be had.
    public static func copyBytes(atPath path: String) -> (bytes: UnsafeMutablePointer<CChar>, count: Int)? {
        guard let data = FileManager.default.contents(atPath: path),
              let bytes = malloc(data.count + 1)?.assumingMemoryBound(to: CChar.self) else {
            return nil
        }
        data.withUnsafeBytes { source in
            if let base = source.baseAddress {
                memcpy(bytes, base, data.count)
            }
        }
        bytes[data.count] = 0
        return (bytes, data.count)
    }
}
