package com.keepcooking.app.plan

import com.keepcooking.app.cook.scaleFactor
import com.keepcooking.app.cook.scaledDisplay
import com.keepcooking.app.cook.scaledQuantity
import com.keepcooking.app.shop.guessAisle
import java.net.URLEncoder
import java.nio.charset.StandardCharsets

/**
 * Week aggregation + webcal feed — port of
 * apps/ios/Features/Plan/PlanAggregation.swift (pure).
 *   - [aggregateWeekToList]: plans for a week -> merged shopping-list lines,
 *     quantities scaled (plan.servings vs recipe.servings) and summed by
 *     (lowercased name + unit). Display strings use scaler fractions.
 *   - [planFeedSubscribeUrl]: https://.../plans/feed.ics -> webcal:// subscribe URL.
 *
 * INTENTIONAL DIVERGENCE from iOS aggregateWeekToList (cubic round-2 P2;
 * mirroring to Swift deferred — do not "fix" one side without the other):
 * null-quantity (unmeasured) dedupe is per (name, unit) here, but per
 * name only on iOS (it ignores the unit when checking for an existing
 * unmeasured line). E.g. "Salt" by weight vs by volume stay two lines on
 * Android but collapse to the first occurrence's line on iOS. Android is
 * stricter (more granular); measured-line merging is identical.
 */

/** One recipe's contribution to a shopping list. */
data class PlanGroceryInput(
    val name: String,
    val quantity: Double?,
    val unit: String,
    /** Servings the recipe as written makes. */
    val baseServings: Double,
    /** Servings the plan entry calls for (null = as written). */
    val targetServings: Double? = null,
    val recipeId: String? = null,
)

/** One merged shopping-list line. */
data class AggregatedItem(
    val name: String, // display-cased from first occurrence
    val unit: String,
    val totalQuantity: Double?, // null when all inputs unmeasured
    val recipeIds: List<String> = emptyList(),
    val aisle: String = "",
) {
    /** "1½ cups flour" / "Salt" when unmeasured. */
    val display: String
        get() {
            val q = totalQuantity ?: return name
            return scaledDisplay(name = name, quantity = q, unit = unit, factor = 1.0)
        }
}

/**
 * Aggregates a week's grocery inputs into merged list lines.
 * Same (name.lowercased(), unit.lowercased()) merge; unmeasured inputs
 * contribute a nil-quantity line per (name, unit) — never absorbing measured
 * ones — and merge provenance ids when the same (name, unit) recurs.
 */
fun aggregateWeekToList(inputs: List<PlanGroceryInput>): List<AggregatedItem> {
    val measured = LinkedHashMap<String, AggregatedItem>()
    val unmeasured = mutableListOf<AggregatedItem>()

    for (input in inputs) {
        val target = input.targetServings ?: input.baseServings
        val factor = scaleFactor(baseServings = input.baseServings, targetServings = target)
        val key = "${input.name.lowercase()}\u001F${input.unit.lowercase()}"
        val q = scaledQuantity(input.quantity, factor)
        if (q == null) {
            // Null-quantity dedupe is per (name, unit): "Salt" by weight vs by
            // volume are different lines. Repeats merge provenance ids.
            val existingUnmeasured = unmeasured.firstOrNull {
                it.name.lowercase() == input.name.lowercase() &&
                    it.unit.lowercase() == input.unit.lowercase()
            }
            if (existingUnmeasured == null) {
                unmeasured.add(
                    AggregatedItem(
                        name = input.name,
                        unit = input.unit,
                        totalQuantity = null,
                        recipeIds = input.recipeId?.let { listOf(it) } ?: emptyList(),
                        aisle = guessAisle(input.name),
                    ),
                )
            } else if (input.recipeId != null && input.recipeId !in existingUnmeasured.recipeIds) {
                val idx = unmeasured.indexOf(existingUnmeasured)
                unmeasured[idx] = existingUnmeasured.copy(
                    recipeIds = existingUnmeasured.recipeIds + input.recipeId,
                )
            }
            continue
        }
        val existing = measured[key]
        if (existing != null) {
            val ids = existing.recipeIds.toMutableList()
            if (input.recipeId != null && input.recipeId !in ids) ids.add(input.recipeId)
            measured[key] = existing.copy(
                totalQuantity = (existing.totalQuantity ?: 0.0) + q,
                recipeIds = ids,
            )
        } else {
            measured[key] = AggregatedItem(
                name = input.name,
                unit = input.unit,
                totalQuantity = q,
                recipeIds = input.recipeId?.let { listOf(it) } ?: emptyList(),
                aisle = guessAisle(input.name),
            )
        }
    }
    return measured.values.toList() + unmeasured
}

/**
 * Builds the subscribe URL for Lane 1 GET /plans/feed.ics.
 * `https://api.example.com/plans/feed.ics?...` -> `webcal://...` so a
 * calendar app offers a subscribe sheet.
 */
fun planFeedSubscribeUrl(baseUrl: String, householdId: String): String? {
    val trimmed = baseUrl.trimEnd('/')
    if (trimmed.isEmpty() || householdId.isEmpty()) return null
    // Percent-encode the query value (parity with iOS URLComponents
    // queryItems: space -> %20, "&" -> %26, ...).
    val encoded = URLEncoder.encode(householdId, StandardCharsets.UTF_8.toString()).replace("+", "%20")
    val https = "$trimmed/plans/feed.ics?householdId=$encoded"
    return when {
        https.startsWith("https://") -> "webcal://" + https.removePrefix("https://")
        https.startsWith("http://") -> "webcal://" + https.removePrefix("http://")
        else -> null
    }
}
