package com.keepcooking.app

import com.keepcooking.app.shop.adjustQuantity
import com.keepcooking.app.shop.escapeLikePrefix
import com.keepcooking.app.shop.filterSuggestCandidates
import com.keepcooking.app.shop.splitQuantityPrefix
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * Unit tests for the shop stepper/suggest helpers (cubic review fixes):
 * locale-aware numeric prefixes with unit preservation, Unicode-aware
 * prefix filtering, and LIKE metacharacter escaping.
 */
class ShopHelpersTest {

    @Test
    fun adjustQuantityPreservesUnitSuffix() {
        assertEquals("3 lb", adjustQuantity("2 lb", 1.0, Locale.US))
        assertEquals("1 lb", adjustQuantity("2 lb", -1.0, Locale.US))
        assertEquals("501g", adjustQuantity("500g", 1.0, Locale.US))
        assertEquals("1", adjustQuantity("", 1.0, Locale.US))
        assertEquals("", adjustQuantity("", -1.0, Locale.US))
        assertEquals("", adjustQuantity("1", -1.0, Locale.US))
        assertEquals("", adjustQuantity("1", -2.0, Locale.US))
    }

    @Test
    fun adjustQuantityCommaLocale() {
        // Under a comma-decimal locale the suffix survives and the decimal
        // separator round-trips ("1,5 kg" + 1 → "2,5 kg").
        assertEquals("2,5 kg", adjustQuantity("1,5 kg", 1.0, Locale.GERMANY))
        assertEquals("3 Stück", adjustQuantity("2 Stück", 1.0, Locale.GERMANY))
    }

    @Test
    fun splitQuantityPrefixKeepsSuffix() {
        val (num, suffix) = splitQuantityPrefix("2 lb", Locale.US)
        assertEquals(2.0, num!!, 0.0)
        assertEquals(" lb", suffix)
        val (none, whole) = splitQuantityPrefix("a pinch", Locale.US)
        assertNull(none)
        assertEquals("a pinch", whole)
    }

    @Test
    fun filterSuggestCandidatesIsUnicodeAware() {
        val names = listOf("Éclair", "Eclair", "eclairs", "Apple", "  ", "")
        // Lowercase prefix matching (SQLite NOCASE is ASCII-only): "é"
        // matches "Éclair", not just ASCII-e names.
        assertEquals(listOf("Éclair"), filterSuggestCandidates(names, "é"))
        assertEquals(
            listOf("Eclair", "eclairs"),
            filterSuggestCandidates(names, "e"),
        )
        assertEquals(emptyList<String>(), filterSuggestCandidates(names, "  "))
    }

    @Test
    fun escapeLikePrefixEscapesMetacharacters() {
        assertEquals("100\\%", escapeLikePrefix("100%"))
        assertEquals("a\\_b", escapeLikePrefix("a_b"))
        assertEquals("a\\\\b", escapeLikePrefix("a\\b"))
        assertEquals("plain", escapeLikePrefix("plain"))
    }
}
