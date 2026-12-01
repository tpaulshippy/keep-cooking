package com.keepcooking.app.library

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** JVM port of iOS DuplicateFinderTests. */
class DuplicateFinderTest {

    data class Stub(
        override val recipeId: String,
        override val title: String,
        override val ingredientNames: List<String> = listOf("1 tsp salt"),
        override val stepTexts: List<String> = listOf("Cook and serve."),
        override val rating: Double? = 4.0,
        override val categories: List<String> = listOf("dinner"),
        override val photoOriginal: String? = null,
        override val photoThumb: String? = photoOriginal?.let { "thumb.jpg" },
    ) : DuplicableRecipe

    private fun seeds() = listOf(
        Stub("..000001", "Weeknight Miso Salmon", categories = listOf("dinner", "fish"), photoOriginal = "photos/..000001/original.jpg"),
        Stub("..000002", "Margherita Pizza"),
        Stub("..000003", "Chicken Tikka Masala"),
        Stub("..000004", "Avocado Toast"),
        Stub("..000005", "Blueberry Pancakes"),
        Stub("..000006", "Caesar Salad"),
        Stub("..000007", "Beef Tacos"),
        Stub("..000008", "Tomato Basil Soup"),
        Stub("..000009", "Chocolate Chip Cookies", categories = listOf("dessert", "baking"), photoOriginal = "photos/..000009/original.jpg"),
        Stub("..000010", "Banana Bread"),
        Stub("..000011", "Garlic Butter Pasta"),
        Stub("..000012", "Greek Grain Bowl"),
        Stub("..000013", "Lemon Herb Roast Chicken"),
        Stub("..000014", "Vegetable Stir Fry"),
        Stub("..000015", "Rainbow Buddha Bowl"),
    )

    @Test fun `catches title-jaccard abbrev and reference dupes`() {
        // Synthetic dupe pairs (the frozen seeds are all distinct): token
        // reorder, abbreviation expansion, and explicit import references.
        val a = Stub("t-01", "Weeknight Miso Salmon")
        val b = Stub("t-02", "Miso Salmon Weeknight")
        val c = Stub("t-03", "Chocolate Chip Cookies")
        val d = Stub("t-04", "Choc Chip Cookies")
        val e = Stub("t-09", "Salsa Verde")
        val f = Stub("t-10", "dup of Salsa Verde")
        val groups = findDuplicateGroups(listOf(a, b, c, d, e, f))
        fun groupOf(id: String) = groups.firstOrNull { g -> g.any { it.recipeId == id } }?.map { it.recipeId }?.toSet() ?: emptySet()
        assertEquals(setOf("t-01", "t-02"), groupOf("t-02"))
        assertEquals(setOf("t-03", "t-04"), groupOf("t-04"))
        assertEquals(setOf("t-09", "t-10"), groupOf("t-10"))
    }

    @Test fun `distinct seeds do not cluster`() {
        // All 15 frozen seeds are distinct recipes: none may cluster.
        assertTrue(findDuplicateGroups(seeds()).isEmpty())
    }

    @Test fun `self never matches`() {
        val r = Stub("..000009", "Chocolate Chip Cookies")
        assertFalse(isDuplicatePair(r, r))
    }

    @Test fun `merge keeps best photo and unions ingredients`() {
        val a = Stub("..000009", "Chocolate Chip Cookies", ingredientNames = listOf("2 cups flour", "1 tsp salt"), categories = listOf("dessert"), photoOriginal = "photos/short.jpg")
        val b = Stub("..000015", "Choc Chip Cookies", ingredientNames = listOf("1 TSP Salt", "1 cup choc chips"), categories = listOf("baking"), photoOriginal = "photos/a-much-longer-higher-resolution-key.jpg")
        val plan = planMerge(listOf(a, b)) ?: throw AssertionError("expected a merge plan")
        assertEquals("photos/a-much-longer-higher-resolution-key.jpg", plan.bestPhotoOriginal)
        assertEquals(3, plan.mergedIngredientNames.size)
        assertEquals(1, plan.mergedIngredientNames.count { it.lowercase().contains("salt") })
        assertEquals(setOf("baking", "dessert"), plan.mergedCategories.toSet())
        assertEquals(1, plan.absorbedIds.size)
        assertFalse(plan.absorbedIds.contains(plan.survivorId))
    }

    @Test fun `merge needs a pair`() {
        assertNull(planMerge(listOf(Stub("..000001", "Solo"))))
    }

    @Test fun `abbreviation normalization`() {
        assertEquals(listOf("chocolate", "chip", "cookies"), titleTokens("Choc-Chip Cookies!"))
        assertTrue(jaccard(titleTokens("Choc Chip Cookies"), titleTokens("Chocolate Chip Cookies")) >= 0.5)
    }

    @Test fun `reference signal`() {
        assertEquals("09", referenceFragment("dup of 09"))
        assertEquals("salsa", strippedCopyTitle("Salsa (1)"))
        assertEquals("salsa", strippedCopyTitle("Copy of Salsa"))
        val target = Stub("..000009", "Chocolate Chip Cookies")
        assertTrue(isDuplicatePair(Stub("..000013", "dup of 09"), target))
        assertFalse(isDuplicatePair(Stub("..000099", "dup of 42"), target))
    }

    // MARK: - Cubic fixes: blank titles + exact-only references

    @Test fun `blank titles never match on title signals`() {
        assertFalse(isDuplicatePair(Stub("a", ""), Stub("b", "")))
        assertFalse(isDuplicatePair(Stub("a", "!!!"), Stub("b", "???")))
        assertFalse(isDuplicatePair(Stub("a", "   "), Stub("b", "!!!")))
    }

    @Test fun `reference substring does not match`() {
        // "choc" is a mere substring of the normalized title — not an exact
        // title hit and not an id suffix — so no duplicate.
        val target = Stub("..000009", "Chocolate Chip Cookies")
        assertFalse(isDuplicatePair(Stub("..000099", "dup of choc"), target))
    }

    @Test fun `reference exact title matches`() {
        // "Bread" vs "dup of Bread": Jaccard 1/3, edit similarity ~0.42,
        // no content match — only the exact-reference branch can fire.
        val target = Stub("t-bread", "Bread")
        assertTrue(isDuplicatePair(Stub("r-dup", "dup of Bread"), target))
    }
}
