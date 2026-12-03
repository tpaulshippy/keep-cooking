// Keep Cooking — PASS 2 demo drivers
// apps/ios/UITests/DemoFlowsUITests.swift
//
// Deterministic drivers for the three screen recordings (run while
// `xcrun simctl io booted recordVideo` captures). Each test pauses ~1s at
// key beats so the MP4 is watchable. No backend: everything is local.

import XCTest

final class DemoFlowsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    /// Waits until the element no longer exists (DisclosureGroup collapse, sheet dismiss).
    private func waitGone(_ element: XCUIElement, _ message: String, timeout: TimeInterval = 5) {
        let exp = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: element)
        let result = XCTWaiter().wait(for: [exp], timeout: timeout)
        XCTAssertEqual(result, .completed, message)
    }

    /// Any element carrying the given accessibility identifier.
    private func id(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func wait(_ element: XCUIElement, _ message: String, timeout: TimeInterval = 30) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), message)
    }

    /// Demo seeds are opt-in: fresh installs show an empty library with a
    /// "Load demo recipes" button. Tap it when the test needs seeded data.
    /// Fast when seeds already exist (returns as soon as the list appears);
    /// loads them when the empty state shows.
    private func ensureDemoSeeds(_ app: XCUIApplication) {
        if id(app, "recipe-list").waitForExistence(timeout: 10) { return }
        wait(id(app, "load-demo-seeds"), "demo seeds opt-in missing")
        id(app, "load-demo-seeds").tap()
        wait(id(app, "recipe-list"), "seeded recipe list missing")
    }

    /// Open the drawer and choose a section row
    /// (identifiers: drawer-recipes, drawer-plan, drawer-lists, …).
    private func goDrawer(_ app: XCUIApplication, _ row: String) {
        let hamburger = app.buttons["drawer-hamburger"]
        wait(hamburger, "drawer hamburger missing")
        hamburger.tap()
        let dest = id(app, row)
        wait(dest, "\(row) drawer row missing")
        dest.tap()
    }

    /// Conditional tap for the sibling lane's delete confirmation dialog
    /// (accessibility id "shop-confirm-delete"): taps it when it appears so
    /// the test passes with or without the dialog.
    private func confirmDeleteIfPresent(_ app: XCUIApplication) {
        let dialogConfirm = app.buttons["shop-confirm-delete"]
        if dialogConfirm.waitForExistence(timeout: 2) {
            dialogConfirm.tap()
        }
    }

    // MARK: 1 — offline-launch: fresh install starts empty; demos are opt-in.

    func testOfflineLaunch() throws {
        let app = XCUIApplication()
        app.launch()

        // Drawer shell launches into Recipes with no tab bar. Fresh installs
        // show the empty state (demo seeds are opt-in, never auto-loaded);
        // shared simulators may already have seeds from an earlier test.
        XCTAssertEqual(app.tabBars.count, 0, "drawer shell must not show a tab bar")
        if id(app, "load-demo-seeds").waitForExistence(timeout: 5) {
            XCTAssertFalse(id(app, "recipe-list").exists, "fresh install should start empty")
            id(app, "load-demo-seeds").tap()
        }
        wait(id(app, "recipe-list"), "seeded recipe list missing")
        XCTAssertGreaterThan(app.cells.count + app.buttons.count, 3,
            "expected seeded recipes")
        // Drawer opens over content and lists sections.
        let hamburger = app.buttons["drawer-hamburger"]
        wait(hamburger, "drawer hamburger missing")
        hamburger.tap()
        wait(id(app, "drawer-recipes"), "drawer recipes row missing")
        app.buttons["Dismiss navigation menu"].tap()
        sleep(2)

        // Kill + relaunch: the list persists (SwiftData, offline-first).
        app.terminate()
        sleep(1)
        app.launch()
        wait(id(app, "recipe-list"), "recipe list missing after relaunch")
        sleep(2)
    }

    // MARK: 2 — ingest-save: paste → Parse → Save (OCR, fully local, ≤3 taps).

    func testIngestSave() throws {
        let app = XCUIApplication()
        app.launch()

        ensureDemoSeeds(app)
        // Single + lives in the shell top bar (quick-add): Clip / Scan / Caption.
        let add = id(app, "quick-add-button")
        wait(add, "quick-add button missing")
        add.tap()
        let scan = app.buttons["Scan cookbook"]
        wait(scan, "Scan cookbook entry missing")
        scan.tap()

        // Tap 1: paste/type recognized text.
        let editor = app.textViews["ocr-text"]
        wait(editor, "OCR text editor missing")
        editor.tap()
        editor.typeText("Cream of Mushroom\n8 oz mushrooms\n2 cups cream\nSimmer 20 minutes.")
        sleep(1)

        // Dismiss the keyboard (also scrolls the form) so lower rows exist.
        // Targets the review heading by identifier (stable across copy edits).
        wait(id(app, "ocr-review-heading"), "review heading missing")
        id(app, "ocr-review-heading").tap()
        sleep(1)

        // Tap 2: parse into editable preview.
        let parse = app.buttons["ocr-parse"]
        wait(parse, "Parse button missing")
        parse.tap()
        sleep(2)

        // Tap 3: save into the library (swipe up to reveal the Save row).
        app.swipeUp()
        sleep(1)
        let save = app.buttons["ocr-save"]
        wait(save, "Save button missing (title empty?)")
        save.tap()
        wait(id(app, "ocr-saved"), "saved confirmation missing")
        sleep(2)
    }

    // MARK: 3 — plan-to-list: week → aggregate → aisle-sorted check-off (+cook).

    func testPlanToList() throws {
        let app = XCUIApplication()
        app.launch()

        // Demo seeds (recipes + Mon/Wed/Fri plan dinners) are opt-in.
        ensureDemoSeeds(app)
        // Week plan with demo entries (Mon/Wed/Fri dinners, seeded offline).
        // Drawer-only nav: sections switch through the drawer (no bottom bar).
        goDrawer(app, "drawer-plan")
        wait(app.buttons["Add week to list"], "Add-week button missing")
        sleep(1)
        app.buttons["Add week to list"].tap()
        wait(id(app, "week-to-list-confirm"), "week-to-list confirmation missing")
        sleep(2)

        // Aggregated, aisle-sorted list → check off the first item.
        // (Lists lives in the drawer; Shopping/Lists switch via drawer rows.)
        goDrawer(app, "drawer-lists")
        let weeklyHeader = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS 'Weekly shop'")).firstMatch
        wait(weeklyHeader, "Weekly shop list missing")
        let listsView = id(app, "lists-view")
        wait(listsView, "lists view missing")
        // Tap the first item's toggle circle by position: the
        // "list-item-toggle" identifier does not surface in the live
        // hierarchy (all item toggles report an empty identifier), so anchor
        // on the first item's known label ("avocado" — first row of the
        // seeded week) and tap where its toggle circle renders, left of
        // center. The "13 of 14 left" assertion below proves the tap landed.
        let firstName = app.staticTexts.containing(
            NSPredicate(format: "label == 'avocado'")).firstMatch
        wait(firstName, "first aggregated item missing")
        firstName.coordinate(withNormalizedOffset: CGVector(dx: -0.35, dy: 0.5)).tap()
        wait(app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS '13 of 14 left'")).firstMatch,
            "check-off did not register")
        sleep(2)

        // Cook mode reachable from a recipe: scaler + step pager.
        goDrawer(app, "drawer-recipes")
        ensureDemoSeeds(app)
        let firstRecipe = id(app, "recipe-list").descendants(matching: .button).firstMatch
        wait(firstRecipe, "no recipe row")
        firstRecipe.tap()
        // Detail opens on the Ingredients pane; the cook entry point
        // (Start Cooking) lives in the Directions pane (detail revamp).
        let directionsToggle = app.buttons["Directions"]
        wait(directionsToggle, "Directions toggle missing")
        directionsToggle.tap()
        let cook = app.buttons["cook-button"]
        wait(cook, "Cook button missing")
        cook.tap()
        wait(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Step 1 of'")).firstMatch,
            "cook step pager missing")
        sleep(1)
        let next = app.buttons["Next"]
        if next.waitForExistence(timeout: 5) { next.tap() }
        sleep(2)
    }

    // MARK: 4 — nutrition-panel: edit nutrition text, save, collapse/expand.
    func testNutritionPanel() throws {
        let app = XCUIApplication()
        app.launch()

        ensureDemoSeeds(app)
        let firstRecipe = id(app, "recipe-list").descendants(matching: .button).firstMatch
        wait(firstRecipe, "no recipe row")
        firstRecipe.tap()

        // Open the editor and fill the Nutrition TextEditor.
        let edit = id(app, "edit-recipe-button")
        wait(edit, "Edit button missing")
        edit.tap()
        let editor = id(app, "recipe-editor")
        wait(editor, "recipe editor sheet missing")

        // The editor's Nutrition section starts collapsed: expand it.
        let nutritionSection = id(app, "recipe-editor-section-nutrition")
        let nutritionField = app.textViews["recipe-editor-nutrition-text"]
        if !nutritionField.waitForExistence(timeout: 5) {
            wait(nutritionSection, "editor nutrition section missing")
            nutritionSection.tap()
        }
        for _ in 0..<6 where !nutritionField.isHittable {
            app.swipeUp()
            sleep(1)
        }
        wait(nutritionField, "editor nutrition TextEditor missing")
        nutritionField.tap()
        // Replace any seeded text so reruns stay deterministic.
        if let current = nutritionField.value as? String, !current.isEmpty {
            nutritionField.press(forDuration: 1.1)
            let selectAll = app.menuItems["Select All"]
            if selectAll.waitForExistence(timeout: 3) {
                selectAll.tap()
            }
        }
        nutritionField.typeText("220 kcal test nutrition")
        sleep(1)

        // Dismiss the keyboard (custom header title tap, ocr-test pattern)
        // so Save is tappable.
        if app.keyboards.count > 0 {
            id(app, "recipe-editor-title").tap()
            sleep(1)
        }
        let save = app.buttons["recipe-editor-save"]
        wait(save, "editor Save button missing")
        save.tap()

        // Editor dismisses back to detail; the panel shows the saved text.
        let panel = id(app, "nutrition-panel")
        wait(panel, "nutrition panel missing after editor dismiss")
        for _ in 0..<6
            where !app.staticTexts.containing(
                NSPredicate(format: "label CONTAINS '220 kcal test nutrition'")).firstMatch.isHittable {
            app.swipeUp()
            sleep(1)
        }
        let nutritionText = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS '220 kcal test nutrition'")).firstMatch
        wait(nutritionText, "saved nutrition text missing from panel")

        // Collapse the DisclosureGroup: the text disappears.
        let headerButton = panel.descendants(matching: .button).firstMatch
        let header: XCUIElement =
            headerButton.waitForExistence(timeout: 5) ? headerButton : app.staticTexts["Nutrition"]
        wait(header, "Nutrition DisclosureGroup header missing")
        if !header.isHittable { app.swipeUp(); sleep(1) }
        header.tap()
        waitGone(
            app.staticTexts.containing(
                NSPredicate(format: "label CONTAINS '220 kcal test nutrition'")).firstMatch,
            "nutrition text still visible after collapse")

        // Expand again: the text reappears.
        let headerAgain = panel.descendants(matching: .button).firstMatch
        let header2: XCUIElement =
            headerAgain.waitForExistence(timeout: 5) ? headerAgain : app.staticTexts["Nutrition"]
        wait(header2, "Nutrition DisclosureGroup header missing on re-expand")
        header2.tap()
        let nutritionTextAgain = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS '220 kcal test nutrition'")).firstMatch
        wait(nutritionTextAgain, "nutrition text missing after re-expand")

        app.swipeUp()
        sleep(1)
        app.swipeUp()
        sleep(1)
        let shot = app.screenshot()
        let url = URL(fileURLWithPath: "/tmp/kc-nutrition-ios.png")
        try? shot.pngRepresentation.write(to: url)
        add(XCTAttachment(screenshot: shot))
    }

    // MARK: 5 — shop-delete: self-contained list/item + pantry deletes.
    //
    // Seeds its own state (plan week -> Weekly shop, a second list via the
    // Grocery Lists sheet, one list item + one pantry item through the add
    // fields), then verifies each delete removes exactly what it armed:
    // rows must exist before, the swipe must reveal a delete control, and
    // the count must drop by exactly one with a "Deleted" confirm banner.

    func testShopDelete() throws {
        let app = XCUIApplication()
        app.launch()

        ensureDemoSeeds(app)
        // Self-contained seed: same UI steps testPlanToList uses (plan week
        // -> aggregate into the Weekly shop list).
        goDrawer(app, "drawer-plan")
        wait(app.buttons["Add week to list"], "Add-week button missing")
        app.buttons["Add week to list"].tap()
        wait(id(app, "week-to-list-confirm"), "week-to-list confirmation missing")
        sleep(1)

        // Lists: focused list renders rows + header delete affordance
        // (dynamic ids, so match by prefix).
        goDrawer(app, "drawer-lists")
        wait(id(app, "lists-view"), "lists view missing")

        // Seed a second list through the Grocery Lists sheet so the first
        // header-trash delete below leaves a live list behind (the confirm
        // banner only renders while lists remain).
        let pill = id(app, "shopping-list-pill")
        wait(pill, "shopping list pill missing")
        pill.tap()
        let sheetEntry = app.buttons["Grocery Lists…"]
        if sheetEntry.waitForExistence(timeout: 5) {
            sheetEntry.tap()
        } else {
            let menuEntry = app.menuItems["Grocery Lists…"]
            wait(menuEntry, "Grocery Lists menu entry missing")
            menuEntry.tap()
        }
        let nameField = app.textFields["Name"]
        wait(nameField, "new list Name field missing")
        nameField.tap()
        nameField.typeText("UITest Second List")
        sleep(1)
        // Submit via Return (TextField.onSubmit creates the list); if the
        // draft is still present, tap the sheet's Add button instead.
        nameField.typeText("\n")
        sleep(1)
        if (nameField.value as? String) == "UITest Second List" {
            let scopedAdd: XCUIElement =
                app.sheets.count > 0
                ? app.sheets.buttons["Add"].firstMatch
                : app.buttons["Add"].firstMatch
            wait(scopedAdd, "new list Add button missing")
            scopedAdd.tap()
            sleep(1)
        }
        let doneButton = app.buttons["Done"].firstMatch
        if doneButton.waitForExistence(timeout: 5) {
            doneButton.tap()
        }
        wait(app.staticTexts["UITest Second List"], "second list missing after create")
        wait(id(app, "lists-view"), "lists view missing after create")

        // Add one item through the focused list's add field (non-vacuous
        // seed: the row must exist before we delete it).
        let shopItemName = "UITest DeleteMe Item"
        let addField = app.textFields["Add item"]
        wait(addField, "list add-item field missing")
        addField.tap()
        addField.typeText(shopItemName)
        sleep(1)
        let addItemButton = app.buttons["Add"].firstMatch
        wait(addItemButton, "list Add button missing")
        addItemButton.tap()
        wait(app.staticTexts[shopItemName], "added shop item missing from list")

        // Item delete: rows must exist, swipe must reveal the delete control,
        // and the row must be gone with the count down by exactly one.
        let itemRows = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier CONTAINS 'shop-item-row-'"))
        let itemCountBefore = itemRows.count
        XCTAssertGreaterThan(itemCountBefore, 0,
            "expected seeded list rows (week seed + added item)")
        let targetRow = itemRows.firstMatch
        XCTAssertTrue(targetRow.waitForExistence(timeout: 5),
            "no shoppable row to delete")
        if !targetRow.isHittable {
            app.swipeUp()
            sleep(1)
        }
        targetRow.swipeLeft()
        sleep(1)
        let itemDeleteQuery = app.buttons.matching(
            NSPredicate(format: "identifier CONTAINS 'shop-delete-item-'"))
        XCTAssertTrue(itemDeleteQuery.firstMatch.waitForExistence(timeout: 5),
            "item delete control missing after swipe")
        guard let itemDelete = itemDeleteQuery.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
            return XCTFail("no hittable item delete control after swipe")
        }
        itemDelete.tap()
        confirmDeleteIfPresent(app)
        waitGone(targetRow, "item row still present after delete")
        XCTAssertEqual(itemRows.count, itemCountBefore - 1,
            "item count should drop by exactly one")
        let itemConfirm = id(app, "lists-confirm")
        XCTAssertTrue(itemConfirm.waitForExistence(timeout: 5),
            "item delete confirmation missing")
        XCTAssertTrue(itemConfirm.label.contains("Deleted"),
            "item confirm banner should report the deletion (got: \(itemConfirm.label))")

        // List deletion: record the header-trash button count and the
        // focused list name, tap the header trash (+ conditional confirm
        // dialog), and assert the banner names the deletion. Only the
        // focused list renders (one trash button at a time), so delete the
        // remaining list through the same header trash and assert exactly
        // one fewer delete button overall, ending in the empty state.
        let listDeleteQuery = app.buttons.matching(
            NSPredicate(format: "identifier CONTAINS 'shop-delete-list-'"))
        let listCountBefore = listDeleteQuery.count
        XCTAssertGreaterThan(listCountBefore, 0, "expected at least one list")
        let headerDelete = listDeleteQuery.firstMatch
        XCTAssertTrue(headerDelete.waitForExistence(timeout: 5),
            "list delete button missing")
        // Focused list name rides the delete button's accessibility label
        // ("Delete <name>").
        let deleteLabel = headerDelete.label
        let focusedName = deleteLabel.hasPrefix("Delete ")
            ? String(deleteLabel.dropFirst("Delete ".count)) : ""
        XCTAssertFalse(focusedName.isEmpty,
            "focused list name missing from delete label (got: \(deleteLabel))")
        headerDelete.tap()
        confirmDeleteIfPresent(app)
        let listConfirm = id(app, "lists-confirm")
        XCTAssertTrue(listConfirm.waitForExistence(timeout: 5),
            "list delete confirmation missing")
        XCTAssertTrue(listConfirm.label.contains("Deleted"),
            "confirm banner should name the deleted list (got: \(listConfirm.label))")
        if !focusedName.isEmpty {
            XCTAssertTrue(listConfirm.label.contains(focusedName),
                "confirm banner should name '\(focusedName)' (got: \(listConfirm.label))")
        }
        let secondDelete = listDeleteQuery.firstMatch
        if secondDelete.waitForExistence(timeout: 5) {
            secondDelete.tap()
            confirmDeleteIfPresent(app)
        }
        XCTAssertEqual(listDeleteQuery.count, listCountBefore - 1,
            "expected exactly one fewer list delete button")
        XCTAssertTrue(app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS 'No lists yet'")).firstMatch.waitForExistence(timeout: 5),
            "empty lists state missing after deleting all lists")

        // Pantry: add an item via the Pantry add field, then swipe-delete it;
        // the row must exist before and be gone after.
        goDrawer(app, "drawer-pantry")
        wait(id(app, "pantry-scan-button"), "pantry scan button missing")
        let pantryName = "UITest Pantry DeleteMe"
        let pantryField = app.textFields["Add pantry item"]
        wait(pantryField, "pantry add field missing")
        pantryField.tap()
        pantryField.typeText(pantryName)
        sleep(1)
        let pantryAdd = app.buttons["Add"].firstMatch
        wait(pantryAdd, "pantry Add button missing")
        pantryAdd.tap()
        wait(app.staticTexts[pantryName], "added pantry item missing")
        let pantryRows = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier CONTAINS 'pantry-item-row-'"))
        let pantryCountBefore = pantryRows.count
        XCTAssertGreaterThan(pantryCountBefore, 0, "expected seeded pantry rows")
        let pantryTarget = pantryRows.firstMatch
        XCTAssertTrue(pantryTarget.waitForExistence(timeout: 5),
            "no pantry row to delete")
        if !pantryTarget.isHittable {
            app.swipeUp()
            sleep(1)
        }
        pantryTarget.swipeLeft()
        sleep(1)
        let pantryDeleteQuery = app.buttons.matching(
            NSPredicate(format: "identifier CONTAINS 'pantry-delete-item-'"))
        XCTAssertTrue(pantryDeleteQuery.firstMatch.waitForExistence(timeout: 5),
            "pantry delete control missing after swipe")
        guard let pantryDelete = pantryDeleteQuery.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
            return XCTFail("no hittable pantry delete control after swipe")
        }
        pantryDelete.tap()
        confirmDeleteIfPresent(app)
        waitGone(pantryTarget, "pantry row still present after delete")
        XCTAssertEqual(pantryRows.count, pantryCountBefore - 1,
            "pantry count should drop by exactly one")
        sleep(1)
    }

    /// SwiftUI Menu actions surface as buttons or menu items depending on
    /// the runtime: prefer the button, fall back to the menu item (the
    /// same pattern testShopDelete uses for sheet/menu entries).
    private func menuAction(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let button = app.buttons[name]
        return button.waitForExistence(timeout: 5) ? button : app.menuItems[name]
    }

    // MARK: 6 — pantry-location-pill: single header up top + new location.

    func testPantryLocationPill() throws {
        let app = XCUIApplication()
        app.launch()

        goDrawer(app, "drawer-pantry")
        // The top-bar location pill is the single header: it exists…
        let pill = id(app, "pantry-location-pill")
        wait(pill, "pantry location pill missing")
        // …and the old static section pill must be gone (no duplicate).
        XCTAssertEqual(
            app.descendants(matching: .any).matching(identifier: "section-pill").count,
            0, "duplicate Pantry header still present")
        sleep(1)

        // The pill menu offers the locations + a way to create one.
        pill.tap()
        wait(menuAction(app, "New location…"), "New location entry missing")
        // Screenshot the open menu, then create a new empty location.
        sleep(1)
        let menuShot = app.screenshot()
        try? menuShot.pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/kc-pantry-pill-menu-ios.png"))
        add(XCTAttachment(screenshot: menuShot))
        menuAction(app, "New location…").tap()
        let nameField = app.textFields["Name"]
        wait(nameField, "new location name field missing")
        nameField.tap()
        nameField.typeText("Garage")
        app.buttons["Create"].tap()
        sleep(1)
        // The pill switches to the new location…
        XCTAssertTrue(
            pill.label.contains("Garage"),
            "pill did not switch to the new location")
        // …and the empty location survives switching away and back
        // (created names persist in every picker even while empty).
        pill.tap()
        wait(menuAction(app, "Pantry"), "Pantry entry missing")
        menuAction(app, "Pantry").tap()
        sleep(1)
        XCTAssertTrue(
            pill.label.contains("Pantry"),
            "pill did not switch back to Pantry")
        pill.tap()
        wait(menuAction(app, "Garage"), "empty location lost after switching away")
        menuAction(app, "Garage").tap()
        sleep(1)
        XCTAssertTrue(
            pill.label.contains("Garage"),
            "pill did not switch back to Garage")

        let shot = app.screenshot()
        let url = URL(fileURLWithPath: "/tmp/kc-pantry-pill-ios.png")
        try? shot.pngRepresentation.write(to: url)
        add(XCTAttachment(screenshot: shot))
    }
}
