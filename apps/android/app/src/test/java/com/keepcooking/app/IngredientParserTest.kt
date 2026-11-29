package com.keepcooking.app.ingest

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** JVM port of iOS IngredientParserTests (parser + detector + OCR splitter + clip host). */
class IngredientParserTest {

    @Test fun `unicode half`() {
        val p = IngredientParser.parse("½ cup sugar")
        assertEquals(0.5, p.quantity ?: -1.0, 0.001)
        assertEquals("cup", p.unit)
        assertEquals("sugar", p.name)
    }

    @Test fun `ascii fraction`() {
        val p = IngredientParser.parse("1/2 tsp salt")
        assertEquals(0.5, p.quantity ?: -1.0, 0.001)
        assertEquals("tsp", p.unit)
        assertEquals("salt", p.name)
    }

    @Test fun `mixed number`() {
        val p = IngredientParser.parse("1 1/2 cups flour")
        assertEquals(1.5, p.quantity ?: -1.0, 0.001)
        assertEquals("cup", p.unit)
        assertEquals("flour", p.name)
    }

    @Test fun `attached unicode`() {
        val p = IngredientParser.parse("1½ cups flour")
        assertEquals(1.5, p.quantity ?: -1.0, 0.001)
        assertEquals("cup", p.unit)
    }

    @Test fun `range cloves`() {
        val p = IngredientParser.parse("2-3 cloves garlic")
        assertEquals(2.5, p.quantity ?: -1.0, 0.001)
        assertEquals("clove", p.unit)
        assertEquals("garlic", p.name)
        assertEquals("2-3", p.quantityText)
    }

    @Test fun `tablespoon variants`() {
        for (line in listOf("2 tbsp miso", "2 tablespoon miso", "2 tablespoons miso")) {
            val p = IngredientParser.parse(line)
            assertEquals("tbsp", p.unit)
            assertEquals("miso", p.name)
        }
    }

    @Test fun `metric units`() {
        assertEquals("g", IngredientParser.parse("200 g salmon").unit)
        assertEquals("ml", IngredientParser.parse("250 ml cream").unit)
        assertEquals("oz", IngredientParser.parse("8 oz mushrooms").unit)
        assertEquals("cup", IngredientParser.parse("2 cups rice").unit)
        assertEquals("tsp", IngredientParser.parse("1 tsp salt").unit)
    }

    @Test fun `bare name`() {
        val p = IngredientParser.parse("salt to taste")
        assertNull(p.quantity)
        assertEquals("salt to taste", p.name)
        assertEquals("salt to taste", p.display)
    }

    @Test fun `empty line`() {
        val p = IngredientParser.parse("   ")
        assertNull(p.quantity)
        assertEquals("", p.name)
    }

    @Test fun `parse lines skips blanks`() {
        assertEquals(2, IngredientParser.parseLines("1 cup rice\n\n1 tsp salt\n").size)
    }

    @Test fun `fraction string`() {
        assertEquals("1 1/2", IngredientParser.fractionString(1.5))
        assertEquals("1/2", IngredientParser.fractionString(0.5))
        assertEquals("2", IngredientParser.fractionString(2.0))
    }

    @Test fun `detector finds url`() {
        assertNotNull(ClipboardDetector.firstUrl("check https://www.allrecipes.com/recipe/123 yum"))
        assertNull(ClipboardDetector.firstUrl("no link here"))
    }

    @Test fun `detector looks like recipe`() {
        assertTrue(ClipboardDetector.looksLikeRecipe("https://example.com/soup"))
        assertTrue(ClipboardDetector.looksLikeRecipe("1 cup rice\n2 eggs\n"))
        assertFalse(ClipboardDetector.looksLikeRecipe("hello world"))
    }

    @Test fun `ocr splitter`() {
        val draft = OcrSplitter.split(listOf("Cream of Mushroom", "8 oz mushrooms", "2 cups cream", "Simmer 20 minutes."))
        assertEquals("Cream of Mushroom", draft.title)
        assertEquals(2, draft.ingredientLines.size)
        assertEquals(listOf("Simmer 20 minutes."), draft.stepLines)
    }

    @Test fun `step marker not quantity`() {
        for (line in listOf(
            "1. In medium bowl stir together flour, sugar,",
            "2. Heat griddle over medium heat.",
            "3) For each pancake pour batter."
        )) {
            assertNull(line, IngredientParser.parse(line).quantity)
        }
        assertTrue(IngredientParser.isStepMarker("1."))
        assertTrue(IngredientParser.isStepMarker("2)"))
        assertFalse(IngredientParser.isStepMarker("1.5"))
        assertFalse(IngredientParser.isStepMarker("375°F."))
    }

    @Test fun `pure decimal still quantity`() {
        val p = IngredientParser.parse("1.5 cups flour")
        assertEquals(1.5, p.quantity ?: -1.0, 0.001)
        assertEquals("cup", p.unit)
        assertNull(IngredientParser.parse("375°F.").quantity)
    }

    @Test fun `step marker strips to quantity`() {
        val p = IngredientParser.parse("1. 2 cups flour")
        assertEquals(2.0, p.quantity ?: -1.0, 0.001)
        assertEquals("cup", p.unit)
        assertEquals("flour", p.name)
        val q = IngredientParser.parse("2) 1 tsp salt")
        assertEquals(1.0, q.quantity ?: -1.0, 0.001)
        assertEquals("tsp", q.unit)
        assertEquals("salt", q.name)
    }

    @Test fun `bare step marker alone`() {
        val p = IngredientParser.parse("1.")
        assertNull(p.quantity)
        assertEquals("1.", p.name)
        val q = IngredientParser.parse("2)")
        assertNull(q.quantity)
        assertEquals("2)", q.name)
    }

    @Test fun `temperature and duration not ingredients`() {
        for (line in listOf("375 F", "375F oven", "375 degrees", "375°F", "15 minutes until golden.")) {
            assertNull(line, IngredientParser.parse(line).quantity)
        }
        // Short unitless noun phrases still count.
        assertEquals(4.0, IngredientParser.parse("4 salmon fillets").quantity ?: -1.0, 0.001)
        assertEquals(1.0, IngredientParser.parse("1 large egg").quantity ?: -1.0, 0.001)
        // Long unitless sentences are steps, not ingredients.
        assertNull(IngredientParser.parse("2 sifted scoops of flour folded gently into batter").quantity)
    }

    @Test fun `bare numbered marker skipped`() {
        assertEquals("", OcrSplitter.numberedStepBody("1."))
        assertEquals("", OcrSplitter.numberedStepBody("2)"))
        assertNull(OcrSplitter.numberedStepBody("1.5 cups flour"))
        val draft = OcrSplitter.split(listOf("Title", "1.", "Do stuff."))
        assertEquals(listOf("Do stuff."), draft.stepLines)
    }

    @Test fun `compound hyphen join`() {
        assertEquals(
            listOf("all-purpose flour"),
            OcrSplitter.joinHyphenBreaks(listOf("all-", "purpose flour")),
        )
        assertEquals(
            listOf("self-rising flour"),
            OcrSplitter.joinHyphenBreaks(listOf("self-", "rising flour")),
        )
        assertEquals(
            listOf("additional milk"),
            OcrSplitter.joinHyphenBreaks(listOf("addi-", "tional milk")),
        )
    }

    @Test fun `yield header generic`() {
        assertTrue(OcrSplitter.isYieldHeader("Makes 4 servings"))
        assertTrue(OcrSplitter.isYieldHeader("Serves 4"))
        assertTrue(OcrSplitter.isYieldHeader("PREP: 10 MIN COOK: 15 MIN YIELD: NINE 4-INCH PANCAKES"))
        // A header in the middle of the page is skipped wherever it appears.
        val draft = OcrSplitter.split(
            listOf("Soup", "1 cup rice", "Serves 4", "Stir well and serve."),
        )
        assertEquals(listOf("1 cup rice"), draft.ingredientLines)
        assertEquals(listOf("Stir well and serve."), draft.stepLines)
    }

    @Test fun `yield header refinements`() {
        // Leading MAKES/SERVES headers need a following digit to skip.
        assertTrue(OcrSplitter.isYieldHeader("Makes 4 servings"))
        assertTrue(OcrSplitter.isYieldHeader("Serves 4"))
        // Bare verbs are steps, not headers — kept.
        assertFalse(OcrSplitter.isYieldHeader("Make the batter"))
        assertFalse(OcrSplitter.isYieldHeader("Serve warm with syrup."))
        // NINE+PANCAKES only counts in header shape (■/PREP/COOK/YIELD/INCH).
        assertTrue(OcrSplitter.isYieldHeader("PREP: 5 min COOK: 10 min ■ NINE 4-INCH PANCAKES"))
        assertFalse(OcrSplitter.isYieldHeader("Divide into nine pancakes"))
        // Kept lines still land in steps, skipped lines never do.
        val draft = OcrSplitter.split(
            listOf(
                "Pancakes",
                "PREP: 5 min COOK: 10 min ■ NINE 4-INCH PANCAKES",
                "Serves 4",
                "Make the batter.",
                "Serve warm with syrup.",
                "Divide into nine pancakes.",
            ),
        )
        assertEquals(listOf("Make the batter.", "Serve warm with syrup.", "Divide into nine pancakes."), draft.stepLines)
        assertEquals(5, draft.prepMinutes)
        assertEquals(10, draft.cookMinutes)
    }

    @Test fun `minutes after hours and minutes`() {
        assertEquals(75, OcrSplitter.minutesAfter("COOK", "COOK: 1 HR 15 MIN"))
        assertEquals(90, OcrSplitter.minutesAfter("PREP", "PREP: 1 hour 30 minutes"))
        assertEquals(10, OcrSplitter.minutesAfter("PREP", "PREP: 10"))
        assertNull(OcrSplitter.minutesAfter("PREP", "PREP: 20000 MIN"))
        assertNull(OcrSplitter.minutesAfter("PREP", "PREP: 20000"))
        // Combined header stays scoped per label.
        assertEquals(10, OcrSplitter.minutesAfter("PREP", "PREP: 10 MIN COOK: 15 MIN"))
        assertEquals(15, OcrSplitter.minutesAfter("COOK", "PREP: 10 MIN COOK: 15 MIN"))
    }

    @Test fun `compound hyphen join pantry prefixes`() {
        assertEquals(
            listOf("gluten-free flour"),
            OcrSplitter.joinHyphenBreaks(listOf("gluten-", "free flour")),
        )
        assertEquals(
            listOf("prepare the pan"),
            OcrSplitter.joinHyphenBreaks(listOf("pre-", "pare the pan")),
        )
    }

    @Test fun `ocr draft times and footnote`() {
        val pancake = OcrSplitter.split(pancakeOcrLines)
        assertEquals(10, pancake.prepMinutes)
        assertEquals(15, pancake.cookMinutes)
        assertTrue(pancake.footnote.contains("maple"))
        val custom = OcrSplitter.split(
            listOf("Soup", "PREP: 5 MIN COOK: 10 MIN", "1 cup rice", "Stir well."),
        )
        assertEquals(5, custom.prepMinutes)
        assertEquals(10, custom.cookMinutes)
        assertEquals(listOf("1 cup rice"), custom.ingredientLines)
        assertEquals(listOf("Stir well."), custom.stepLines)
    }

    @Test fun `large egg keeps name`() {
        val p = IngredientParser.parse("1 large egg")
        assertEquals(1.0, p.quantity ?: -1.0, 0.001)
        assertEquals("", p.unit)
        assertEquals("large egg", p.name)
    }

    @Test fun `hyphen join`() {
        assertEquals(
            listOf("additional milk", "stir."),
            OcrSplitter.joinHyphenBreaks(listOf("addi-", "tional milk", "stir."))
        )
        assertEquals(
            listOf("if necessary."),
            OcrSplitter.joinHyphenBreaks(listOf("if neces-", "sary."))
        )
        // Uppercase next line = real hyphen, keep separate.
        assertEquals(
            listOf("well-", "Stir."),
            OcrSplitter.joinHyphenBreaks(listOf("well-", "Stir."))
        )
    }

    @Test fun `pancake ocr grouping`() {
        val draft = OcrSplitter.split(pancakeOcrLines)
        assertEquals("Pancakes", draft.title)
        assertEquals(draft.ingredientLines.toString(), 7, draft.ingredientLines.size)
        if (draft.stepLines.size < 3) {
            fail("expected 3 steps, got ${draft.stepLines}")
            return
        }
        assertEquals(draft.stepLines.toString(), 3, draft.stepLines.size)
        assertTrue(draft.stepLines[0].startsWith("In medium bowl"))
        assertTrue(draft.stepLines[0].contains("additional 1 to 2 tablespoons milk if necessary."))
        assertTrue(draft.stepLines[1].startsWith("Heat griddle"))
        assertTrue(draft.stepLines[2].startsWith("For each pancake"))
        assertTrue(draft.stepLines[2].contains("maple syrup"))
        assertFalse(draft.ingredientLines.joinToString(" ").contains("PREP"))
        assertFalse(draft.ingredientLines.joinToString(" ").contains("maple"))
    }

    @Test fun `clip host`() {
        assertEquals("www.allrecipes.com", clipHost("https://www.allrecipes.com/recipe/123"))
        assertEquals("caption-only", clipHost(null))
    }

    companion object {
        /** Vision-style pancake page: one entry per visual line, hyphen breaks,
         * fragmented steps, PREP/COOK/YIELD header, "*" footnote. */
        val pancakeOcrLines = listOf(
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
        )
    }
}
