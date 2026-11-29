package com.keepcooking.app.shop

import com.keepcooking.app.plan.AggregatedItem
import com.keepcooking.app.plan.PlanGroceryInput
import com.keepcooking.app.plan.aggregateWeekToList
import java.text.NumberFormat
import java.text.ParsePosition
import java.util.Locale

/**
 * Aisle sorting + pantry helpers — port of
 * apps/ios/Features/Shop/ShopHelpers.swift (pure).
 */

/** Canonical aisle order. Unknown aisles sort after known ones, alphabetically. */
val canonicalAisles = listOf(
    "produce", "bakery", "deli", "meat", "seafood",
    "dairy", "frozen", "canned goods", "dry goods", "pasta",
    "baking", "spices", "snacks", "beverages", "household",
)

/** Canonical display names (match web/iOS): Frozen/Dairy/Produce/…. */
val canonicalAisleDisplayNames = listOf(
    "Produce", "Bakery", "Deli", "Meat", "Seafood",
    "Dairy", "Frozen", "Canned Goods", "Dry Goods", "Pasta",
    "Baking", "Spices", "Snacks", "Beverages", "Household", "Other",
)

/** Sort key: (known-aisle rank, aisle name, item name), all lowercased. */
fun aisleSortKey(aisle: String, name: String): Triple<Int, String, String> {
    val a = aisle.trim().lowercase()
    if (a.isEmpty()) return Triple(Int.MAX_VALUE - 1, "", name.lowercase()) // unfiled: last-ish
    val rank = canonicalAisles.indexOf(a)
    if (rank >= 0) return Triple(rank, a, name.lowercase())
    return Triple(canonicalAisles.size, a, name.lowercase())
}

/** Normalized aisle key: trimmed + lowercased, so values differing only by case/whitespace group together. */
fun normalizedAisleKey(aisle: String): String = aisle.trim().lowercase()

/**
 * Local heuristic: keyword → canonical display aisle.
 * Port of web aggregate.ts AISLE_RULES (evaluation order matters):
 * Frozen → Dairy → Snacks → Seafood → Meat → Beverages → Canned Goods →
 * Pasta → Produce → Baking → Bakery → Deli → Spices → Dry Goods → Household.
 * Unknown → "Other".
 *
 * Single-word keywords match whole tokens (lowercase split on
 * non-alphanumerics) so "eggplant" ≠ egg, "foil" ≠ oil, "graham" ≠ ham;
 * multiword phrases match via contains ("tomato paste", "cake mix").
 */
fun guessAisle(name: String): String {
    val n = name.lowercase()
    val words = n.split(Regex("[^\\p{L}\\p{N}]+")).filter { it.isNotEmpty() }.toSet()
    fun word(vararg keys: String): Boolean = keys.any { it in words }
    fun any(vararg keys: String): Boolean = keys.any { n.contains(it) }

    // Frozen first: "frozen pizza" must not fall through to Bakery.
    if (any("frozen", "ice cream", "frozen pizza") || word("peas")) return "Frozen"
    // Dairy before Snacks: "chocolate milk" is Dairy.
    if (any("milk", "cheese", "yogurt", "yoghurt", "butter", "cream", "parmesan", "mozzarella") ||
        word("egg", "eggs")
    ) return "Dairy"
    // Snacks before Produce: "potato chips" contains potato, "chocolate chips"
    // must not fall through to baking/dry-goods.
    if (any(
            "chocolate", "snack", "popcorn", "pretzel", "nachos",
            "granola bar", "trail mix",
        ) || word(
            "chip", "chips", "cracker", "crackers", "cookie", "cookies",
            "candy", "candies", "peanut", "peanuts", "almond", "almonds",
            "walnut", "walnuts", "cashew", "cashews", "nut", "nuts",
        )
    ) return "Snacks"
    // Seafood before Meat; "fish sauce" is not seafood.
    if ((any(
            "seafood", "shrimp", "salmon", "tuna", "tilapia", "shellfish",
            "oyster", "clam", "mussel", "crab", "lobster", "anchov", "surimi",
        ) || word("cod", "fish")) && !n.contains("fish sauce")
    ) return "Seafood"
    if (any("chicken", "beef", "pork", "turkey", "bacon", "sausage", "steak", "meat") || word("ham")) return "Meat"
    if (any("coffee", "tea", "juice", "wine", "beer", "soda", "cola", "beverage", "water", "lemonade")) return "Beverages"
    // Canned Goods before Produce/Pasta/Dry Goods: "tomato paste" and
    // "canned beans" must not land in Produce or Dry Goods.
    if (any("canned", "soup", "broth", "tomato paste") || word("can", "cans", "stock")) return "Canned Goods"
    if (any("pasta", "spaghetti", "ramen", "noodle", "lasagna", "macaroni", "penne")) return "Pasta"
    // Produce: fresh peppers only — bare "pepper" belongs to Spices.
    if (any(
            "apple", "banana", "avocado", "onion", "garlic", "tomato",
            "lettuce", "spinach", "potato", "carrot", "lemon", "lime", "herb",
            "parsley", "cilantro", "basil", "eggplant", "mushroom", "cucumber",
            "broccoli", "kale", "fruit", "vegetable", "orange", "berry", "berries",
            "bell pepper", "jalapeño", "jalapeno", "habanero", "sweet pepper",
            "chili pepper", "pepperoncini", "banana pepper",
        )
    ) return "Produce"
    // Baking before Bakery: "muffin mix" is Baking, plain "muffin" is Bakery.
    if (any("flour", "yeast", "vanilla", "cocoa", "frosting", "brownie", "cake mix", "muffin mix", "baking powder", "baking soda") ||
        word("sugar", "baking")
    ) return "Baking"
    if (any(
            "bread", "tortilla", "bagel", "croissant", "muffin", "donut",
            "doughnut", "pastry", "pita", "dough", "roll",
        ) || word("bun", "pizza")
    ) return "Bakery"
    if (any("deli", "hummus", "charcuterie", "salami", "prosciutto")) return "Deli"
    if (any(
            "spice", "cinnamon", "curry", "masala", "thyme", "rosemary", "sage",
            "turmeric", "cayenne", "seasoning", "salsa", "ketchup", "mustard",
            "mayo", "mayonnaise", "vinegar", "paprika", "cumin", "oregano",
            "bay leaf", "soy sauce", "hot sauce",
        ) || word("salt", "pepper")
    ) return "Spices"
    if (any("rice", "bean", "lentil", "oat", "cereal", "honey", "quinoa") || word("oil")) return "Dry Goods"
    if (any(
            "soap", "detergent", "cleaner", "toilet", "napkin", "sponge",
            "toothpaste", "deodorant", "lotion", "diaper", "wipe", "wipes",
            "tissue", "battery", "lightbulb", "paper towel", "trash bag",
        ) || word("foil")
    ) return "Household"
    return "Other"
}

fun <T> aisleGroupedNames(items: List<T>, aisleOf: (T) -> String, nameOf: (T) -> String): List<String> {
    // Dedupe on the normalized key; keep the first-seen raw value as the
    // section representative so identical inputs render byte-identically.
    val seen = LinkedHashMap<String, String>()
    for (item in items) {
        val raw = aisleOf(item)
        val key = normalizedAisleKey(raw)
        if (!seen.containsKey(key)) seen[key] = raw
    }
    return seen.values.sortedWith { l, r ->
        val kl = aisleSortKey(aisle = l, name = "")
        val kr = aisleSortKey(aisle = r, name = "")
        when {
            kl.first != kr.first -> kl.first.compareTo(kr.first)
            else -> kl.second.compareTo(kr.second)
        }
    }
}

enum class ExpiryStatus {
    EXPIRED,
    EXPIRING_SOON, // within 7 days
    FRESH,
    NO_DATE,
}

/**
 * Classifies an expiry date relative to [nowMillis] (default: today).
 * Times are epoch millis.
 */
fun expiryStatus(expiresAtMillis: Long?, nowMillis: Long = System.currentTimeMillis()): ExpiryStatus {
    if (expiresAtMillis == null) return ExpiryStatus.NO_DATE
    if (expiresAtMillis < nowMillis) return ExpiryStatus.EXPIRED
    val weekOut = nowMillis + 7L * 24 * 60 * 60 * 1000
    if (expiresAtMillis <= weekOut) return ExpiryStatus.EXPIRING_SOON
    return ExpiryStatus.FRESH
}

/**
 * True when [quantity] is at/below the low-stock [threshold].
 * Both are free-text ("2", "500g"); compares numeric prefixes when possible,
 * otherwise falls back to non-empty equality (any stock beats empty).
 */
fun isLowStock(quantity: String, threshold: String): Boolean {
    val q = quantity.trim()
    val t = threshold.trim()
    if (t.isEmpty()) return false // no threshold set
    if (q.isEmpty()) return true // nothing left
    val qn = q.takeWhile { it.isDigit() || it == '.' }.toDoubleOrNull()
    val tn = t.takeWhile { it.isDigit() || it == '.' }.toDoubleOrNull()
    if (qn != null && tn != null && (qn > 0 || tn > 0)) {
        return qn <= tn
    }
    return false
}

/**
 * Adds one recipe's ingredients to a list, scaled to target servings.
 * Pure helper so the sheet + tests share logic.
 */
fun recipeLinesToList(inputs: List<PlanGroceryInput>): List<AggregatedItem> =
    aggregateWeekToList(inputs)

/**
 * Escapes SQL LIKE metacharacters (`%`, `_`, `\`) in a user prefix so DAO
 * prefix queries match literally. Used with `... LIKE :prefix || '%'
 * ESCAPE '\'` (see Daos suggestNames).
 */
fun escapeLikePrefix(prefix: String): String =
    prefix.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")

/**
 * Unicode-aware prefix filter for suggest/autocomplete: SQLite NOCASE is
 * ASCII-only, so DAO rows are filtered here with [String.lowercase] +
 * [String.startsWith], then sorted and capped. Small tables — correctness
 * over SQL cleverness.
 */
fun filterSuggestCandidates(candidates: List<String>, prefix: String, limit: Int = 20): List<String> {
    val q = prefix.trim().lowercase()
    if (q.isEmpty()) return emptyList()
    return candidates.asSequence()
        .map { it.trim() }
        .filter { it.isNotEmpty() }
        .distinctBy { it.lowercase() }
        .filter { it.lowercase().startsWith(q) }
        .sortedBy { it.lowercase() }
        .take(limit)
        .toList()
}

/**
 * Splits free-text quantity ("2 lb", "1,5 kg") into its locale-aware numeric
 * prefix and the remaining unit suffix ("lb", "kg"). Returns
 * `null to <whole text>` when there is no leading number.
 */
fun splitQuantityPrefix(text: String, locale: Locale = Locale.getDefault()): Pair<Double?, String> {
    val t = text.trimStart()
    if (t.isEmpty()) return null to ""
    val run = Regex("^[+-]?[\\p{Nd}\\s.,'ʼ’`]*").find(t)?.value.orEmpty()
    val nf = NumberFormat.getNumberInstance(locale)
    var head = run.trimEnd()
    while (head.isNotEmpty()) {
        val pos = ParsePosition(0)
        val num = runCatching { nf.parse(head, pos) }.getOrNull()
        if (num != null && pos.index == head.length) {
            // Keep the original separator between number and unit so
            // "500g" stays glued and "2 lb" keeps its space.
            return num.toDouble() to t.substring(head.length)
        }
        head = head.dropLast(1).trimEnd()
    }
    return null to text
}

/** Formats a stepped quantity in [locale] (no grouping; ≤3 decimals). */
fun formatSteppedQuantity(value: Double, locale: Locale = Locale.getDefault()): String {
    return if (value % 1.0 == 0.0) {
        NumberFormat.getIntegerInstance(locale).apply { isGroupingUsed = false }.format(value.toLong())
    } else {
        NumberFormat.getNumberInstance(locale).apply {
            isGroupingUsed = false
            maximumFractionDigits = 3
        }.format(value)
    }
}

/**
 * Applies a +/- step to a free-text quantity, preserving the unit suffix
 * ("2 lb" + 1 → "3 lb"; "1,5 kg" + 1 → "2,5 kg" under comma locales).
 * Results ≤ 0 clear the field (matches the low-stock "nothing left" state).
 */
fun adjustQuantity(text: String, delta: Double, locale: Locale = Locale.getDefault()): String {
    val trimmed = text.trim()
    if (trimmed.isEmpty()) return if (delta > 0) formatSteppedQuantity(delta, locale) else ""
    val (num, suffix) = splitQuantityPrefix(trimmed, locale)
    val base = num ?: if (delta > 0) 0.0 else 1.0
    val next = base + delta
    if (next <= 0) return ""
    return formatSteppedQuantity(next, locale) + suffix
}
