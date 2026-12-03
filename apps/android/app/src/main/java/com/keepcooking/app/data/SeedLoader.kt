package com.keepcooking.app.data

import android.content.Context
import android.util.Log
import java.time.Instant
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/**
 * Loads bundled seed recipes from src/main/assets/seed/ JSON files into Room.
 * Parity with iOS SeedLoader: one-shot, idempotent, airplane-mode friendly.
 */
class SeedLoader(
    private val context: Context,
    private val db: AppDatabase,
    private val deviceId: String = "seed",
) {
    data class Result(val loaded: Int, val skipped: Int)

    private val json = Json { ignoreUnknownKeys = true }

    suspend fun seedIfNeeded(): Result {
        // No global count() early-skip: an interrupted seed must retry on the
        // next launch. Each file is still idempotent via the per-ID check in
        // insertSeed, so completed recipes are skipped individually.
        var loaded = 0
        var skipped = 0
        val files = (context.assets.list("seed") ?: emptyArray()).sorted()
        for (file in files) {
            if (!file.endsWith(".json")) continue
            try {
                val text = context.assets.open("seed/$file").bufferedReader().use { it.readText() }
                if (insertSeed(text)) loaded++ else skipped++
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w("SeedLoader", "seed skipped for $file", e)
                skipped++
            }
        }
        return Result(loaded, skipped)
    }

    /**
     * Launch-time healing only: repairs children/photos of seed recipes that
     * already exist, but never inserts a missing recipe. Fresh installs stay
     * empty — demo content is opt-in via [seedIfNeeded] from the empty-state
     * button. Parity with iOS (no auto-seed in seedIfNeeded).
     */
    suspend fun healExisting() {
        val files = (context.assets.list("seed") ?: emptyArray()).sorted()
        for (file in files) {
            if (!file.endsWith(".json")) continue
            try {
                val text = context.assets.open("seed/$file").bufferedReader().use { it.readText() }
                val root = json.parseToJsonElement(text).jsonObject
                val id = root.string("id") ?: continue
                val existing = db.recipes().byId(id) ?: continue
                repairSeedChildren(id, root, existing.deviceId)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w("SeedLoader", "heal skipped for $file", e)
            }
        }
    }

    private suspend fun insertSeed(text: String): Boolean {
        val root = json.parseToJsonElement(text).jsonObject
        val id = root.string("id") ?: UUID.randomUUID().toString()
        val now = root.string("updatedAt")?.let { runCatching { Instant.parse(it).toEpochMilli() }.getOrNull() }
            ?: System.currentTimeMillis()
        val existing = db.recipes().byId(id)
        if (existing != null) {
            if (existing.deleted) {
                // Explicit opt-in reload revives user-deleted demos: clear
                // the tombstone with a fresh timestamp so the revive wins
                // LWW over the deletion on the next sync.
                db.recipes().upsert(existing.copy(deleted = false, updatedAt = System.currentTimeMillis()))
                repairSeedChildren(id, root, existing.deviceId)
                return true
            }
            // A crash between the parent write and the child writes used to
            // leave a parent with no children forever (the early skip below).
            // Room @Transaction can't span these DAOs from here, so heal the
            // child rows before skipping instead.
            repairSeedChildren(id, root, existing.deviceId)
            return false
        }

        val recipe = RecipeEntity(
            id = id,
            householdId = root.string("householdId") ?: "hh-demo",
            title = root.string("title") ?: "Untitled",
            recipeDescription = root.string("description") ?: "",
            servings = root.double("servings") ?: 4.0,
            prepMinutes = root.int("prepMinutes"),
            cookMinutes = root.int("cookMinutes"),
            rating = root.double("rating"),
            source = root.string("source") ?: "",
            sourceUrl = root.string("sourceUrl") ?: "",
            categoriesJson = root["categories"]?.jsonArray.toStringListJson(),
            photoOriginal = root.jsonObject["photoKeys"]?.jsonObject?.string("original"),
            photoLarge1024 = root.jsonObject["photoKeys"]?.jsonObject?.string("large1024"),
            photoThumb = root.jsonObject["photoKeys"]?.jsonObject?.string("thumb"),
            updatedAt = now,
            deviceId = root.string("deviceId") ?: deviceId,
            deleted = root.bool("deleted") ?: false,
        )
        db.recipes().upsert(recipe)
        db.ingredients().upsertAll(seedIngredients(root, id, now, recipe.deviceId))
        db.steps().upsertAll(seedSteps(root, id, now, recipe.deviceId))
        return true
    }

    /** Re-inserts child rows an interrupted seed never wrote (upserts are idempotent). */
    private suspend fun repairSeedChildren(id: String, root: JsonObject, seedDeviceId: String) {
        val now = System.currentTimeMillis()
        val wantIngredients = seedIngredients(root, id, now, seedDeviceId)
        if (wantIngredients.isNotEmpty() && db.ingredients().forRecipe(id).size < wantIngredients.size) {
            db.ingredients().upsertAll(wantIngredients)
        }
        val wantSteps = seedSteps(root, id, now, seedDeviceId)
        if (wantSteps.isNotEmpty() && db.steps().forRecipe(id).size < wantSteps.size) {
            db.steps().upsertAll(wantSteps)
        }
        // Photo healing (brand lane): installs seeded before photos existed
        // keep stale relative R2 keys (`photos/...`). Refresh them from the
        // seed — but never touch absolute/data URLs (user-picked photos).
        // The row's updatedAt advances and a recipe envelope is enqueued so
        // the healed photo keys persist through the sync LWW path instead of
        // being undone by a stale same-or-newer remote envelope.
        val existing = db.recipes().byId(id)
        val photos = root.jsonObject["photoKeys"]?.jsonObject
        if (existing != null && photos != null && isLegacySeedPhotoKey(existing.photoOriginal)) {
            val healed = existing.copy(
                photoOriginal = photos.string("original"),
                photoLarge1024 = photos.string("large1024"),
                photoThumb = photos.string("thumb"),
                updatedAt = now,
            )
            db.recipes().upsert(healed)
            enqueueHealedRecipe(healed, seedDeviceId)
        }
    }

    /** Enqueues the healed row so push() carries the new photo keys upstream. */
    private suspend fun enqueueHealedRecipe(recipe: RecipeEntity, deviceId: String) {
        val ingredients = db.ingredients().forRecipe(recipe.id)
        val steps = db.steps().forRecipe(recipe.id)
        val envelope = com.keepcooking.app.network.SyncEnvelopeDto(
            id = recipe.id,
            updatedAt = java.time.Instant.ofEpochMilli(recipe.updatedAt).toString(),
            deviceId = deviceId,
            deleted = false,
            entity = SyncEntityName.RECIPE.raw,
            payload = buildJsonObject {
                put("householdId", JsonPrimitive(recipe.householdId))
                put("title", JsonPrimitive(recipe.title))
                put("description", JsonPrimitive(recipe.recipeDescription))
                put("servings", JsonPrimitive(recipe.servings))
                put("isFavorite", JsonPrimitive(recipe.isFavorite))
                put("source", JsonPrimitive(recipe.source))
                put("sourceUrl", JsonPrimitive(recipe.sourceUrl))
                put("photoKeys", buildJsonObject {
                    put("original", JsonPrimitive(recipe.photoOriginal ?: ""))
                    put("large1024", JsonPrimitive(recipe.photoLarge1024 ?: ""))
                    put("thumb", JsonPrimitive(recipe.photoThumb ?: ""))
                })
                put("ingredients", JsonArray(ingredients.map { ing ->
                    buildJsonObject {
                        put("id", JsonPrimitive(ing.id))
                        put("name", JsonPrimitive(ing.name))
                        put("unit", JsonPrimitive(ing.unit))
                        put("display", JsonPrimitive(ing.display))
                        put("position", JsonPrimitive(ing.position))
                        put("recipeId", JsonPrimitive(recipe.id))
                    }
                }))
                put("steps", JsonArray(steps.map { st ->
                    buildJsonObject {
                        put("id", JsonPrimitive(st.id))
                        put("position", JsonPrimitive(st.position))
                        put("text", JsonPrimitive(st.text))
                        put("recipeId", JsonPrimitive(recipe.id))
                    }
                }))
            },
        )
        db.outbox().enqueue(
            OutboxRow(
                id = "${envelope.entity}:${envelope.id}",
                entity = envelope.entity,
                envelopeJson = json.encodeToString(com.keepcooking.app.network.SyncEnvelopeDto.serializer(), envelope),
            ),
        )
    }

    /** Old-form seed photo: a non-empty relative key. Absolute/data URIs are user photos. */
    private fun isLegacySeedPhotoKey(value: String?): Boolean {
        val v = value?.trim().orEmpty()
        if (v.isEmpty()) return false
        val lower = v.lowercase()
        return !lower.startsWith("http://") && !lower.startsWith("https://") &&
            !lower.startsWith("data:") && !lower.startsWith("content://") &&
            !lower.startsWith("file://") && !lower.startsWith("android.resource://")
    }

    private fun seedIngredients(root: JsonObject, id: String, now: Long, seedDeviceId: String): List<IngredientEntity> =
        root["ingredients"]?.jsonArray.orEmpty().mapIndexed { i, el ->
            val o = el.jsonObject
            IngredientEntity(
                id = o.string("id") ?: UUID.randomUUID().toString(),
                recipeId = id,
                name = o.string("name") ?: "",
                quantity = o.double("quantity"),
                unit = o.string("unit") ?: "",
                display = o.string("display") ?: "",
                position = o.int("position") ?: i,
                updatedAt = now,
                deviceId = seedDeviceId,
            )
        }

    private fun seedSteps(root: JsonObject, id: String, now: Long, seedDeviceId: String): List<StepEntity> =
        root["steps"]?.jsonArray.orEmpty().mapIndexed { i, el ->
            val o = el.jsonObject
            StepEntity(
                id = o.string("id") ?: UUID.randomUUID().toString(),
                recipeId = id,
                position = o.int("position") ?: i,
                text = o.string("text") ?: "",
                timersJson = (o["timers"]?.jsonArray ?: JsonArray(emptyList())).toString(),
                updatedAt = now,
                deviceId = seedDeviceId,
            )
        }

    // --- small JSON helpers (never throw) ---
    private fun JsonObject.string(key: String): String? =
        this[key]?.takeIf { it != JsonNull }?.jsonPrimitive?.let {
            runCatching { it.content }.getOrNull()
        }

    private fun JsonObject.double(key: String): Double? =
        this[key]?.takeIf { it != JsonNull }?.jsonPrimitive?.doubleOrNull

    private fun JsonObject.int(key: String): Int? =
        this[key]?.takeIf { it != JsonNull }?.jsonPrimitive?.intOrNull

    private fun JsonObject.bool(key: String): Boolean? =
        this[key]?.takeIf { it != JsonNull }?.jsonPrimitive?.let {
            runCatching { it.content.toBooleanStrictOrNull() }.getOrNull()
        }

    private fun JsonArray?.toStringListJson(): String {
        val arr = this ?: return "[]"
        val names = arr.mapNotNull { runCatching { it.jsonPrimitive.content }.getOrNull() }
        return Json.encodeToString(names)
    }
}

@Serializable
data class SeedPhotoKeys(
    val original: String = "",
    @SerialName("large1024") val large1024: String = "",
    val thumb: String = "",
)
