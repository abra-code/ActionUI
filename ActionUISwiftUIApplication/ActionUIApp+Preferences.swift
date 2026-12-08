// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  ActionUIApp+Preferences.swift
//
//  The app's preferences (ActionUIApp.h) on Apple systems, for app logic in another language; its folders
//  and resource files are in ActionUIApp+Resources.swift. The AppKit host (ActionUIAppKitApplication) and the
//  SwiftUI App shell (ActionUISwiftUIApplication) each have this same file: an app links one of the two, so
//  a change goes in both. Any thread: UserDefaults is safe from any thread.
//
//  UserDefaults is a required-reason API: PrivacyInfo.xcprivacy beside this file declares it (C56D.1, a
//  library that wraps it for the app and uses it only when the app calls).
//

import Foundation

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
