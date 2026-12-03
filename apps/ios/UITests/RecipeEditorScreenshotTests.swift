// Keep Cooking — recipe-editor screenshot driver (iOS lane)
// apps/ios/UITests/RecipeEditorScreenshotTests.swift
//
// Opens a known seeded recipe ("Weeknight Miso Salmon", seed recipe-01),
// presents the Edit Recipe sheet, and captures the shot two ways:
//   1. XCTAttachment (lifetime .keepAlways) — retrieval never depends on
//      where the test runner's filesystem points; export after the run with:
//        xcrun xcresulttool export attachments --path <Test-*.xcresult> \
//          --output-path /tmp/shot-attachments
//      (the .xcresult path is printed at the end of xcodebuild output).
//   2. Direct host write to /tmp/recipe-editor-ios.png (the UI test bundle
//      executes on the host Mac, so this lands host-side in practice).
// The target is a fixed seed title — not the first sorted row — so the shot
// is deterministic regardless of other data or sort order. Run with:
//   xcodebuild test -project Smidgen.xcodeproj -scheme <TestScheme> \
//     -destination 'platform=iOS Simulator,id=<UDID>' \
//     -only-testing:KeepCookingUITests/RecipeEditorScreenshotTests/testEditRecipeSheet
// Set dark mode first: `xcrun simctl ui <UDID> appearance dark`.

import XCTest

final class RecipeEditorScreenshotTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        // NOTE: for a guaranteed-fresh seed set, uninstall the app first:
        //   xcrun simctl uninstall <UDID> org.smidgen.app
        // (Foundation.Process is unavailable in the iOS-simulator test
        //  bundle, so the reset must happen host-side before this run.)
        // Targeting below is a fixed seed title + search filter, so the
        // shot stays deterministic even with leftover user data around it.
    }

    private func id(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func testEditRecipeSheet() throws {
        let app = XCUIApplication()
        app.launch()

        // Demo seeds are opt-in: load them when the empty state shows.
        if id(app, "load-demo-seeds").waitForExistence(timeout: 5) {
            id(app, "load-demo-seeds").tap()
        }
        let list = id(app, "recipe-list")
        XCTAssertTrue(list.waitForExistence(timeout: 30), "seeded recipe list missing")

        // Open the known seeded recipe (deterministic target: seed
        // recipe-01). Prefer the library search filter; fall back to
        // scrolling the list if the search field is absent.
        let seedTitle = "Weeknight Miso Salmon"
        let searchField = id(app, "library-search-field")
        if searchField.waitForExistence(timeout: 10) {
            searchField.tap()
            searchField.typeText("Miso")
            if app.keyboards.buttons["Search"].waitForExistence(timeout: 5) {
                app.keyboards.buttons["Search"].tap()
            }
        } else {
            print("TEST-DIAG: search field absent; hierarchy:\n\(app.debugDescription)")
        }
        var seedCell = app.cells.containing(.staticText, identifier: seedTitle).firstMatch
        if !seedCell.waitForExistence(timeout: 10) {
            let list = id(app, "recipe-list")
            for _ in 0..<12 where !seedCell.isHittable {
                list.swipeUp()
                seedCell = app.cells.containing(.staticText, identifier: seedTitle).firstMatch
            }
        }
        XCTAssertTrue(seedCell.waitForExistence(timeout: 10), "seeded recipe '\(seedTitle)' missing")
        seedCell.tap()

        let detail = id(app, "recipe-detail-title")
        XCTAssertTrue(detail.waitForExistence(timeout: 30), "recipe detail missing")

        let edit = id(app, "edit-recipe-button")
        XCTAssertTrue(edit.waitForExistence(timeout: 10), "Edit button missing")
        edit.tap()

        let editor = id(app, "recipe-editor")
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "recipe editor sheet missing")
        sleep(2)

        let shot = app.screenshot()

        // Path 1 — result-bundle attachment (runner-filesystem independent,
        // exportable via `xcresulttool export attachments`).
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "recipe-editor-ios"
        attachment.lifetime = .keepAlways
        add(attachment)

        // Path 2 — direct host-side write (the UI test bundle executes on
        // the host Mac, so this lands in host /tmp in practice).
        let data = shot.pngRepresentation
        let url = URL(fileURLWithPath: "/tmp/recipe-editor-ios.png")
        try data.write(to: url)
    }

    /// Regression + PR screenshots for the MainTabs toolbar/favorites work:
    /// the detail toolbar exposes a tappable "..." More menu (Share +
    /// Delete, no dead system overflow), there is no duplicate floating
    /// pin, and the Favorites filter matches the isFavorite flag set by
    /// the toolbar heart (not a "Favorites" category).
    func testMoreMenuFavorites() throws {
        let app = XCUIApplication()
        app.launch()

        let list = id(app, "recipe-list")
        XCTAssertTrue(list.waitForExistence(timeout: 30), "seeded recipe list missing")

        let seedTitle = "Weeknight Miso Salmon"
        let searchField = id(app, "library-search-field")
        if searchField.waitForExistence(timeout: 10) {
            searchField.tap()
            searchField.typeText("Miso")
            if app.keyboards.buttons["Search"].waitForExistence(timeout: 5) {
                app.keyboards.buttons["Search"].tap()
            }
        }
        var seedCell = app.cells.containing(.staticText, identifier: seedTitle).firstMatch
        if !seedCell.waitForExistence(timeout: 10) {
            for _ in 0..<12 where !seedCell.isHittable {
                list.swipeUp()
                seedCell = app.cells.containing(.staticText, identifier: seedTitle).firstMatch
            }
        }
        XCTAssertTrue(seedCell.waitForExistence(timeout: 10), "seeded recipe '\(seedTitle)' missing")
        seedCell.tap()

        let detail = id(app, "recipe-detail-title")
        XCTAssertTrue(detail.waitForExistence(timeout: 30), "recipe detail missing")

        // Toolbar "..." is a real Button + popover presenting the actions
        // directly (a SwiftUI Menu here gets double-wrapped: one tap opens
        // a popover holding a single "More" submenu row — verified by dump).
        let navBar = app.navigationBars.firstMatch
        XCTAssertTrue(navBar.waitForExistence(timeout: 10), "detail nav bar missing")
        var more = id(app, "more-actions-button")
        if !more.waitForExistence(timeout: 10) { more = navBar.buttons["More actions"] }
        XCTAssertTrue(more.exists, "More actions button missing")
        // Sanity: sibling toolbar controls exist (proves the bar rendered).
        XCTAssertTrue(id(app, "edit-recipe-button").exists, "Edit toolbar button missing")
        XCTAssertTrue(id(app, "add-to-list-button").exists, "Add-to-list toolbar button missing")
        more.tap()
        sleep(2)
        if !app.buttons["Share recipe"].exists {
            // print() lands in the runner logs; mirror to /tmp for diagnosis.
            try? app.debugDescription.write(toFile: "/tmp/more-menu-dump.txt", atomically: true, encoding: .utf8)
        }
        XCTAssertTrue(app.buttons["Share recipe"].waitForExistence(timeout: 10), "Share row missing in More popover")
        XCTAssertTrue(app.buttons["Add to tonight's plan"].exists, "Plan row missing in More popover")
        XCTAssertTrue(app.buttons["Delete recipe"].waitForExistence(timeout: 10), "Delete row missing in More popover")
        shot(app, "more-menu")
        // Delete row arms the confirmation dialog; Cancel leaves the recipe.
        app.buttons["Delete recipe"].tap()
        XCTAssertTrue(id(app, "confirm-delete-recipe-button").waitForExistence(timeout: 10), "delete confirm missing")
        app.buttons["Cancel"].tap()
        // Dismiss the popover by tapping the detail title, then continue.
        app.staticTexts["Weeknight Miso Salmon"].firstMatch.tap()
        XCTAssertFalse(app.buttons["Share recipe"].waitForExistence(timeout: 3), "More popover did not dismiss")

        // No duplicate floating pin — timer is the only floating button.
        XCTAssertTrue(id(app, "floating-timer-button").waitForExistence(timeout: 10), "floating timer missing")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pin favorite'")).count, 0,
            "duplicate floating pin still present")
        shot(app, "detail")

        // Favorite via the toolbar heart (idempotent across reruns).
        if app.buttons["Add to favorites"].waitForExistence(timeout: 5) {
            app.buttons["Add to favorites"].tap()
        }
        XCTAssertTrue(app.buttons["Remove from favorites"].waitForExistence(timeout: 10), "favorite toggle did not stick")

        // Back to the list, filter to Favorites: the seed must appear.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(id(app, "recipe-list").waitForExistence(timeout: 30), "recipe list missing after back")
        let pill = id(app, "filter-pill")
        XCTAssertTrue(pill.waitForExistence(timeout: 10), "filter pill missing")
        pill.tap()
        let favRow = id(app, "filter-row-favorites")
        XCTAssertTrue(favRow.waitForExistence(timeout: 10), "Favorites filter row missing")
        favRow.tap()
        // Selecting a row applies the filter and dismisses the sheet.
        XCTAssertFalse(favRow.waitForExistence(timeout: 3), "filter sheet did not dismiss after selection")
        let favCell = app.cells.containing(.staticText, identifier: seedTitle).firstMatch
        XCTAssertTrue(favCell.waitForExistence(timeout: 10), "favorited recipe missing under Favorites filter")
        shot(app, "favorites")
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        sleep(1)
        let s = app.screenshot()
        let attachment = XCTAttachment(screenshot: s)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        try? s.pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/\(name).png"))
    }
}
