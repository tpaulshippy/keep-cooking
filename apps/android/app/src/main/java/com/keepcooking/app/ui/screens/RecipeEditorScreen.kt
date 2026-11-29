package com.keepcooking.app.ui.screens

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.FileProvider
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AccessTime
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.FormatListBulleted
import androidx.compose.material.icons.filled.FormatListNumbered
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Link
import androidx.compose.material.icons.filled.LocalFireDepartment
import androidx.compose.material.icons.filled.Notes
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material.icons.filled.Restaurant
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.TableChart
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExposedDropdownMenuBox
import androidx.compose.material3.ExposedDropdownMenuDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import com.keepcooking.app.AppContainer
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonPrimitive
import java.io.File

/**
 * Recipe editor — Android parity with the iOS "Edit Recipe" sheet.
 * Dark modal styling: red-tinted X cancel, centered title, blue circular
 * save check; collapsible sections (all default expanded) in one dark card
 * style: Info (title, Photos count + thumbnail, interactive Rating stars,
 * Servings stepper + number field, source domain + URL field with link icon,
 * Difficulty dropdown and Categories field ("Uncategorized" placeholder).
 * The reference Cookbook row is omitted: cookbooks are in-memory-only with
 * no Room/sync store, so there is no membership to show. Times shows Prep /
 * Cook plus Total (explicit synced override wins, else prep+cook derived).
 *
 * Draft state lives in remember/mutableState; persisting goes through the
 * caller-supplied [onSave] (NavGraph's Room + sync-outbox write, the same
 * DAO/sync path detail uses). Photos are picked from the gallery
 * ([ActivityResultContracts.PickVisualMedia]) or captured full-size with the
 * camera ([ActivityResultContracts.TakePicture] into a FileProvider temp
 * URI — the capture is delegated to the camera app, so no CAMERA runtime
 * grant is needed here; the Shop live scanner requests it separately) via
 * an action sheet, and live draft-only until Save: picked frames are
 * downscaled on-device to a 1024-longest-edge JPEG (q80) plus a 256
 * square-crop JPEG (q70), stored as data URLs in the draft that Coil renders
 * directly (data: bypasses photo signing). NavGraph's save persists them
 * into photoKeys.
 * Difficulty / Notes / Nutrition text have no Room
 * columns (Paprika/server-contract extension fields), so they persist per
 * recipe in DataStore ([loadEditorExtras]/[saveEditorExtras]) and round-trip
 * in the sync envelope payload — no DB migration.
 */
data class RecipeEditDraft(
    val title: String = "",
    val description: String = "",
    val servings: Double = 4.0,
    val prepMinutes: Int? = null,
    val cookMinutes: Int? = null,
    val rating: Double? = null,
    val source: String = "",
    val sourceUrl: String = "",
    val categories: List<String> = emptyList(),
    /** Paprika free-text difficulty (e.g. Easy). Null = unset. */
    val difficulty: String? = null,
    val photoOriginal: String? = null,
    val photoThumb: String? = null,
    /** One ingredient per line; lines ending in ":" are group headers. */
    val ingredientsText: String = "",
    /** Steps as paragraphs separated by blank lines. */
    val directionsText: String = "",
    /** Persisted per recipe in DataStore ([saveEditorExtras]); envelope-only. */
    val notes: String = "",
    /** Persisted per recipe in DataStore ([saveEditorExtras]); envelope-only. */
    val nutritionText: String = "",
    /**
     * Explicit total override (minutes). Null = no override: the UI derives
     * prep+cook. Hydrated from [EditorExtras]; see Times section.
     */
    val totalMinutes: Int? = null,
)

/**
 * Per-recipe envelope-only extras (difficulty/notes/nutritionText). These
 * have no Room columns, so they persist in DataStore keyed by recipe id and
 * round-trip in the sync envelope payload — no DB migration. If nullable
 * Room columns ever land, hydrate from Room instead and drop this store.
 */
@Serializable
data class EditorExtras(
    val difficulty: String? = null,
    val notes: String = "",
    val nutritionText: String = "",
    val totalMinutes: Int? = null,
)

internal fun editorExtrasKey(recipeId: String) = stringPreferencesKey("editor_extras:$recipeId")

/** Last-saved envelope-only extras for a recipe (empty defaults when never saved). */
suspend fun loadEditorExtras(container: AppContainer, recipeId: String): EditorExtras =
    runCatching {
        container.appDataStore.data.map { prefs ->
            prefs[editorExtrasKey(recipeId)]?.let { raw ->
                Json.decodeFromString<EditorExtras>(raw)
            }
        }.first()
    }.getOrNull() ?: EditorExtras()

/** Persists envelope-only extras for a recipe (called on every editor save). */
suspend fun saveEditorExtras(container: AppContainer, recipeId: String, extras: EditorExtras) {
    runCatching {
        container.appDataStore.edit { prefs ->
            prefs[editorExtrasKey(recipeId)] = Json.encodeToString(EditorExtras.serializer(), extras)
        }
    }
}

val RecipeDifficultyOptions = listOf("Easy", "Medium", "Hard")

/** A trimmed line ending in ":" is a group header, not an ingredient. */
fun isIngredientHeaderLine(line: String): Boolean = line.trim().endsWith(":")

/**
 * Full editor/share line for an ingredient row: the stored display line, plus
 * the name when display is quantity-only text (e.g. display "1 tsp" with name
 * "white miso" renders "1 tsp white miso" instead of dropping the name).
 */
fun ingredientFullLine(display: String, name: String): String {
    val d = display.trim()
    val n = name.trim()
    return when {
        d.isBlank() -> n
        n.isBlank() || d.contains(n, ignoreCase = true) || n.contains(d, ignoreCase = true) -> d
        else -> "$d $n"
    }
}

/** Header predicate shared by detail bullets, share text and the editor. */
fun isIngredientHeaderRow(quantity: Double?, unit: String, line: String): Boolean =
    quantity == null && unit.isBlank() && line.isNotBlank() && line.trim().endsWith(":")

/** "25 min" / "1 hr 25 min" / "2 hr"; null/negative renders blank. */
fun formatMinutes(mins: Int?): String {
    if (mins == null || mins < 0) return ""
    if (mins == 0) return "0 min"
    val h = mins / 60
    val m = mins % 60
    return when {
        h == 0 -> "$m min"
        m == 0 -> "$h hr"
        else -> "$h hr $m min"
    }
}

/** Loads the current Room row (+ children) into an edit draft. */
suspend fun loadRecipeEditDraft(container: AppContainer, recipeId: String): RecipeEditDraft? {
    val r = container.db.recipes().byId(recipeId) ?: return null
    val cats = runCatching {
        Json.parseToJsonElement(r.categoriesJson).jsonArray.map { it.jsonPrimitive.content }
    }.getOrDefault(emptyList())
    val ingredients = container.db.ingredients().forRecipe(recipeId)
    val steps = container.db.steps().forRecipe(recipeId)
    val extras = loadEditorExtras(container, recipeId)
    return RecipeEditDraft(
        title = r.title,
        description = r.recipeDescription,
        servings = r.servings,
        prepMinutes = r.prepMinutes,
        cookMinutes = r.cookMinutes,
        rating = r.rating,
        source = r.source,
        sourceUrl = r.sourceUrl,
        categories = cats,
        difficulty = extras.difficulty,
        photoOriginal = r.photoOriginal,
        photoThumb = r.photoThumb,
        ingredientsText = ingredients.joinToString("\n") {
            ingredientFullLine(it.display, it.name)
        },
        directionsText = steps.map { it.text }.joinToString("\n\n"),
        notes = extras.notes,
        nutritionText = extras.nutritionText,
        totalMinutes = extras.totalMinutes,
    )
}

/**
 * Real-host extraction for a source URL. Tries the URL as-is, then with an
 * `https://` prefix (so schemeless `example.com/x` still resolves), and
 * returns null when there is no host at all. Pure java.net.URI parsing, so it
 * is JVM-unit-testable with no Android framework.
 */
fun hostOfUrl(raw: String): String? {
    val t = raw.trim()
    if (t.isEmpty()) return null
    fun hostOf(s: String): String? = runCatching { java.net.URI(s).host }
        .getOrNull()?.trim()?.takeIf { it.isNotEmpty() }
    hostOf(t)?.let { return it.removePrefix("www.") }
    if (t.none { it.isWhitespace() } && !t.contains("://")) {
        hostOf("https://$t")?.let { return it.removePrefix("www.") }
    }
    return null
}

/** Display host for a source URL, falling back to the source name. */
fun recipeDomainOf(sourceUrl: String, source: String): String {
    hostOfUrl(sourceUrl)?.let { return it }
    if (source.isNotBlank()) return source
    if (sourceUrl.isNotBlank()) return sourceUrl
    return ""
}

fun isHttpUrl(url: String): Boolean {
    val s = url.trim().lowercase()
    return s.startsWith("http://") || s.startsWith("https://")
}

/** Parses "Key: value" nutrition lines into table rows. */
fun parseNutritionRows(text: String): List<Pair<String, String>> =
    text.lines().mapNotNull { line ->
        val idx = line.indexOf(":")
        if (idx <= 0) return@mapNotNull null
        val key = line.substring(0, idx).trim()
        val value = line.substring(idx + 1).trim()
        if (key.isEmpty() || value.isEmpty()) null else key to value
    }

/**
 * Temp capture URI for [ActivityResultContracts.TakePicture] under the
 * FileProvider cache path. Null when the file cannot be created. Full-size
 * capture (unlike the TakePicturePreview thumbnail) so the 1024 rendition
 * downscales instead of upscaling a small preview.
 */
private fun newCameraImageUri(context: Context): Uri? = runCatching {
    val dir = File(context.cacheDir, "camera").apply { mkdirs() }
    val file = File(dir, "editor_${System.currentTimeMillis()}.jpg")
    FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
}.getOrNull()

/**
 * Deletes a camera temp capture. Best-effort: tries the ContentResolver row
 * first (FileProvider URIs), then the backing `cacheDir/camera/<name>` file.
 * Gallery/media URIs must never be passed here — only FileProvider temps we
 * created via [newCameraImageUri].
 */
private fun deleteCameraTempUri(context: Context, uri: Uri?) {
    if (uri == null) return
    runCatching { context.contentResolver.delete(uri, null, null) }
    runCatching {
        val name = uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() }
            ?: return@runCatching
        File(File(context.cacheDir, "camera"), name).delete()
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RecipeEditorScreen(
    container: AppContainer,
    recipeId: String,
    onCancel: () -> Unit = {},
    /** Persists the draft (Room + sync outbox). Throws on failure. */
    onSave: suspend (RecipeEditDraft) -> Unit = {},
    onSaved: () -> Unit = {},
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var draft by remember { mutableStateOf<RecipeEditDraft?>(null) }
    var loadFailed by remember { mutableStateOf(false) }
    var infoExpanded by remember { mutableStateOf(true) }
    var timesExpanded by remember { mutableStateOf(true) }
    var descriptionExpanded by remember { mutableStateOf(true) }
    var ingredientsExpanded by remember { mutableStateOf(true) }
    var directionsExpanded by remember { mutableStateOf(true) }
    var notesExpanded by remember { mutableStateOf(true) }
    var nutritionExpanded by remember { mutableStateOf(true) }
    var nutritionTable by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    var photoSheetOpen by remember { mutableStateOf(false) }
    // Photo pipeline state: one cancellable job + a generation counter. A new
    // pick/camera shot cancels the in-flight decode and bumps the generation
    // so stale completions (or a stale completion after Remove) are ignored.
    // Save is disabled while photoProcessing so a fast Save can't persist the
    // pre-photo draft and navigate away.
    var photoProcessing by remember { mutableStateOf(false) }
    var photoGen by remember { mutableStateOf(0) }
    var photoJob by remember { mutableStateOf<Job?>(null) }
    var pendingCameraUri by remember { mutableStateOf<Uri?>(null) }

    /** Downscales [uri] on IO and stores the renditions as data URLs in the draft. */
    fun ingestPhotoUri(uri: Uri, tempCleanupUri: Uri? = null) {
        // Cancel any in-flight decode and claim the next generation first so
        // only this ingest's completion can land.
        photoJob?.cancel()
        photoGen += 1
        val gen = photoGen
        error = null
        photoProcessing = true
        photoJob = scope.launch {
            try {
                // ContentResolver size probe + decode both run on IO — never
                // on the UI thread. The too-large case keeps its distinct
                // error via the flag. Decoder/bitmap throws (corrupt file,
                // recycled frame, OOM-adjacent IllegalArgument) map to the
                // same "couldn't read" path instead of an uncaught launch
                // failure with no error and a stuck photoProcessing.
                var tooLarge = false
                var decodeFailed = false
                var pair: EditorPhotoData? = null
                try {
                    withContext(Dispatchers.IO) {
                        if (isPhotoSourceTooLarge(context, uri)) {
                            tooLarge = true
                        } else {
                            pair = processRecipePhoto(context, uri)
                        }
                    }
                } catch (e: Exception) {
                    if (e is kotlinx.coroutines.CancellationException) throw e
                    decodeFailed = true
                }
                if (gen != photoGen) return@launch
                val ready = pair
                when {
                    tooLarge -> error = "That photo is too large (over 12MB)."
                    decodeFailed || ready == null -> error = "Couldn't read that photo — try another."
                    else -> {
                        error = null
                        draft = draft?.copy(photoOriginal = ready.original, photoThumb = ready.thumb)
                    }
                }
            } finally {
                // Camera temps are single-use: drop the file once the decode
                // finished, failed, or went stale/cancelled so cacheDir/camera
                // never accumulates captures. Gallery URIs pass null here and
                // are never deleted.
                deleteCameraTempUri(context, tempCleanupUri)
                if (gen == photoGen) photoProcessing = false
            }
        }
    }
    val pickLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.PickVisualMedia(),
    ) { uri -> if (uri != null) ingestPhotoUri(uri) }
    // Full-size capture into a FileProvider temp URI (no CAMERA runtime grant:
    // the capture is delegated to the camera app, which owns the permission).
    // Devices without a camera app surface a distinct error on launch.
    // The temp file is single-use: deleted on cancel/failure here, and after
    // the decode (success/stale/cancelled) inside ingestPhotoUri.
    val cameraLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.TakePicture(),
    ) { success ->
        val temp = pendingCameraUri
        pendingCameraUri = null
        if (success) {
            if (temp != null) ingestPhotoUri(temp, tempCleanupUri = temp)
        } else {
            deleteCameraTempUri(context, temp)
        }
    }

    LaunchedEffect(recipeId) {
        draft = runCatching { loadRecipeEditDraft(container, recipeId) }.getOrNull()
        loadFailed = draft == null
    }

    Scaffold(containerColor = MaterialTheme.colorScheme.background) { padding ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 12.dp),
        ) {
            // Header: red-tinted X | "Edit Recipe" | blue circular check.
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(
                    modifier = Modifier
                        .size(48.dp)
                        .clip(CircleShape)
                        .background(MaterialTheme.colorScheme.surfaceContainerHigh)
                        .clickable(onClick = onCancel),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        Icons.Filled.Close,
                        contentDescription = "Cancel",
                        tint = Color(0xFFE57373),
                        modifier = Modifier.size(26.dp),
                    )
                }
                Text(
                    "Edit Recipe",
                    style = MaterialTheme.typography.titleLarge,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.weight(1f),
                )
                Box(
                    modifier = Modifier
                        .size(48.dp)
                        .clip(CircleShape)
                        .background(Color(0xFF5B9BD5))
                        .clickable(enabled = !saving && !photoProcessing) {
                            val d = draft ?: return@clickable
                            if (photoProcessing) {
                                error = "Still processing photo — wait a moment, then save."
                                return@clickable
                            }
                            if (d.title.isBlank()) {
                                error = "Title is required."
                                return@clickable
                            }
                            error = null
                            saving = true
                            scope.launch {
                                runCatching { onSave(d) }
                                    .onSuccess { onSaved() }
                                    .onFailure { e ->
                                        error = "Couldn't save (${e.message ?: "unknown error"})."
                                        saving = false
                                    }
                            }
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        Icons.Filled.Check,
                        contentDescription = "Save",
                        tint = Color.White,
                        modifier = Modifier.size(26.dp),
                    )
                }
            }

            Spacer(Modifier.height(20.dp))

            val d = draft
            if (d == null) {
                Text(
                    if (loadFailed) "Recipe not found." else "Loading…",
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.padding(top = 24.dp),
                )
                return@Column
            }

            // ---------- Info ----------
            EditorSectionHeader(title = "Info", expanded = infoExpanded, onToggle = { infoExpanded = !infoExpanded })
            if (infoExpanded) {
                EditorCard {
                    // Title.
                    EditorTextField(
                        value = d.title,
                        onValueChange = { draft = d.copy(title = it) },
                        textStyle = MaterialTheme.typography.titleLarge,
                    )
                    EditorDivider()

                    // Photos: gallery pick + camera capture via an action sheet.
                    // Renditions live draft-only as data URLs until Save; Coil
                    // renders data: URLs directly (no photo signing).
                    val hasPhoto = !d.photoThumb.isNullOrBlank() || !d.photoOriginal.isNullOrBlank()
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(
                            Modifier.weight(1f).testTag("recipe-editor-photo-status"),
                        ) {
                            Text("Photos", style = MaterialTheme.typography.titleMedium)
                            Text(
                                if (hasPhoto) "1 photo" else "0 photos",
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.testTag("photo-count"),
                            )
                        }
                        val thumbKey = d.photoThumb?.takeIf { it.isNotBlank() } ?: d.photoOriginal
                        val photoCache = remember(container) { photoCacheFor(container) }
                        var thumbUrl by remember(thumbKey) { mutableStateOf<String?>(null) }
                        var resolveGen by remember(thumbKey) { mutableStateOf(0) }
                        LaunchedEffect(thumbKey, resolveGen) {
                            thumbUrl = thumbKey?.let { resolveRecipePhoto(container, it, photoCache) }
                        }
                        if (thumbUrl != null) {
                            AsyncImage(
                                model = thumbUrl,
                                contentDescription = "Recipe photo",
                                contentScale = ContentScale.Crop,
                                placeholder = rememberVectorPainter(Icons.Filled.Image),
                                error = rememberVectorPainter(Icons.Filled.Image),
                                onError = {
                                    if (resolveGen == 0 && !isPhotoDataUrl(thumbKey)) {
                                        invalidateSignedPhoto(thumbKey, photoCache)
                                        resolveGen = 1
                                    }
                                },
                                modifier = Modifier.size(96.dp).clip(RoundedCornerShape(16.dp))
                                    .background(MaterialTheme.colorScheme.surfaceContainerHighest)
                                    .testTag("recipe-editor-photo-thumb"),
                            )
                        } else {
                            Box(
                                modifier = Modifier.size(96.dp).clip(RoundedCornerShape(16.dp))
                                    .background(MaterialTheme.colorScheme.surfaceContainerHighest)
                                    .testTag("recipe-editor-photo-thumb"),
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(
                                    Icons.Filled.Image,
                                    contentDescription = "No photo",
                                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.size(36.dp),
                                )
                            }
                        }
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(bottom = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        TextButton(
                            onClick = { photoSheetOpen = true },
                            modifier = Modifier.testTag(
                                if (hasPhoto) "recipe-editor-photo-change"
                                else "recipe-editor-photo-add",
                            ),
                        ) {
                            Text(
                                if (hasPhoto) "Change" else "Add photo",
                                color = Color(0xFF5B9BD5),
                            )
                        }
                        if (hasPhoto) {
                            TextButton(
                                onClick = {
                                    // Invalidate any in-flight decode so a
                                    // stale completion can't re-add the photo.
                                    photoJob?.cancel()
                                    photoGen += 1
                                    photoProcessing = false
                                    draft = d.copy(photoOriginal = null, photoThumb = null)
                                },
                                modifier = Modifier.testTag("recipe-editor-photo-remove"),
                            ) {
                                Text("Remove", color = Color(0xFFE57373))
                            }
                        }
                    }
                    EditorDivider()

                    // Rating: interactive stars (tap again to clear).
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            "Rating",
                            style = MaterialTheme.typography.titleMedium,
                            modifier = Modifier.weight(1f),
                        )
                        val stars = d.rating?.toInt()?.coerceIn(0, 5) ?: 0
                        Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                            for (i in 1..5) {
                                IconButton(
                                    onClick = {
                                        draft = d.copy(
                                            rating = if (stars == i) null else i.toDouble(),
                                        )
                                    },
                                    modifier = Modifier.size(36.dp),
                                ) {
                                    Icon(
                                        Icons.Filled.Star,
                                        contentDescription = "$i star${if (i > 1) "s" else ""}",
                                        tint = if (i <= stars) Color(0xFFF59E0B)
                                        else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.45f),
                                        modifier = Modifier.size(26.dp),
                                    )
                                }
                            }
                        }
                    }
                    EditorDivider()

                    // Servings: stepper + number field.
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            "Servings",
                            style = MaterialTheme.typography.titleMedium,
                            modifier = Modifier.weight(1f),
                        )
                        IconButton(
                            onClick = {
                                val next = (d.servings - 1).coerceAtLeast(0.25)
                                draft = d.copy(servings = next)
                            },
                            modifier = Modifier.size(36.dp),
                        ) {
                            Icon(Icons.Filled.Remove, contentDescription = "Fewer servings")
                        }
                        var servingsText by remember(d.servings) {
                            // Decimal text: the change handler parses doubles, so
                            // fraction glyphs (fractionDisplayString) would make
                            // values like 1½ uneditable. Fractions stay display-only.
                            mutableStateOf(d.servings.toString().removeSuffix(".0"))
                        }
                        TextField(
                            value = servingsText,
                            onValueChange = { text ->
                                servingsText = text
                                text.toDoubleOrNull()?.let {
                                    if (it in 0.25..100.0) draft = d.copy(servings = it)
                                }
                            },
                            singleLine = true,
                            textStyle = MaterialTheme.typography.titleMedium.copy(
                                textAlign = TextAlign.Center,
                            ),
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
                            colors = transparentFieldColors(),
                            modifier = Modifier.width(72.dp),
                        )
                        IconButton(
                            onClick = {
                                val next = (d.servings + 1).coerceAtMost(100.0)
                                draft = d.copy(servings = next)
                            },
                            modifier = Modifier.size(36.dp),
                        ) {
                            Icon(Icons.Filled.Add, contentDescription = "More servings")
                        }
                    }
                    EditorDivider()

                    // Source domain + link icon; URL editable below.
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(top = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            recipeDomainOf(d.sourceUrl, d.source).ifBlank { "Add source" },
                            style = MaterialTheme.typography.titleMedium,
                            color = if (recipeDomainOf(d.sourceUrl, d.source).isBlank()) {
                                MaterialTheme.colorScheme.onSurfaceVariant
                            } else {
                                MaterialTheme.colorScheme.onSurface
                            },
                            modifier = Modifier.weight(1f),
                        )
                        val canOpen = isHttpUrl(d.sourceUrl)
                        IconButton(
                            onClick = {
                                if (canOpen) {
                                    runCatching {
                                        context.startActivity(
                                            Intent(Intent.ACTION_VIEW, Uri.parse(d.sourceUrl.trim())),
                                        )
                                    }
                                }
                            },
                            enabled = canOpen,
                            modifier = Modifier.size(36.dp),
                        ) {
                            Icon(
                                Icons.Filled.Link,
                                contentDescription = "Open source",
                                tint = if (canOpen) Color(0xFF5B9BD5)
                                else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.45f),
                            )
                        }
                    }
                    EditorTextField(
                        value = d.sourceUrl,
                        onValueChange = { draft = d.copy(sourceUrl = it) },
                        placeholder = "Source URL",
                        singleLine = true,
                        keyboardType = KeyboardType.Uri,
                        textStyle = MaterialTheme.typography.bodyMedium,
                    )
                    EditorDivider()

                    // Difficulty dropdown (envelope-only, no Room column).
                    var difficultyExpanded by remember { mutableStateOf(false) }
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            "Difficulty",
                            style = MaterialTheme.typography.titleMedium,
                            modifier = Modifier.weight(1f),
                        )
                        ExposedDropdownMenuBox(
                            expanded = difficultyExpanded,
                            onExpandedChange = { difficultyExpanded = !difficultyExpanded },
                        ) {
                            TextField(
                                value = d.difficulty ?: "",
                                onValueChange = {},
                                readOnly = true,
                                placeholder = { Text("Unset") },
                                singleLine = true,
                                textStyle = MaterialTheme.typography.bodyLarge.copy(
                                    textAlign = TextAlign.End,
                                ),
                                trailingIcon = {
                                    ExposedDropdownMenuDefaults.TrailingIcon(difficultyExpanded)
                                },
                                colors = transparentFieldColors(),
                                modifier = Modifier.menuAnchor().width(160.dp),
                            )
                            ExposedDropdownMenu(
                                expanded = difficultyExpanded,
                                onDismissRequest = { difficultyExpanded = false },
                            ) {
                                DropdownMenuItem(
                                    text = { Text("Unset") },
                                    onClick = {
                                        draft = d.copy(difficulty = null)
                                        difficultyExpanded = false
                                    },
                                )
                                RecipeDifficultyOptions.forEach { option ->
                                    DropdownMenuItem(
                                        text = { Text(option) },
                                        onClick = {
                                            draft = d.copy(difficulty = option)
                                            difficultyExpanded = false
                                        },
                                    )
                                }
                            }
                        }
                    }
                    EditorDivider()

                    // Categories (comma-separated; "Uncategorized" placeholder).
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(
                            Icons.Filled.FormatListBulleted,
                            contentDescription = null,
                            tint = Color(0xFFE57373),
                            modifier = Modifier.size(28.dp),
                        )
                        Spacer(Modifier.width(12.dp))
                        Text(
                            "Categories",
                            style = MaterialTheme.typography.titleMedium,
                            modifier = Modifier.weight(1f),
                        )
                    }
                    var categoriesText by remember(d.categories) {
                        mutableStateOf(d.categories.joinToString(", "))
                    }
                    EditorTextField(
                        value = categoriesText,
                        onValueChange = { text ->
                            categoriesText = text
                            draft = d.copy(
                                categories = text.split(",").map { it.trim() }
                                    .filter { it.isNotEmpty() },
                            )
                        },
                        placeholder = "Uncategorized",
                        singleLine = true,
                        textStyle = MaterialTheme.typography.bodyLarge.copy(
                            textAlign = TextAlign.End,
                        ),
                    )
                    Spacer(Modifier.height(8.dp))
                }
            }

            // ---------- Times ----------
            EditorSectionHeader(
                icon = Icons.Filled.AccessTime,
                title = "Times",
                expanded = timesExpanded,
                onToggle = { timesExpanded = !timesExpanded },
            )
            if (timesExpanded) {
                EditorCard {
                    TimeRow(
                        icon = Icons.Filled.Restaurant,
                        label = "Prep Time",
                        minutes = d.prepMinutes,
                        onMinutesChange = { draft = d.copy(prepMinutes = it) },
                    )
                    EditorDivider()
                    TimeRow(
                        icon = Icons.Filled.LocalFireDepartment,
                        label = "Cook Time",
                        minutes = d.cookMinutes,
                        onMinutesChange = { draft = d.copy(cookMinutes = it) },
                    )
                    EditorDivider()
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(
                            Icons.Filled.History,
                            contentDescription = null,
                            tint = Color(0xFFE57373),
                            modifier = Modifier.size(28.dp),
                        )
                        Spacer(Modifier.width(12.dp))
                        Text(
                            "Total Time",
                            style = MaterialTheme.typography.titleMedium,
                            modifier = Modifier.weight(1f),
                        )
                        val derivedTotal = when {
                            d.prepMinutes == null && d.cookMinutes == null -> null
                            else -> (d.prepMinutes ?: 0) + (d.cookMinutes ?: 0)
                        }
                        // Explicit synced override wins; otherwise derive prep+cook.
                        val total = d.totalMinutes ?: derivedTotal
                        Text(
                            formatMinutes(total),
                            style = MaterialTheme.typography.titleMedium,
                        )
                        Spacer(Modifier.width(8.dp))
                        Icon(
                            Icons.Filled.AccessTime,
                            contentDescription = null,
                            tint = Color(0xFF5B9BD5),
                            modifier = Modifier.size(24.dp),
                        )
                    }
                }
            }

            // ---------- Description ----------
            EditorSectionHeader(
                icon = Icons.Filled.Description,
                title = "Description",
                expanded = descriptionExpanded,
                onToggle = { descriptionExpanded = !descriptionExpanded },
            )
            if (descriptionExpanded) {
                EditorCard {
                    EditorTextField(
                        value = d.description,
                        onValueChange = { draft = d.copy(description = it) },
                        singleLine = false,
                        minLines = 4,
                        placeholder = "Describe this recipe…",
                        textStyle = MaterialTheme.typography.bodyLarge,
                    )
                }
            }

            // ---------- Ingredients ----------
            EditorSectionHeader(
                icon = Icons.Filled.FormatListBulleted,
                title = "Ingredients",
                expanded = ingredientsExpanded,
                onToggle = { ingredientsExpanded = !ingredientsExpanded },
            )
            if (ingredientsExpanded) {
                EditorCard {
                    EditorTextField(
                        value = d.ingredientsText,
                        onValueChange = { draft = d.copy(ingredientsText = it) },
                        singleLine = false,
                        minLines = 6,
                        placeholder = "One ingredient per line — lines ending in “:” stay group headers.",
                        textStyle = MaterialTheme.typography.bodyLarge,
                    )
                }
            }

            // ---------- Directions ----------
            EditorSectionHeader(
                icon = Icons.Filled.FormatListNumbered,
                title = "Directions",
                expanded = directionsExpanded,
                onToggle = { directionsExpanded = !directionsExpanded },
            )
            if (directionsExpanded) {
                EditorCard {
                    EditorTextField(
                        value = d.directionsText,
                        onValueChange = { draft = d.copy(directionsText = it) },
                        singleLine = false,
                        minLines = 6,
                        placeholder = "One step per paragraph (blank line between steps)…",
                        textStyle = MaterialTheme.typography.bodyLarge,
                    )
                }
            }

            // ---------- Notes ----------
            EditorSectionHeader(
                icon = Icons.Filled.Notes,
                title = "Notes",
                expanded = notesExpanded,
                onToggle = { notesExpanded = !notesExpanded },
            )
            if (notesExpanded) {
                EditorCard {
                    EditorTextField(
                        value = d.notes,
                        onValueChange = { draft = d.copy(notes = it) },
                        singleLine = false,
                        minLines = 2,
                        textStyle = MaterialTheme.typography.bodyLarge,
                    )
                }
            }

            // ---------- Nutrition ----------
            EditorSectionHeader(
                icon = Icons.Filled.Restaurant,
                title = "Nutrition",
                expanded = nutritionExpanded,
                onToggle = { nutritionExpanded = !nutritionExpanded },
            )
            if (nutritionExpanded) {
                EditorCard {
                    SingleChoiceSegmentedButtonRow(
                        modifier = Modifier.fillMaxWidth().padding(top = 12.dp),
                    ) {
                        SegmentedButton(
                            selected = !nutritionTable,
                            onClick = { nutritionTable = false },
                            shape = SegmentedButtonDefaults.itemShape(index = 0, count = 2),
                        ) { Text("Text") }
                        SegmentedButton(
                            selected = nutritionTable,
                            onClick = { nutritionTable = true },
                            shape = SegmentedButtonDefaults.itemShape(index = 1, count = 2),
                        ) { Text("Table") }
                    }
                    EditorDivider()
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(
                            Icons.Filled.TableChart,
                            contentDescription = null,
                            tint = Color(0xFF5B9BD5),
                            modifier = Modifier.size(28.dp),
                        )
                        TextButton(onClick = { nutritionTable = true }) {
                            Text("Extract to Table", color = Color(0xFF5B9BD5))
                        }
                    }
                    EditorDivider()
                    if (!nutritionTable) {
                        EditorTextField(
                            value = d.nutritionText,
                            onValueChange = { draft = d.copy(nutritionText = it) },
                            singleLine = false,
                            minLines = 5,
                            placeholder = "Calories: 130 calories\nServing Size: 1 Cookie\n…",
                            textStyle = MaterialTheme.typography.bodyLarge,
                        )
                    } else {
                        val rows = remember(d.nutritionText) {
                            parseNutritionRows(d.nutritionText)
                        }
                        Column(Modifier.fillMaxWidth().padding(vertical = 12.dp)) {
                            if (rows.isEmpty()) {
                                Text(
                                    "No table rows yet — write “Label: value” lines in Text mode, then Extract to Table.",
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            } else {
                                rows.forEach { (key, value) ->
                                    Row(Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
                                        Text(
                                            key,
                                            style = MaterialTheme.typography.bodyLarge,
                                            modifier = Modifier.weight(1f),
                                        )
                                        Text(
                                            value,
                                            style = MaterialTheme.typography.bodyLarge,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            error?.let {
                Text(
                    it,
                    color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.padding(top = 12.dp),
                )
            }
            Spacer(Modifier.height(24.dp))
        }

        // Photo source sheet: camera / library / cancel + privacy line.
        // The choice only fills the draft — nothing persists until Save.
        if (photoSheetOpen) {
            ModalBottomSheet(
                onDismissRequest = { photoSheetOpen = false },
                modifier = Modifier.testTag("recipe-editor-photo-sheet"),
            ) {
                Column(
                    Modifier.fillMaxWidth()
                        .padding(horizontal = 24.dp, vertical = 8.dp),
                ) {
                    TextButton(
                        onClick = {
                            photoSheetOpen = false
                            val uri = newCameraImageUri(context)
                            if (uri == null) {
                                error = "Couldn't start the camera — try again."
                            } else {
                                pendingCameraUri = uri
                                runCatching { cameraLauncher.launch(uri) }
                                    .onFailure {
                                        error = "No camera app available on this device."
                                        pendingCameraUri = null
                                        deleteCameraTempUri(context, uri)
                                    }
                            }
                        },
                        modifier = Modifier.fillMaxWidth()
                            .testTag("recipe-editor-photo-take"),
                    ) {
                        Text("Take photo", color = Color(0xFF5B9BD5))
                    }
                    TextButton(
                        onClick = {
                            photoSheetOpen = false
                            pickLauncher.launch(
                                PickVisualMediaRequest(
                                    ActivityResultContracts.PickVisualMedia.ImageOnly,
                                ),
                            )
                        },
                        modifier = Modifier.fillMaxWidth()
                            .testTag("recipe-editor-photo-library"),
                    ) {
                        Text("Choose from library", color = Color(0xFF5B9BD5))
                    }
                    TextButton(
                        onClick = { photoSheetOpen = false },
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Text(
                            "Cancel",
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    Text(
                        "Photos stay on this device until you save.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(vertical = 12.dp),
                    )
                    Spacer(Modifier.height(16.dp))
                }
            }
        }
    }
}

/** Collapsible section header: neutral icon + label + chevron. */
@Composable
private fun EditorSectionHeader(
    title: String,
    expanded: Boolean,
    onToggle: () -> Unit,
    icon: ImageVector? = null,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onToggle)
            .padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            Icon(
                icon,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(24.dp),
            )
            Spacer(Modifier.width(16.dp))
        }
        Text(
            title,
            style = MaterialTheme.typography.titleMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.weight(1f).padding(start = if (icon == null) 8.dp else 0.dp),
        )
        Icon(
            if (expanded) Icons.Filled.KeyboardArrowUp else Icons.Filled.KeyboardArrowDown,
            contentDescription = if (expanded) "Collapse" else "Expand",
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

/** Dark rounded card shared by every editor section. */
@Composable
private fun EditorCard(content: @Composable () -> Unit) {
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(20.dp),
        colors = CardDefaults.cardColors(
            containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
        ),
    ) {
        Column(Modifier.padding(horizontal = 20.dp, vertical = 8.dp)) {
            content()
            Spacer(Modifier.height(8.dp))
        }
    }
}

/** Prep/Cook row: red icon + label, numeric minutes field + "min" + blue clock. */
@Composable
private fun TimeRow(
    icon: ImageVector,
    label: String,
    minutes: Int?,
    onMinutesChange: (Int?) -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            icon,
            contentDescription = null,
            tint = Color(0xFFE57373),
            modifier = Modifier.size(28.dp),
        )
        Spacer(Modifier.width(12.dp))
        Text(
            label,
            style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.weight(1f),
        )
        var text by remember(minutes) { mutableStateOf(minutes?.toString() ?: "") }
        TextField(
            value = text,
            onValueChange = { input ->
                text = input.filter { it.isDigit() }.take(4)
                onMinutesChange(text.toIntOrNull())
            },
            singleLine = true,
            textStyle = MaterialTheme.typography.titleMedium.copy(textAlign = TextAlign.End),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
            colors = transparentFieldColors(),
            placeholder = { Text("") },
            modifier = Modifier.width(80.dp),
        )
        Text(
            "min",
            style = MaterialTheme.typography.titleMedium,
            color = MaterialTheme.colorScheme.onSurface,
        )
        Spacer(Modifier.width(8.dp))
        Icon(
            Icons.Filled.AccessTime,
            contentDescription = null,
            tint = Color(0xFF5B9BD5),
            modifier = Modifier.size(24.dp),
        )
    }
}

@Composable
private fun EditorDivider() {
    HorizontalDivider(
        color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.12f),
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun transparentFieldColors() = TextFieldDefaults.colors(
    focusedContainerColor = Color.Transparent,
    unfocusedContainerColor = Color.Transparent,
    disabledContainerColor = Color.Transparent,
    errorContainerColor = Color.Transparent,
    focusedIndicatorColor = Color.Transparent,
    unfocusedIndicatorColor = Color.Transparent,
    disabledIndicatorColor = Color.Transparent,
    errorIndicatorColor = Color.Transparent,
)

@Composable
private fun EditorTextField(
    value: String,
    onValueChange: (String) -> Unit,
    modifier: Modifier = Modifier,
    placeholder: String? = null,
    singleLine: Boolean = true,
    minLines: Int = 1,
    keyboardType: KeyboardType = KeyboardType.Text,
    textStyle: androidx.compose.ui.text.TextStyle = MaterialTheme.typography.bodyLarge,
) {
    TextField(
        value = value,
        onValueChange = onValueChange,
        singleLine = singleLine,
        minLines = minLines,
        textStyle = textStyle,
        placeholder = placeholder?.let { { Text(it) } },
        keyboardOptions = KeyboardOptions(keyboardType = keyboardType),
        colors = transparentFieldColors(),
        modifier = modifier.fillMaxWidth().padding(0.dp),
    )
}
