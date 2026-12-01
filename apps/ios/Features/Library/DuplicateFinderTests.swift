// Keep Cooking — Lane 5 Organize
// apps/ios/Features/Library/DuplicateFinderTests.swift
//
// XCTest suite for DuplicateFinder (pure Foundation — no SwiftData).
// Covers: title-Jaccard, abbreviation, and explicit-reference signals fire;
// no false-positive cluster across distinct seeds; merge keeps best photo +
// unions ingredients.
//
// NOTE: the duplicate signals are exercised with synthetic stub pairs, not
// the frozen seeds: packages/contracts/seed/*.json holds 15 distinct recipes
// and must never cluster (see testDistinctSeedsDoNotCluster). The content
// signal deliberately requires >= 6 content tokens per side so degenerate
// stubs never merge on content alone.

import XCTest

/// Lightweight stand-in for Recipe (mirrors DuplicableRecipe).
/// A class because the Lane 5 protocols refine AnyObject (like Lane 2's
/// Syncable — @Model types are main-actor confined, never Sendable).
final class StubRecipe: DuplicableRecipe {
    var recipeId: String
    var title: String
    var rating: Double?
    var categories: [String]
    var ingredientNames: [String]
    var stepTexts: [String]
    var photoOriginal: String?
    var photoThumb: String?

    init(_ id: String, _ title: String, ings: [String] = ["1 tsp salt"], steps: [String] = ["Cook and serve."],
         rating: Double? = 4, cats: [String] = ["dinner"], photo: String? = nil)
    {
        recipeId = id; self.title = title; self.rating = rating
        categories = cats; ingredientNames = ings; stepTexts = steps
        photoOriginal = photo; photoThumb = photo.map { _ in "thumb.jpg" }
    }
}

/// The 15 frozen seeds, reduced to finder inputs (ids + titles match
/// packages/contracts/seed/*.json exactly). All 15 are distinct recipes —
/// none may cluster.
func seedStubRecipes() -> [StubRecipe] {
    [
        StubRecipe("..000001", "Weeknight Miso Salmon", cats: ["dinner", "fish"],
                   photo: "photos/..000001/original.jpg"),
        StubRecipe("..000002", "Margherita Pizza"),
        StubRecipe("..000003", "Chicken Tikka Masala"),
        StubRecipe("..000004", "Avocado Toast"),
        StubRecipe("..000005", "Blueberry Pancakes"),
        StubRecipe("..000006", "Caesar Salad"),
        StubRecipe("..000007", "Beef Tacos"),
        StubRecipe("..000008", "Tomato Basil Soup"),
        StubRecipe("..000009", "Chocolate Chip Cookies", cats: ["dessert", "baking"],
                   photo: "photos/..000009/original.jpg"),
        StubRecipe("..000010", "Banana Bread"),
        StubRecipe("..000011", "Garlic Butter Pasta"),
        StubRecipe("..000012", "Greek Grain Bowl"),
        StubRecipe("..000013", "Lemon Herb Roast Chicken"),
        StubRecipe("..000014", "Vegetable Stir Fry"),
        StubRecipe("..000015", "Rainbow Buddha Bowl"),
    ]
}

final class DuplicateFinderTests: XCTestCase {
    func testCatchesTitleJaccardAbbrevAndReferenceDupes() {
        // Synthetic dupe pairs (the frozen seeds are all distinct): token
        // reorder, abbreviation expansion, and explicit import references.
        let a = StubRecipe("t-01", "Weeknight Miso Salmon")
        let b = StubRecipe("t-02", "Miso Salmon Weeknight")
        let c = StubRecipe("t-03", "Chocolate Chip Cookies")
        let d = StubRecipe("t-04", "Choc Chip Cookies")
        let e = StubRecipe("t-09", "Salsa Verde")
        let f = StubRecipe("t-10", "dup of salsa")
        let groups = findDuplicateGroups([a, b, c, d, e, f])
        func groupOf(_ id: String) -> Set<String> {
            Set(groups.first(where: { $0.contains(where: { $0.recipeId == id }) })?.map { $0.recipeId } ?? [])
        }
        XCTAssertEqual(groupOf("t-02"), ["t-01", "t-02"])
        XCTAssertEqual(groupOf("t-04"), ["t-03", "t-04"])
        XCTAssertEqual(groupOf("t-10"), ["t-09", "t-10"])
    }

    func testDistinctSeedsDoNotCluster() {
        // All 15 frozen seeds are distinct recipes: none may cluster.
        let groups = findDuplicateGroups(seedStubRecipes())
        XCTAssertTrue(groups.isEmpty, "distinct seeds must not cluster, got \(groups)")
    }

    func testSelfNeverMatches() {
        let r = StubRecipe("..000009", "Chocolate Chip Cookies")
        XCTAssertFalse(isDuplicatePair(r, r))
    }

    func testMergeKeepsBestPhotoAndUnionsIngredients() {
        let a = StubRecipe("..000009", "Chocolate Chip Cookies", ings: ["2 cups flour", "1 tsp salt"],
                           cats: ["dessert"], photo: "photos/short.jpg")
        let b = StubRecipe("..000015", "Choc Chip Cookies", ings: ["1 TSP Salt", "1 cup choc chips"],
                           cats: ["baking"], photo: "photos/a-much-longer-higher-resolution-key.jpg")
        guard let plan = planMerge(group: [a, b]) else { return XCTFail("expected a merge plan") }
        // Best photo = longest non-empty key.
        XCTAssertEqual(plan.bestPhotoOriginal, "photos/a-much-longer-higher-resolution-key.jpg")
        // Union ingredients, case-insensitive dedup: salt appears once.
        XCTAssertEqual(plan.mergedIngredientNames.count, 3)
        XCTAssertEqual(plan.mergedIngredientNames.filter { $0.lowercased().contains("salt") }.count, 1)
        // Union categories.
        XCTAssertEqual(Set(plan.mergedCategories), ["baking", "dessert"])
        XCTAssertEqual(plan.absorbedIds.count, 1)
        XCTAssertFalse(plan.absorbedIds.contains(plan.survivorId))
    }

    func testMergeNeedsAPair() {
        XCTAssertNil(planMerge(group: [StubRecipe("..000001", "Solo")]))
    }

    func testIngredientIdentityPrefersName() {
        // Seeds carry BOTH a name ("white miso") and a quantity-only
        // display ("3 tbsp"): identity must be the name, or merges union
        // quantity strings and write them back as names (data loss).
        XCTAssertEqual(ingredientIdentity(name: "white miso", display: "3 tbsp"), "white miso")
        XCTAssertEqual(ingredientIdentity(name: "salt", display: ""), "salt")
        // Legacy display-only rows (empty name) fall back to display.
        XCTAssertEqual(ingredientIdentity(name: "", display: "3 tbsp"), "3 tbsp")
    }

    func testMergeUnionKeepsFullNames() {
        // Union identity is the real name: quantity-only display strings
        // must never become merged "names".
        let a = StubRecipe("..000009", "Chocolate Chip Cookies",
                           ings: ["all-purpose flour", "salt"])
        let b = StubRecipe("..000015", "Choc Chip Cookies",
                           ings: ["Salt", "chocolate chips"])
        guard let plan = planMerge(group: [a, b]) else { return XCTFail("expected a merge plan") }
        XCTAssertEqual(Set(plan.mergedIngredientNames.map { $0.lowercased() }),
                       ["all-purpose flour", "salt", "chocolate chips"])
    }

    func testAbbreviationNormalization() {
        XCTAssertEqual(titleTokens("Choc-Chip Cookies!"), ["chocolate", "chip", "cookies"])
        XCTAssertGreaterThanOrEqual(jaccard(titleTokens("Choc Chip Cookies"), titleTokens("Chocolate Chip Cookies")), 0.5)
    }

    func testReferenceSignal() {
        XCTAssertEqual(referenceFragment("dup of 09"), "09")
        XCTAssertEqual(strippedCopyTitle("Salsa (1)"), "salsa")
        XCTAssertEqual(strippedCopyTitle("Copy of Salsa"), "salsa")
        let target = StubRecipe("..000009", "Chocolate Chip Cookies")
        XCTAssertTrue(isDuplicatePair(StubRecipe("..000013", "dup of 09"), target))
        // Non-matching reference must not fire.
        XCTAssertFalse(isDuplicatePair(StubRecipe("..000099", "dup of 42"), target))
    }

    func testEditSimilaritySignal() {
        // Typo'd title: token Jaccard falls below threshold (1 shared of 3
        // distinct tokens) but normalized edit similarity stays high, so the
        // pair must still match — and only via the edit signal.
        let a = StubRecipe("e-01", "Spaghetti Bolognese")
        let b = StubRecipe("e-02", "Spagheti Bolognese")
        XCTAssertLessThan(jaccard(titleTokens(a.title), titleTokens(b.title)), 0.5)
        XCTAssertGreaterThanOrEqual(
            levenshteinSimilarity(normalizedTitle(a.title), normalizedTitle(b.title)), 0.8)
        XCTAssertTrue(isDuplicatePair(a, b))
        // Clearly different titles must not pair on edit similarity.
        XCTAssertFalse(isDuplicatePair(
            StubRecipe("e-03", "Spaghetti Bolognese"),
            StubRecipe("e-04", "Chicken Tikka Masala")))
    }

    func testContentSignal() {
        // Same rich content, unrelated titles: only the content signal fires.
        let ings = ["flour", "sugar", "eggs", "butter", "salt", "milk"]
        let steps = ["mix well and bake until golden brown delicious"]
        let a = StubRecipe("c-01", "Alpha Dish", ings: ings, steps: steps)
        let b = StubRecipe("c-02", "Beta Meal", ings: ings, steps: steps)
        XCTAssertEqual(jaccard(titleTokens(a.title), titleTokens(b.title)), 0)
        XCTAssertTrue(isDuplicatePair(a, b))
        // Degenerate stubs (< 6 content tokens/side) never merge on content.
        XCTAssertFalse(isDuplicatePair(
            StubRecipe("c-03", "Gamma Dish"),
            StubRecipe("c-04", "Delta Meal")))
    }

    func testCopyMarkerSignal() {
        // Importer copy markers agree after stripping (the reference rule
        // also matches this form); title Jaccard stays below threshold.
        let a = StubRecipe("m-01", "Salsa")
        let b = StubRecipe("m-02", "Copy of Salsa")
        XCTAssertEqual(strippedCopyTitle(a.title), strippedCopyTitle(b.title))
        XCTAssertFalse(strippedCopyTitle(a.title).isEmpty)
        XCTAssertTrue(isDuplicatePair(a, b))
    }
}
