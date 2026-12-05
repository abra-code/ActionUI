// Examples/ShoppingList/apple/ShoppingListUITests/ShoppingListUITests.swift
//
// Drives the app in the iOS simulator: every tap and keystroke here reaches the Rust handlers
// (../../rust/src/guest.rs). Each run uses a new item name and deletes it at the end, so the list the
// app keeps between runs is left as it was.

import XCTest

final class ShoppingListUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testAddKeepRenameAndDelete() {
        let app = XCUIApplication()
        app.launch()
        let name = "Apples \(Int.random(in: 1000...9999))"
        let renamed = "Pears \(Int.random(in: 1000...9999))"

        // Add: the field and the button run the Rust handler for item.add.
        let field = app.textFields["New item"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap()
        field.typeText(name)
        app.buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "New item", "the Rust handler empties the field (its placeholder shows)")

        // Lifecycle: the Rust handlers write the status line.
        let status = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Became active 1 time.")).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5))

        // Kept between runs: the Rust code saves the list as a preference.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 15))

        // Rename in the sheet the Rust code opens for the tapped row.
        app.staticTexts[name].tap()
        let nameField = app.textFields["Name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        XCTAssertEqual(nameField.value as? String, name, "the Rust handler fills the sheet's field")
        nameField.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        nameField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: name.count + 2) + renamed)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[renamed].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts[name].exists)

        // Delete.
        app.staticTexts[renamed].tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5))
        app.buttons["Delete"].tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.staticTexts[renamed])
        wait(for: [gone], timeout: 5)
    }
}
