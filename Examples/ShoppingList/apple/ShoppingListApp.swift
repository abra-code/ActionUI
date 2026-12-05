// Examples/ShoppingList/apple/ShoppingListApp.swift
//
// The whole Swift side of the example. The app logic is Rust (../rust):
// - ActionUIGuestApp.start calls the Rust start function, shopping_list_start, from the App's init. It is
//   declared in ../rust/include/shopping_list.h, this target's bridging header.
// - The start function registers the Rust handlers and opens the window from ShoppingList.json.
// - ActionUIGuestScene shows the windows the Rust code opens and reports the app's lifecycle to it.

import SwiftUI
import ActionUISwiftUIApplication

@main
struct ShoppingListApp: App {
    init() {
        ActionUIGuestApp.start(shopping_list_start)
    }

    var body: some Scene {
        ActionUIGuestScene()
    }
}
