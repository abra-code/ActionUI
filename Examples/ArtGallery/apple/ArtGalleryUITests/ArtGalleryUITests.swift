// The walk through the gallery, upright and on its side, on whichever simulator runs it: a phone, a tablet or a
// foldable. It uses the museum's live service. The pictures it takes are kept with the test's results.

import XCTest

@MainActor
final class ArtGalleryUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launch()
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
    }

    func testWalkUpright() throws { try walk(name: "upright") }

    func testWalkOnItsSide() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        try walk(name: "side")
    }

    /// Turning the device while a painting is open keeps that painting.
    func testTurningKeepsThePainting() throws {
        try openFirst()
        app.buttons["Next"].tap()
        let title = app.staticTexts["painting.title"].label
        XCUIDevice.shared.orientation = .landscapeLeft
        let same = app.staticTexts.matching(identifier: "painting.title").matching(NSPredicate(format: "label == %@", title))
        XCTAssertTrue(same.firstMatch.waitForExistence(timeout: 10))
        picture("turned")
    }

    /// The slideshow moves on by itself, and its button stops it.
    func testSlideshow() throws {
        try openFirst()
        let title = app.staticTexts["painting.title"].label
        app.buttons["Slideshow"].tap()
        picture("upright-4-slideshow", after: 1)
        let other = app.staticTexts.matching(identifier: "painting.title").matching(NSPredicate(format: "label != %@", title))
        XCTAssertTrue(other.firstMatch.waitForExistence(timeout: 14))
        app.buttons["Slideshow"].tap()
        let stopped = app.staticTexts["painting.title"].label
        Thread.sleep(forTimeInterval: 10)
        XCTAssertEqual(app.staticTexts["painting.title"].label, stopped)
    }

    /// The wall and the painting page are loaded afresh each time they come back into view: going back still shows
    /// the wall, and opening a painting again still shows it, not an empty page.
    func testOpenAgain() throws {
        try openFirst()
        let filled = app.staticTexts.matching(identifier: "painting.title").matching(NSPredicate(format: "label != ' ' AND label != ''"))
        XCTAssertTrue(filled.firstMatch.waitForExistence(timeout: 10))
        let title = filled.firstMatch.label
        app.buttons["BackButton"].firstMatch.tap()
        try openFirst()
        let same = app.staticTexts.matching(identifier: "painting.title").matching(NSPredicate(format: "label == %@", title))
        XCTAssertTrue(same.firstMatch.waitForExistence(timeout: 10), "now '\(app.staticTexts["painting.title"].label)'")
        picture("again")
    }

    private func walk(name: String) throws {
        XCTAssertTrue(app.staticTexts["A Walk Through the Gallery"].waitForExistence(timeout: 20))
        XCTAssertTrue(firstPicture.waitForExistence(timeout: 30))
        picture("\(name)-1-wall", after: 6)
        firstPicture.tap()
        XCTAssertTrue(app.buttons["Next"].waitForExistence(timeout: 10))
        picture("\(name)-2-painting", after: 4)
        app.buttons["Next"].tap()
        picture("\(name)-3-next", after: 4)
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["A Walk Through the Gallery"].waitForExistence(timeout: 10))
    }

    private func openFirst() throws {
        XCTAssertTrue(firstPicture.waitForExistence(timeout: 30))
        firstPicture.tap()
        XCTAssertTrue(app.buttons["Next"].waitForExistence(timeout: 10))
    }

    private var firstPicture: XCUIElement { app.buttons["wall.picture"].firstMatch }

    private func picture(_ name: String, after seconds: TimeInterval = 2) {
        Thread.sleep(forTimeInterval: seconds)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
