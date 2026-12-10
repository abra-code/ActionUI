// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  ActionUIApp+Resources.swift
//
//  The app's folders and resource files (ActionUIApp.h) on Apple systems, for app logic in another language:
//  the resource folder, the data folder, and a resource file's bytes. The AppKit host
//  (ActionUIAppKitApplication) and the SwiftUI App shell (ActionUISwiftUIApplication) each have this same
//  file: an app links one of the two, so a change goes in both. Any thread: FileManager, Bundle and the
//  resource folder are safe from any thread.
//

import Foundation
import ActionUI

/// The folder actionUIAppSetResourceFolder set, else the app bundle's resources. Free with
/// actionUIFreeString.
@c
public func actionUIAppGetResourceFolder() -> UnsafeMutablePointer<CChar>? {
    guard let folder = ActionUIResourceFolder.path ?? Bundle.main.resourcePath else { return nil }
    return strdup(folder)
}

/// A folder for the app's own files, made if needed (see ActionUIApp.h). Free with actionUIFreeString.
@c
public func actionUIAppGetDataFolder() -> UnsafeMutablePointer<CChar>? {
    do {
        var folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)
        #if os(macOS)
        // Outside an app sandbox Application Support is the user's, shared by every program: a folder of the
        // app's own in it. In a sandbox it is in the app's container already.
        if ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] == nil {
            folder.appendPathComponent(Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName)
        }
        #endif
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return strdup(folder.path)
    } catch {
        let message = "actionUIAppGetDataFolder: the app's data folder could not be made: \(error)"
        Task { @MainActor in ActionUIModel.shared.logger.log(message, .warning) }
        return nil
    }
}

/// The bytes of a file among the app's resources, by its name with its extension: the resource folder,
/// then the bundle (see ActionUIApp.h). A NUL follows them, so actionUIFreeString frees them; *outLength
/// is their count without it. NULL (and *outLength 0) when there is no such file or it cannot be read.
@c
public func actionUIAppReadResource(_ name: UnsafePointer<CChar>?,
                                    _ outLength: UnsafeMutablePointer<Int>?) -> UnsafeMutablePointer<CChar>? {
    outLength?.pointee = 0
    guard let name, name.pointee != 0 else { return nil }
    let resource = String(cString: name)
    // A name, not a path: Bundle.main.path(forResource:) keeps "..", so a path could reach any file.
    guard !resource.contains("/") else { return nil }
    guard let path = ActionUIResourceFolder.file(resource) ?? Bundle.main.path(forResource: resource, ofType: nil),
          let data = FileManager.default.contents(atPath: path) else {
        return nil
    }
    guard let bytes = malloc(data.count + 1)?.assumingMemoryBound(to: CChar.self) else { return nil }
    data.withUnsafeBytes { source in
        if let base = source.baseAddress {
            memcpy(bytes, base, data.count)
        }
    }
    bytes[data.count] = 0
    outLength?.pointee = data.count
    return bytes
}
