// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  ActionUIApp+Preferences.swift
//
//  The app's preferences, folders and resource files (ActionUIApp.h) on Apple systems, for app logic in another
//  language. The AppKit host (ActionUIAppKitApplication) and the SwiftUI App shell
//  (ActionUISwiftUIApplication) each have this same file: an app links one of the two, so a change goes
//  in both. Any thread: UserDefaults, FileManager and the resource folder are safe from any thread.
//
//  UserDefaults is a required-reason API: PrivacyInfo.xcprivacy beside this file declares it (C56D.1, a
//  library that wraps it for the app and uses it only when the app calls).
//

import Foundation
import ActionUI

/// A preference by key (see ActionUIApp.h); NULL when there is none. Free with actionUIFreeString.
@c
public func actionUIAppGetPreference(_ key: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    guard let key, key.pointee != 0 else { return nil }
    guard let value = UserDefaults.standard.string(forKey: String(cString: key)) else { return nil }
    return strdup(value)
}

/// Sets a preference, or removes it when value is NULL; false for a NULL or empty key.
@c
public func actionUIAppSetPreference(_ key: UnsafePointer<CChar>?, _ value: UnsafePointer<CChar>?) -> Bool {
    guard let key, key.pointee != 0 else { return false }
    let name = String(cString: key)
    if let value {
        UserDefaults.standard.set(String(cString: value), forKey: name)
    } else {
        UserDefaults.standard.removeObject(forKey: name)
    }
    return true
}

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
