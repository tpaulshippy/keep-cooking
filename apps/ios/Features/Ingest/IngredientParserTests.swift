// Keep Cooking — Lane 3 Capture
// apps/ios/Features/Ingest/IngredientParserTests.swift
//
// XCTest suite for IngredientParser + ClipboardDetector + OCRSplitter.
// Add this file + IngredientParser.swift + ClipboardBanner.swift +
// OCRScanView.swift to the iOS unit-test target. No network, no SwiftData.
//
// Covers: unicode ½, ASCII 1/2, range 2-3 cloves, units
// tbsp/tsp/cup/g/ml/oz, plus detector + OCR splitter.

import XCTest

// NOTE: when these files live in the same test target, no import is needed.
// If your app target is named KeepCooking, use `@testable import KeepCooking` instead.

final class IngredientParserTests: XCTestCase {
    func testUnicodeHalf() {
        let p = IngredientParser.parse("½ cup sugar")
        XCTAssertEqual(p.quantity ?? -1, 0.5, accuracy: 0.001)
        XCTAssertEqual(p.unit, "cup")
        XCTAssertEqual(p.name, "sugar")
    }

    func testAsciiFraction() {
        let p = IngredientParser.parse("1/2 tsp salt")
        XCTAssertEqual(p.quantity ?? -1, 0.5, accuracy: 0.001)
        XCTAssertEqual(p.unit, "tsp")
        XCTAssertEqual(p.name, "salt")
    }

    func testMixedNumber() {
        let p = IngredientParser.parse("1 1/2 cups flour")
        XCTAssertEqual(p.quantity ?? -1, 1.5, accuracy: 0.001)
        XCTAssertEqual(p.unit, "cup")
        XCTAssertEqual(p.name, "flour")
    }

    func testAttachedUnicode() {
        let p = IngredientParser.parse("1½ cups flour")
        XCTAssertEqual(p.quantity ?? -1, 1.5, accuracy: 0.001)
        XCTAssertEqual(p.unit, "cup")
    }

    func testRangeCloves() {
        let p = IngredientParser.parse("2-3 cloves garlic")
        XCTAssertEqual(p.quantity ?? -1, 2.5, accuracy: 0.001)
        XCTAssertEqual(p.unit, "clove")
        XCTAssertEqual(p.name, "garlic")
        XCTAssertEqual(p.quantityText, "2-3")
    }

    func testTablespoonVariants() {
        for line in ["2 tbsp miso", "2 tablespoon miso", "2 tablespoons miso"] {
            let p = IngredientParser.parse(line)
            XCTAssertEqual(p.unit, "tbsp", line)
            XCTAssertEqual(p.name, "miso", line)
        }
    }

    func testMetricUnits() {
        XCTAssertEqual(IngredientParser.parse("200 g salmon").unit, "g")
        XCTAssertEqual(IngredientParser.parse("250 ml cream").unit, "ml")
        XCTAssertEqual(IngredientParser.parse("8 oz mushrooms").unit, "oz")
        XCTAssertEqual(IngredientParser.parse("2 cups rice").unit, "cup")
        XCTAssertEqual(IngredientParser.parse("1 tsp salt").unit, "tsp")
    }

    func testBareName() {
        let p = IngredientParser.parse("salt to taste")
        XCTAssertNil(p.quantity)
        XCTAssertEqual(p.name, "salt to taste")
        XCTAssertEqual(p.display, "salt to taste")
    }

    func testEmptyLine() {
        let p = IngredientParser.parse("   ")
        XCTAssertNil(p.quantity)
        XCTAssertEqual(p.name, "")
    }

    func testParseLinesSkipsBlanks() {
        let out = IngredientParser.parseLines("1 cup rice\n\n1 tsp salt\n")
        XCTAssertEqual(out.count, 2)
    }

    func testFractionString() {
        XCTAssertEqual(IngredientParser.fractionString(1.5), "1 1/2")
        XCTAssertEqual(IngredientParser.fractionString(0.5), "1/2")
        XCTAssertEqual(IngredientParser.fractionString(2.0), "2")
    }

    // MARK: - ClipboardDetector

    func testDetectorFindsURL() {
        XCTAssertNotNil(ClipboardDetector.firstURL(in: "check https://www.allrecipes.com/recipe/123 yum"))
        XCTAssertNil(ClipboardDetector.firstURL(in: "no link here"))
    }

    func testDetectorLooksLikeRecipe() {
        XCTAssertTrue(ClipboardDetector.looksLikeRecipe("https://example.com/soup"))
        XCTAssertTrue(ClipboardDetector.looksLikeRecipe("1 cup rice\n2 eggs\n"))
        XCTAssertFalse(ClipboardDetector.looksLikeRecipe("hello world"))
    }

    // MARK: - OCRSplitter

    func testOCRSplitter() {
        let draft = OCRSplitter.split([
            "Cream of Mushroom",
            "8 oz mushrooms",
            "2 cups cream",
            "Simmer 20 minutes.",
        ])
        XCTAssertEqual(draft.title, "Cream of Mushroom")
        XCTAssertEqual(draft.ingredientLines.count, 2)
        XCTAssertEqual(draft.stepLines, ["Simmer 20 minutes."])
    }

    func testStepMarkerNotQuantity() {
        for line in ["1. In medium bowl stir together flour, sugar,",
                     "2. Heat griddle over medium heat.",
                     "3) For each pancake pour batter."] {
            let p = IngredientParser.parse(line)
            XCTAssertNil(p.quantity, line)
        }
        XCTAssertTrue(IngredientParser.isStepMarker("1."))
        XCTAssertTrue(IngredientParser.isStepMarker("2)"))
        XCTAssertFalse(IngredientParser.isStepMarker("1.5"))
        XCTAssertFalse(IngredientParser.isStepMarker("375°F."))
    }

    func testPureDecimalStillQuantity() {
        let p = IngredientParser.parse("1.5 cups flour")
        XCTAssertEqual(p.quantity ?? -1, 1.5, accuracy: 0.001)
        XCTAssertEqual(p.unit, "cup")
        // Trailing-dot temperature / footnote tokens never parse.
        XCTAssertNil(IngredientParser.parse("375°F.").quantity)
    }

    func testStepMarkerStripsToQuantity() {
        let p = IngredientParser.parse("1. 2 cups flour")
        XCTAssertEqual(p.quantity ?? -1, 2.0, accuracy: 0.001)
        XCTAssertEqual(p.unit, "cup")
        XCTAssertEqual(p.name, "flour")
        let q = IngredientParser.parse("2) 1 tsp salt")
        XCTAssertEqual(q.quantity ?? -1, 1.0, accuracy: 0.001)
        XCTAssertEqual(q.unit, "tsp")
        XCTAssertEqual(q.name, "salt")
    }

    func testBareStepMarkerAlone() {
        let p = IngredientParser.parse("1.")
        XCTAssertNil(p.quantity)
        XCTAssertEqual(p.name, "1.")
        let q = IngredientParser.parse("2)")
        XCTAssertNil(q.quantity)
        XCTAssertEqual(q.name, "2)")
    }

    func testTemperatureAndDurationNotIngredients() {
        for line in ["375 F", "375F oven", "375 degrees", "375 °F", "15 minutes until golden."] {
            XCTAssertNil(IngredientParser.parse(line).quantity, line)
        }
        // Short unitless noun phrases still count.
        XCTAssertEqual(IngredientParser.parse("4 salmon fillets").quantity ?? -1, 4.0, accuracy: 0.001)
        XCTAssertEqual(IngredientParser.parse("1 large egg").quantity ?? -1, 1.0, accuracy: 0.001)
        // Long unitless sentences are steps, not ingredients.
        XCTAssertNil(IngredientParser.parse("2 sifted scoops of flour folded gently into batter").quantity)
    }

    func testLargeEggKeepsName() {
        let p = IngredientParser.parse("1 large egg")
        XCTAssertEqual(p.quantity ?? -1, 1.0, accuracy: 0.001)
        XCTAssertEqual(p.unit, "")
        XCTAssertEqual(p.name, "large egg")
    }

    func testPancakeOcrGrouping() {
        let draft = OCRSplitter.split(Self.pancakeOcrLines)
        XCTAssertEqual(draft.title, "Pancakes")
        XCTAssertEqual(draft.ingredientLines.count, 7, "\(draft.ingredientLines)")
        guard draft.stepLines.count >= 3 else {
            XCTFail("expected 3 steps, got \(draft.stepLines)")
            return
        }
        XCTAssertEqual(draft.stepLines.count, 3, "\(draft.stepLines)")
        XCTAssertTrue(draft.stepLines[0].hasPrefix("In medium bowl"))
        XCTAssertTrue(draft.stepLines[0].contains("additional 1 to 2 tablespoons milk if necessary."))
        XCTAssertTrue(draft.stepLines[1].hasPrefix("Heat griddle"))
        XCTAssertTrue(draft.stepLines[2].hasPrefix("For each pancake"))
        XCTAssertTrue(draft.stepLines[2].contains("maple syrup"))
        // Yield header + footnote never leak into ingredients.
        XCTAssertFalse(draft.ingredientLines.joined(separator: " ").contains("PREP"))
        XCTAssertFalse(draft.ingredientLines.joined(separator: " ").contains("maple"))
    }

    func testBareNumberedMarkerSkipped() {
        XCTAssertEqual(OCRSplitter.numberedStepBody("1."), "")
        XCTAssertEqual(OCRSplitter.numberedStepBody("2)"), "")
        XCTAssertNil(OCRSplitter.numberedStepBody("1.5 cups flour"))
        let draft = OCRSplitter.split(["Title", "1.", "Do stuff."])
        XCTAssertEqual(draft.stepLines, ["Do stuff."])
    }

    func testCompoundHyphenJoin() {
        XCTAssertEqual(
            OCRSplitter.joinHyphenBreaks(["all-", "purpose flour"]),
            ["all-purpose flour"]
        )
        XCTAssertEqual(
            OCRSplitter.joinHyphenBreaks(["self-", "rising flour"]),
            ["self-rising flour"]
        )
        XCTAssertEqual(
            OCRSplitter.joinHyphenBreaks(["addi-", "tional milk"]),
            ["additional milk"]
        )
    }

    func testYieldHeaderGeneric() {
        XCTAssertTrue(OCRSplitter.isYieldHeader("Makes 4 servings"))
        XCTAssertTrue(OCRSplitter.isYieldHeader("Serves 4"))
        XCTAssertTrue(OCRSplitter.isYieldHeader("PREP: 10 MIN COOK: 15 MIN YIELD: NINE 4-INCH PANCAKES"))
        // A header in the middle of the page is skipped wherever it appears.
        let draft = OCRSplitter.split([
            "Soup", "1 cup rice", "Serves 4", "Stir well and serve.",
        ])
        XCTAssertEqual(draft.ingredientLines, ["1 cup rice"])
        XCTAssertEqual(draft.stepLines, ["Stir well and serve."])
    }

    func testYieldHeaderRefinements() {
        // Leading MAKES/SERVES headers need a following digit to skip.
        XCTAssertTrue(OCRSplitter.isYieldHeader("Makes 4 servings"))
        XCTAssertTrue(OCRSplitter.isYieldHeader("Serves 4"))
        // Bare verbs are steps, not headers — kept.
        XCTAssertFalse(OCRSplitter.isYieldHeader("Make the batter"))
        XCTAssertFalse(OCRSplitter.isYieldHeader("Serve warm with syrup."))
        // NINE+PANCAKES only counts in header shape (■/PREP/COOK/YIELD/INCH).
        XCTAssertTrue(OCRSplitter.isYieldHeader("PREP: 5 min COOK: 10 min ■ NINE 4-INCH PANCAKES"))
        XCTAssertFalse(OCRSplitter.isYieldHeader("Divide into nine pancakes"))
        // Kept lines still land in steps, skipped lines never do.
        let draft = OCRSplitter.split([
            "Pancakes",
            "PREP: 5 min COOK: 10 min ■ NINE 4-INCH PANCAKES",
            "Serves 4",
            "Make the batter.",
            "Serve warm with syrup.",
            "Divide into nine pancakes.",
        ])
        XCTAssertEqual(draft.stepLines, ["Make the batter.", "Serve warm with syrup.", "Divide into nine pancakes."])
        XCTAssertEqual(draft.prepMinutes, 5)
        XCTAssertEqual(draft.cookMinutes, 10)
    }

    func testMinutesAfterHoursAndMinutes() {
        XCTAssertEqual(OCRSplitter.minutesAfter("COOK", "COOK: 1 HR 15 MIN"), 75)
        XCTAssertEqual(OCRSplitter.minutesAfter("PREP", "PREP: 1 hour 30 minutes"), 90)
        XCTAssertEqual(OCRSplitter.minutesAfter("PREP", "PREP: 10"), 10)
        XCTAssertNil(OCRSplitter.minutesAfter("PREP", "PREP: 20000 MIN"))
        XCTAssertNil(OCRSplitter.minutesAfter("PREP", "PREP: 20000"))
        // Combined header stays scoped per label.
        XCTAssertEqual(OCRSplitter.minutesAfter("PREP", "PREP: 10 MIN COOK: 15 MIN"), 10)
        XCTAssertEqual(OCRSplitter.minutesAfter("COOK", "PREP: 10 MIN COOK: 15 MIN"), 15)
    }

    func testCompoundHyphenJoinPantryPrefixes() {
        XCTAssertEqual(
            OCRSplitter.joinHyphenBreaks(["gluten-", "free flour"]),
            ["gluten-free flour"]
        )
        XCTAssertEqual(
            OCRSplitter.joinHyphenBreaks(["pre-", "pare the pan"]),
            ["prepare the pan"]
        )
    }

    func testOcrDraftTimesAndFootnote() {
        let pancake = OCRSplitter.split(Self.pancakeOcrLines)
        XCTAssertEqual(pancake.prepMinutes, 10)
        XCTAssertEqual(pancake.cookMinutes, 15)
        XCTAssertTrue(pancake.footnote.contains("maple"))
        let custom = OCRSplitter.split([
            "Soup", "PREP: 5 MIN COOK: 10 MIN", "1 cup rice", "Stir well.",
        ])
        XCTAssertEqual(custom.prepMinutes, 5)
        XCTAssertEqual(custom.cookMinutes, 10)
        XCTAssertEqual(custom.ingredientLines, ["1 cup rice"])
        XCTAssertEqual(custom.stepLines, ["Stir well."])
    }

    func testPasteFreeTextSplitsSteps() {
        // Mirrors the Android PasteIngestTest CI case: unnumbered lines after
        // a complete sentence start new steps instead of merging.
        let draft = OCRSplitter.split([
            "Weeknight Miso Salmon",
            "4 salmon fillets",
            "3 tbsp white miso",
            "Heat oven to 220C.",
            "Whisk miso and glaze.",
        ])
        XCTAssertEqual(draft.title, "Weeknight Miso Salmon")
        XCTAssertEqual(draft.ingredientLines, ["4 salmon fillets", "3 tbsp white miso"])
        XCTAssertEqual(draft.stepLines, ["Heat oven to 220C.", "Whisk miso and glaze."])
    }

    func testHyphenJoin() {
        XCTAssertEqual(
            OCRSplitter.joinHyphenBreaks(["addi-", "tional milk", "stir."]),
            ["additional milk", "stir."]
        )
        XCTAssertEqual(
            OCRSplitter.joinHyphenBreaks(["if neces-", "sary."]),
            ["if necessary."]
        )
        // Uppercase next line = real hyphen, keep separate.
        XCTAssertEqual(
            OCRSplitter.joinHyphenBreaks(["well-", "Stir."]),
            ["well-", "Stir."]
        )
    }

    /// Vision-style pancake page: one entry per visual line, hyphen breaks,
    /// fragmented steps, PREP/COOK/YIELD header, "*" footnote.
    static var pancakeOcrLines: [String] {
        [
            "Pancakes",
            "PREP: 10 MIN COOK: 15 MIN YIELD: NINE 4-INCH PANCAKES",
            "1 cup all-purpose flour",
            "2 tablespoons sugar",
            "2 teaspoons baking powder",
            "1/2 teaspoon salt",
            "1 cup milk",
            "1 large egg",
            "2 tablespoons melted butter",
            "1. In medium bowl stir together flour, sugar,",
            "baking powder and salt.",
            "until fluffy. Beat in milk, egg and melted",
            "butter until smooth. For thinner pancakes addi-",
            "tional 1 to 2 tablespoons milk if neces-",
            "sary.",
            "2. Heat griddle over medium heat. Lightly grease",
            "griddle if necessary.",
            "3. For each pancake pour 1/4 cup batter onto",
            "hot griddle. Cook until bubbles form and edges",
            "are dry. Turn; cook until golden.",
            "* Serve with maple syrup if desired.",
        ]
    }

    // MARK: - Clip host helper

    func testClipHost() {
        XCTAssertEqual(clipHost(from: "https://www.allrecipes.com/recipe/123"), "www.allrecipes.com")
        XCTAssertEqual(clipHost(from: nil), "caption-only")
    }
}
