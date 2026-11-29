package com.keepcooking.app.ui.screens

import android.Manifest
import android.content.pm.PackageManager
import android.util.Log
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExposedDropdownMenuBox
import androidx.compose.material3.ExposedDropdownMenuDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.common.InputImage
import com.keepcooking.app.AppContainer
import com.keepcooking.app.data.ListItemEntity
import com.keepcooking.app.data.PantryItemEntity
import com.keepcooking.app.data.RecipeEntity
import com.keepcooking.app.data.ShoppingListEntity
import com.keepcooking.app.network.SyncEnvelopeDto
import com.keepcooking.app.shop.ExpiryStatus
import com.keepcooking.app.shop.adjustQuantity
import com.keepcooking.app.shop.aisleGroupedNames
import com.keepcooking.app.shop.canonicalAisleDisplayNames
import com.keepcooking.app.shop.expiryStatus
import com.keepcooking.app.shop.filterSuggestCandidates
import com.keepcooking.app.shop.guessAisle
import com.keepcooking.app.shop.isLowStock
import com.keepcooking.app.shop.normalizedAisleKey
import com.keepcooking.app.widgets.SnapshotWriter
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

private data class ShopItem(val id: String, val name: String, val quantity: String = "", val aisle: String = "", val checked: Boolean = false, val recipeId: String? = null)
private data class ShopList(val id: String, val name: String, val items: List<ShopItem>)
private data class PantryItem(
    val id: String,
    val name: String,
    val quantity: String = "",
    val location: String = "",
    val expiresAtMillis: Long? = null,
    val lowThreshold: String = "",
    val barcode: String = "",
    val aisle: String = "",
    val notes: String = "",
    val inStock: Boolean = true,
    val boughtAtMillis: Long? = null,
)

private enum class ShopTab { LISTS, PANTRY }
private enum class PurchasedFilter { ALL, TO_BUY, BOUGHT }
private enum class ListSort { AISLE, RECIPE }

private data class SuggestEntry(val name: String, val aisle: String = "", val source: String = "", val barcode: String = "")

const val DEFAULT_PANTRY_LOCATION = "Pantry"

/**
 * Shop tab — parity with iOS Features/Shop/ShopViews.swift.
 * Multi-list aisle-sorted views with check-off + pantry (expiry, low-stock,
 * CameraX + MLKit barcode with manual-entry fallback).
 *
 * Lists/items/pantry persist through Room (ShoppingListDao / ListItemDao /
 * PantryDao); every mutation enqueues a sync envelope and refreshes the
 * widget snapshot. Without a container the tab renders the in-memory demo.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ShopScreen(container: AppContainer? = null) {
    var tab by remember { mutableStateOf(ShopTab.LISTS) }
    Scaffold(topBar = { TopAppBar(title = { Text("Lists") }) }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).padding(16.dp)) {
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                ShopTab.entries.forEachIndexed { idx, t ->
                    SegmentedButton(
                        selected = tab == t,
                        onClick = { tab = t },
                        shape = androidx.compose.material3.SegmentedButtonDefaults.itemShape(idx, ShopTab.entries.size),
                        label = { Text(if (t == ShopTab.LISTS) "Lists" else "Pantry") },
                    )
                }
            }
            Spacer(Modifier.height(12.dp))
            when (tab) {
                ShopTab.LISTS -> if (container == null) ListsContent() else ListsContentRoom(container)
                ShopTab.PANTRY -> if (container == null) PantryContent() else PantryContentRoom(container)
            }
        }
    }
}

@Composable
private fun ListsContent() {
    var lists by remember {
        mutableStateOf(
            listOf(
                ShopList(
                    "l1", "Weekly shop", listOf(
                        ShopItem("a", "Apples", "4", "Produce"),
                        ShopItem("b", "Milk", "1 gal", "Dairy", checked = true),
                        ShopItem("c", "Chicken", "2 lb", "Meat"),
                        ShopItem("d", "Salt", "", ""),
                    ),
                ),
                ShopList("l2", "Costco", emptyList()),
            ),
        )
    }
    val drafts = remember { mutableStateMapOf<String, String>() }
    var collapsedChecked by remember { mutableStateOf(setOf<String>()) }

    fun toggle(listId: String, itemId: String) {
        lists = lists.map { list ->
            if (list.id != listId) list
            else list.copy(items = list.items.map { if (it.id == itemId) it.copy(checked = !it.checked) else it })
        }
    }

    fun remove(listId: String, itemId: String) {
        lists = lists.map { list ->
            if (list.id != listId) list
            else list.copy(items = list.items.filterNot { it.id == itemId })
        }
    }

    Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (lists.isEmpty()) Text("No lists yet. Add a week to a list from the Plan tab.")
        lists.forEach { list ->
            val total = list.items.size
            val left = list.items.count { !it.checked }
            Card(modifier = Modifier.fillMaxWidth()) {
                Column(Modifier.padding(12.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(list.name, style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
                        Text("$left of $total left", style = MaterialTheme.typography.labelMedium)
                    }
                    if (total > 0) {
                        Spacer(Modifier.height(4.dp))
                        LinearProgressIndicator(
                            progress = { (total - left).toFloat() / total },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            }
            val unchecked = list.items.filter { !it.checked }
            val aisles = aisleGroupedNames(unchecked, aisleOf = { it.aisle }, nameOf = { it.name })
            aisles.forEach { aisle ->
                val key = normalizedAisleKey(aisle)
                val count = unchecked.count { normalizedAisleKey(it.aisle) == key }
                val header = if (aisle.trim().isEmpty()) "Other" else aisle.trim().replaceFirstChar { it.uppercase() }
                Text("$header ($count)", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.secondary)
                unchecked.filter { normalizedAisleKey(it.aisle) == key }
                    .sortedBy { it.name.lowercase() }
                    .forEach { item -> ItemRow(item, onToggle = { toggle(list.id, item.id) }, onDelete = { remove(list.id, item.id) }) }
            }
            val checked = list.items.filter { it.checked }.sortedBy { it.name.lowercase() }
            if (checked.isNotEmpty()) {
                val collapsed = collapsedChecked.contains(list.id)
                TextButton(onClick = {
                    collapsedChecked = if (collapsed) collapsedChecked - list.id else collapsedChecked + list.id
                }) { Text(if (collapsed) "Show checked (${checked.size})" else "Hide checked (${checked.size})") }
                if (!collapsed) checked.forEach { item -> ItemRow(item, onToggle = { toggle(list.id, item.id) }, onDelete = { remove(list.id, item.id) }) }
            } else if (list.items.isEmpty()) {
                Text("Nothing here yet — add the first item below.", color = MaterialTheme.colorScheme.secondary)
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = drafts[list.id].orEmpty(),
                    onValueChange = { drafts[list.id] = it },
                    label = { Text("Add item") },
                    singleLine = true,
                    modifier = Modifier.weight(1f),
                )
                Button(
                    onClick = {
                        val text = drafts[list.id].orEmpty().trim()
                        if (text.isNotEmpty()) {
                            lists = lists.map {
                                if (it.id == list.id) it.copy(items = it.items + ShopItem("n${System.currentTimeMillis()}", text, aisle = guessAisle(text))) else it
                            }
                            drafts[list.id] = ""
                        }
                    },
                    enabled = drafts[list.id].orEmpty().isNotBlank(),
                ) { Text("Add") }
            }
        }
        Spacer(Modifier.height(56.dp))
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ListsContentRoom(container: AppContainer) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val db = remember(container) { container.db }
    var lists by remember { mutableStateOf(listOf<ShoppingListEntity>()) }
    var itemsByList by remember { mutableStateOf(mapOf<String, List<ListItemEntity>>()) }
    var recipes by remember { mutableStateOf(listOf<RecipeEntity>()) }
    var deviceId by remember { mutableStateOf("") }
    val drafts = remember { mutableStateMapOf<String, String>() }
    var collapsedChecked by remember { mutableStateOf(setOf<String>()) }
    var selectedListId by remember { mutableStateOf<String?>(null) }
    var purchasedFilter by remember { mutableStateOf(PurchasedFilter.ALL) }
    var sortMode by remember { mutableStateOf(ListSort.AISLE) }
    var searchQuery by remember { mutableStateOf("") }
    var showCreateDialog by remember { mutableStateOf(false) }
    var createName by remember { mutableStateOf("") }
    var renamingList by remember { mutableStateOf<ShoppingListEntity?>(null) }
    var renameText by remember { mutableStateOf("") }
    var deletingList by remember { mutableStateOf<ShoppingListEntity?>(null) }
    var listSwitcherExpanded by remember { mutableStateOf(false) }
    val snackbarHostState = remember { SnackbarHostState() }
    // Serializes list-item read-modify-enqueue sections (delete/toggle/add)
    // so rapid mutations can't interleave: each critical section re-reads the
    // parent + child set, bumps, reloads, and enqueues atomically, preventing
    // a stale child set from resurrecting a concurrently deleted item.
    val listMutex = remember { Mutex() }

    fun reportError(message: String) {
        Log.e("ShopScreen", message)
        scope.launch { snackbarHostState.showSnackbar(message) }
    }

    suspend fun reload() {
        lists = db.shoppingLists().liveLists()
        itemsByList = lists.associate { it.id to db.listItems().forList(it.id) }
        recipes = runCatching { db.recipes().liveRecipes() }.getOrDefault(emptyList())
        if (selectedListId == null || lists.none { it.id == selectedListId }) {
            selectedListId = lists.firstOrNull()?.id
        }
    }

    suspend fun refreshSnapshot() {
        runCatching { SnapshotWriter.refresh(context, db) }
    }

    suspend fun enqueueList(listId: String) {
        val list = db.shoppingLists().liveLists().firstOrNull { it.id == listId } ?: return
        val items = db.listItems().forList(listId).filterNot { it.deleted }
        val now = System.currentTimeMillis()
        val did = deviceId.ifEmpty { container.syncEngine.deviceId() }
        container.syncEngine.enqueue(
            SyncEnvelopeDto(
                id = list.id,
                updatedAt = Instant.ofEpochMilli(now).toString(),
                deviceId = did,
                entity = "list",
                payload = buildJsonObject {
                    put("id", list.id)
                    put("householdId", list.householdId)
                    put("name", list.name)
                    put(
                        "items",
                        JsonArray(
                            items.map { item ->
                                buildJsonObject {
                                    put("id", item.id)
                                    put("name", item.name)
                                    put("quantity", item.quantity)
                                    put("aisle", item.aisle)
                                    put("checked", item.checked)
                                    put("barcode", item.barcode)
                                    put("notes", item.notes)
                                    item.recipeId?.let { put("recipeId", it) }
                                }
                            },
                        ),
                    )
                },
            ),
        )
    }

    LaunchedEffect(db) {
        deviceId = runCatching { container.syncEngine.deviceId() }.getOrDefault("")
        reload()
    }

    fun toggle(listId: String, item: ListItemEntity) {
        scope.launch {
            listMutex.withLock {
            runCatching {
                val now = System.currentTimeMillis()
                val did = deviceId.ifEmpty { container.syncEngine.deviceId() }
                db.listItems().upsertAll(listOf(item.copy(checked = !item.checked, updatedAt = now, deviceId = did)))
                // Bump the parent list so its envelope wins last-write-wins
                // against older remote envelopes (same as addItem/createList).
                db.shoppingLists().liveLists().firstOrNull { it.id == listId }?.let { parent ->
                    db.shoppingLists().upsertAll(listOf(parent.copy(updatedAt = now, deviceId = did)))
                }
                reload()
                enqueueList(listId)
                refreshSnapshot()
            }.onFailure { reportError("Couldn't update \"${item.name}\" (${it.message}).") }
            }
        }
    }

    fun addItem(list: ShoppingListEntity, barcode: String = "") {
        val text = drafts[list.id].orEmpty().trim()
        if (text.isEmpty()) return
        scope.launch {
            listMutex.withLock {
            runCatching {
                val now = System.currentTimeMillis()
                val did = deviceId.ifEmpty { container.syncEngine.deviceId() }
                db.listItems().upsertAll(
                    listOf(
                        ListItemEntity(
                            id = UUID.randomUUID().toString(), listId = list.id, name = text,
                            aisle = guessAisle(text),
                            barcode = barcode,
                            updatedAt = now, deviceId = did,
                        ),
                    ),
                )
                db.shoppingLists().upsertAll(listOf(list.copy(updatedAt = now)))
                drafts[list.id] = ""
                reload()
                enqueueList(list.id)
                refreshSnapshot()
            }.onFailure { reportError("Couldn't add item (${it.message}).") }
            }
        }
    }

    fun createList(name: String) {
        val finalName = name.trim().ifEmpty { "Shopping" }
        scope.launch {
            runCatching {
                val now = System.currentTimeMillis()
                val did = deviceId.ifEmpty { container.syncEngine.deviceId() }
                val list = ShoppingListEntity(
                    id = UUID.randomUUID().toString(), householdId = "hh-demo",
                    name = finalName, updatedAt = now, deviceId = did,
                )
                db.shoppingLists().upsertAll(listOf(list))
                selectedListId = list.id
                reload()
                enqueueList(list.id)
                refreshSnapshot()
            }.onFailure { reportError("Couldn't create list (${it.message}).") }
        }
    }

    fun renameList(list: ShoppingListEntity, name: String) {
        val finalName = name.trim()
        if (finalName.isEmpty()) return
        scope.launch {
            runCatching {
                val now = System.currentTimeMillis()
                val did = deviceId.ifEmpty { container.syncEngine.deviceId() }
                db.shoppingLists().upsertAll(listOf(list.copy(name = finalName, updatedAt = now, deviceId = did)))
                reload()
                enqueueList(list.id)
                refreshSnapshot()
            }.onFailure { reportError("Couldn't rename list (${it.message}).") }
        }
    }

    fun deleteList(list: ShoppingListEntity) {
        scope.launch {
            runCatching {
                val now = System.currentTimeMillis()
                val did = deviceId.ifEmpty { container.syncEngine.deviceId() }
                db.shoppingLists().upsertAll(listOf(list.copy(deleted = true, updatedAt = now, deviceId = did)))
                // Drop local child rows: the tombstone envelope carries an
                // empty items array, so remotes converge via deleteForList.
                db.listItems().deleteForList(list.id)
                if (selectedListId == list.id) selectedListId = null
                reload()
                // Enqueue tombstone so deletes converge.
                container.syncEngine.enqueue(
                    SyncEnvelopeDto(
                        id = list.id,
                        updatedAt = Instant.ofEpochMilli(now).toString(),
                        deviceId = did,
                        deleted = true,
                        entity = "list",
                        payload = buildJsonObject {
                            put("id", list.id)
                            put("householdId", list.householdId)
                            put("name", list.name)
                            put("items", JsonArray(emptyList()))
                        },
                    ),
                )
                refreshSnapshot()
            }.onFailure { reportError("Couldn't delete list (${it.message}).") }
        }
    }

    fun deleteItem(listId: String, item: ListItemEntity) {
        scope.launch {
            listMutex.withLock {
            runCatching {
                val now = System.currentTimeMillis()
                val did = deviceId.ifEmpty { container.syncEngine.deviceId() }
                // Soft-delete the row, bump the parent so its envelope wins
                // LWW, then re-enqueue the parent with filtered items.
                db.listItems().upsertAll(listOf(item.copy(deleted = true, updatedAt = now, deviceId = did)))
                db.shoppingLists().liveLists().firstOrNull { it.id == listId }?.let { parent ->
                    db.shoppingLists().upsertAll(listOf(parent.copy(updatedAt = now, deviceId = did)))
                }
                reload()
                enqueueList(listId)
                refreshSnapshot()
            }.onFailure { reportError("Couldn't delete \"${item.name}\" (${it.message}).") }
            }
        }
    }

    suspend fun localSuggestions(prefix: String, listId: String?, limit: Int = 20): List<SuggestEntry> {
        if (prefix.isBlank()) return emptyList()
        val out = mutableListOf<SuggestEntry>()
        // Unicode-aware Kotlin-side filtering (SQLite NOCASE is ASCII-only).
        runCatching { filterSuggestCandidates(db.pantry().candidateNames(limit * 10), prefix, limit) }
            .getOrDefault(emptyList())
            .forEach { out += SuggestEntry(it, source = "pantry") }
        if (listId != null) {
            runCatching {
                val q = prefix.trim().lowercase()
                db.listItems().forList(listId).filterNot { it.deleted }
                    .filter { it.name.trim().lowercase().startsWith(q) }
                    .sortedBy { it.name.lowercase() }
                    .distinctBy { it.name.lowercase() }.take(limit)
            }.getOrDefault(emptyList()).forEach { out += SuggestEntry(it.name, it.aisle, "list", it.barcode) }
        }
        runCatching { filterSuggestCandidates(db.ingredients().candidateNames(limit * 10), prefix, limit) }
            .getOrDefault(emptyList())
            .forEach { out += SuggestEntry(it, source = "ingredient") }
        return out.distinctBy { it.name.lowercase() }.take(limit)
    }

    val selectedList = lists.firstOrNull { it.id == selectedListId } ?: lists.firstOrNull()
    val recipeTitles = remember(recipes) { recipes.associate { it.id to it.title } }

    Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (lists.isEmpty()) {
            Text("No lists yet. Add a week to a list from the Plan tab.")
        }

        // Header switcher + create/rename/delete.
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
            ExposedDropdownMenuBox(expanded = listSwitcherExpanded, onExpandedChange = { listSwitcherExpanded = it }, modifier = Modifier.weight(1f)) {
                OutlinedTextField(
                    value = selectedList?.name ?: "No list",
                    onValueChange = {},
                    readOnly = true,
                    label = { Text("List") },
                    trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded = listSwitcherExpanded) },
                    modifier = Modifier.menuAnchor().fillMaxWidth(),
                )
                DropdownMenu(expanded = listSwitcherExpanded, onDismissRequest = { listSwitcherExpanded = false }) {
                    lists.forEach { l ->
                        val count = itemsByList[l.id].orEmpty().count { !it.deleted && !it.checked }
                        DropdownMenuItem(text = { Text("${l.name} ($count)") }, onClick = {
                            selectedListId = l.id
                            listSwitcherExpanded = false
                        })
                    }
                }
            }
            OutlinedButton(onClick = { createName = ""; showCreateDialog = true }) { Text("+") }
        }
        selectedList?.let { sl ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = { renameText = sl.name; renamingList = sl }) { Text("Rename") }
                OutlinedButton(onClick = { deletingList = sl }) { Text("Delete") }
            }
        }

        // Purchased filter + sort + search.
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
            PurchasedFilter.entries.forEachIndexed { idx, f ->
                SegmentedButton(
                    selected = purchasedFilter == f,
                    onClick = { purchasedFilter = f },
                    shape = androidx.compose.material3.SegmentedButtonDefaults.itemShape(idx, PurchasedFilter.entries.size),
                    label = { Text(when (f) { PurchasedFilter.ALL -> "All"; PurchasedFilter.TO_BUY -> "To Buy"; PurchasedFilter.BOUGHT -> "Bought" }) },
                )
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
            SingleChoiceSegmentedButtonRow(Modifier.weight(1f)) {
                ListSort.entries.forEachIndexed { idx, s ->
                    SegmentedButton(
                        selected = sortMode == s,
                        onClick = { sortMode = s },
                        shape = androidx.compose.material3.SegmentedButtonDefaults.itemShape(idx, ListSort.entries.size),
                        label = { Text(if (s == ListSort.AISLE) "Aisle" else "Recipe") },
                    )
                }
            }
        }
        OutlinedTextField(
            value = searchQuery,
            onValueChange = { searchQuery = it },
            label = { Text("Search") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )

        selectedList?.let { list ->
            var items = itemsByList[list.id].orEmpty().filterNot { it.deleted }
            if (searchQuery.isNotBlank()) {
                items = items.filter { it.name.contains(searchQuery, ignoreCase = true) }
            }
            items = when (purchasedFilter) {
                PurchasedFilter.ALL -> items
                PurchasedFilter.TO_BUY -> items.filter { !it.checked }
                PurchasedFilter.BOUGHT -> items.filter { it.checked }
            }
            val total = itemsByList[list.id].orEmpty().count { !it.deleted }
            val left = itemsByList[list.id].orEmpty().count { !it.deleted && !it.checked }
            Card(modifier = Modifier.fillMaxWidth()) {
                Column(Modifier.padding(12.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(list.name, style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
                        Text("$left of $total left", style = MaterialTheme.typography.labelMedium)
                    }
                    if (total > 0) {
                        Spacer(Modifier.height(4.dp))
                        LinearProgressIndicator(
                            progress = { (total - left).toFloat() / total },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            }
            if (sortMode == ListSort.AISLE) {
                val visible = if (purchasedFilter == PurchasedFilter.BOUGHT) items else items.filter { !it.checked }
                val aisles = aisleGroupedNames(visible, aisleOf = { it.aisle }, nameOf = { it.name })
                aisles.forEach { aisle ->
                    val key = normalizedAisleKey(aisle)
                    val group = visible.filter { normalizedAisleKey(it.aisle) == key }.sortedBy { it.name.lowercase() }
                    val header = if (aisle.trim().isEmpty()) "Other" else aisle.trim().replaceFirstChar { it.uppercase() }
                    Text("$header (${group.size})", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.secondary)
                    group.forEach { item ->
                        ItemRow(
                            ShopItem(item.id, item.name, item.quantity, item.aisle, item.checked, item.recipeId),
                            onToggle = { toggle(list.id, item) },
                            onDelete = { deleteItem(list.id, item) },
                        )
                    }
                }
                val checked = if (purchasedFilter == PurchasedFilter.BOUGHT) emptyList() else items.filter { it.checked }.sortedBy { it.name.lowercase() }
                if (purchasedFilter == PurchasedFilter.ALL && checked.isNotEmpty()) {
                    val collapsed = collapsedChecked.contains(list.id)
                    TextButton(onClick = {
                        collapsedChecked = if (collapsed) collapsedChecked - list.id else collapsedChecked + list.id
                    }) { Text(if (collapsed) "Show checked (${checked.size})" else "Hide checked (${checked.size})") }
                    if (!collapsed) checked.forEach { item ->
                        ItemRow(
                            ShopItem(item.id, item.name, item.quantity, item.aisle, item.checked, item.recipeId),
                            onToggle = { toggle(list.id, item) },
                            onDelete = { deleteItem(list.id, item) },
                        )
                    }
                } else if (items.isEmpty()) {
                    // Post-filter emptiness (not the unfiltered list): a search
                    // with no hits shows "No matches." instead of blank.
                    val underlyingEmpty = itemsByList[list.id].orEmpty().none { !it.deleted }
                    if (underlyingEmpty) {
                        Text("Nothing here yet — add the first item below.", color = MaterialTheme.colorScheme.secondary)
                    } else if (purchasedFilter == PurchasedFilter.BOUGHT) {
                        Text("Nothing bought yet.", color = MaterialTheme.colorScheme.secondary)
                    } else {
                        Text("No matches.", color = MaterialTheme.colorScheme.secondary)
                    }
                }
            } else {
                // Sort by recipe (ids resolved to titles, "No recipe" fallback).
                val byRecipe = items.groupBy { it.recipeId.orEmpty() }.toList()
                    .sortedBy { (rid, _) ->
                        if (rid.isEmpty()) "\uFFFF"
                        else recipeTitles[rid]?.lowercase() ?: rid.lowercase()
                    }
                byRecipe.forEach { (rid, group) ->
                    val header = if (rid.isEmpty()) "No recipe" else recipeTitles[rid] ?: "No recipe"
                    Text("$header (${group.size})", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.secondary)
                    group.sortedBy { it.name.lowercase() }.forEach { item ->
                        ItemRow(
                            ShopItem(item.id, item.name, item.quantity, item.aisle, item.checked, item.recipeId),
                            onToggle = { toggle(list.id, item) },
                            onDelete = { deleteItem(list.id, item) },
                        )
                    }
                }
                if (items.isEmpty()) Text("No matches.", color = MaterialTheme.colorScheme.secondary)
            }
            SuggestAddRow(
                key = list.id,
                draft = drafts[list.id].orEmpty(),
                onDraftChange = { drafts[list.id] = it },
                label = "Add item",
                container = container,
                localProvider = { prefix -> localSuggestions(prefix, list.id) },
                onAdd = { barcode -> addItem(list, barcode) },
            )
        }
        SnackbarHost(hostState = snackbarHostState)
        Spacer(Modifier.height(56.dp))
    }

    if (showCreateDialog) {
        AlertDialog(
            onDismissRequest = { showCreateDialog = false },
            title = { Text("New list") },
            text = {
                OutlinedTextField(value = createName, onValueChange = { createName = it }, label = { Text("Name") }, singleLine = true, modifier = Modifier.fillMaxWidth())
            },
            confirmButton = {
                Button(onClick = { showCreateDialog = false; createList(createName) }) { Text("Create") }
            },
            dismissButton = { TextButton(onClick = { showCreateDialog = false }) { Text("Cancel") } },
        )
    }
    renamingList?.let { rl ->
        AlertDialog(
            onDismissRequest = { renamingList = null },
            title = { Text("Rename list") },
            text = {
                OutlinedTextField(value = renameText, onValueChange = { renameText = it }, singleLine = true, modifier = Modifier.fillMaxWidth())
            },
            confirmButton = {
                Button(onClick = { renamingList = null; renameList(rl, renameText) }) { Text("Save") }
            },
            dismissButton = { TextButton(onClick = { renamingList = null }) { Text("Cancel") } },
        )
    }
    deletingList?.let { dl ->
        AlertDialog(
            onDismissRequest = { deletingList = null },
            title = { Text("Delete \"${dl.name}\"?") },
            text = { Text("Items in this list are removed from sync.") },
            confirmButton = {
                Button(onClick = { deletingList = null; deleteList(dl) }) { Text("Delete") }
            },
            dismissButton = { TextButton(onClick = { deletingList = null }) { Text("Cancel") } },
        )
    }
}

@Composable
private fun ItemRow(item: ShopItem, onToggle: () -> Unit, onDelete: (() -> Unit)? = null) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
        IconButton(onClick = onToggle) {
            Icon(
                if (item.checked) Icons.Filled.CheckCircle else Icons.Filled.RadioButtonUnchecked,
                contentDescription = if (item.checked) "checked" else "unchecked",
            )
        }
        Column(Modifier.weight(1f)) {
            Text(item.name, style = MaterialTheme.typography.bodyLarge)
            if (item.quantity.isNotEmpty()) Text(item.quantity, style = MaterialTheme.typography.labelSmall)
        }
        if (onDelete != null) {
            IconButton(onClick = onDelete) {
                Icon(Icons.Filled.Delete, contentDescription = "Delete ${item.name}")
            }
        }
    }
}

/** Add row with debounced remote + local autocomplete. Select fills the name. */
@Composable
private fun SuggestAddRow(
    key: String,
    draft: String,
    onDraftChange: (String) -> Unit,
    label: String,
    container: AppContainer,
    localProvider: suspend (String) -> List<SuggestEntry>,
    onAdd: (barcode: String) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var suggestions by remember(key) { mutableStateOf(listOf<SuggestEntry>()) }
    var expanded by remember(key) { mutableStateOf(false) }
    var selectedBarcode by remember(key) { mutableStateOf("") }

    LaunchedEffect(draft, key) {
        if (draft.trim().length < 2) {
            suggestions = emptyList()
            expanded = false
            return@LaunchedEffect
        }
        delay(300)
        val q = draft.trim()
        // Remote first (best-effort), then local fallback merge.
        val remote = runCatching {
            container.api.suggest(q, "hh-demo", 20).suggestions
                .filter { it.name.isNotBlank() }
                .map { SuggestEntry(it.name, it.aisle, it.source.ifBlank { "remote" }, it.barcode) }
        }.getOrDefault(emptyList())
        val local = runCatching { localProvider(q) }.getOrDefault(emptyList())
        val merged = (remote + local).distinctBy { it.name.lowercase() }.take(20)
        suggestions = merged
        expanded = merged.isNotEmpty()
    }

    Box {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(
                value = draft,
                onValueChange = { onDraftChange(it); selectedBarcode = ""; expanded = true },
                label = { Text(label) },
                singleLine = true,
                modifier = Modifier.weight(1f),
            )
            Button(onClick = { expanded = false; onAdd(selectedBarcode); selectedBarcode = "" }, enabled = draft.isNotBlank()) { Text("Add") }
        }
        DropdownMenu(expanded = expanded && suggestions.isNotEmpty(), onDismissRequest = { expanded = false }, modifier = Modifier.heightIn(max = 280.dp)) {
            val (ingredients, rest) = suggestions.partition { it.source == "ingredient" }
            if (rest.isNotEmpty()) {
                rest.forEach { s ->
                    DropdownMenuItem(
                        text = { Text(if (s.aisle.isBlank()) s.name else "${s.name} · ${s.aisle}") },
                        onClick = {
                            onDraftChange(s.name)
                            selectedBarcode = s.barcode
                            expanded = false
                            scope.launch { /* keep aisle hint via guess on add */ }
                        },
                    )
                }
            }
            if (ingredients.isNotEmpty()) {
                DropdownMenuItem(text = { Text("Ingredients", style = MaterialTheme.typography.labelLarge) }, onClick = {})
                ingredients.forEach { s ->
                    DropdownMenuItem(
                        text = { Text(s.name) },
                        onClick = { onDraftChange(s.name); selectedBarcode = s.barcode; expanded = false },
                    )
                }
            }
        }
    }
}

@Composable
private fun PantryContent() {
    var items by remember {
        mutableStateOf(
            listOf(
                PantryItem("p1", "Flour", "2 lb", "Pantry", expiresAtMillis = System.currentTimeMillis() + 60L * 86400000, lowThreshold = "1", aisle = "Dry Goods"),
                PantryItem("p2", "Milk", "1", "Fridge", expiresAtMillis = System.currentTimeMillis() + 2L * 86400000, lowThreshold = "2", aisle = "Dairy"),
                PantryItem("p3", "Canned beans", "", "Pantry", expiresAtMillis = System.currentTimeMillis() - 86400000, aisle = "Canned Goods"),
                PantryItem("p4", "Rice", "5 lb", "Pantry", aisle = "Dry Goods"),
            ),
        )
    }
    var showScanner by remember { mutableStateOf(false) }
    var manualCode by remember { mutableStateOf("") }
    var lastScan by remember { mutableStateOf<String?>(null) }

    val flagged = items.filter {
        val s = expiryStatus(it.expiresAtMillis)
        (s != ExpiryStatus.FRESH && s != ExpiryStatus.NO_DATE) || isLowStock(it.quantity, it.lowThreshold)
    }
    val rest = items.sortedWith(compareBy({ it.location.lowercase() }, { it.name.lowercase() }))

    Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Pantry", style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
            OutlinedButton(onClick = { showScanner = true }) { Text("Scan") }
        }
        lastScan?.let { Text("Scanned: $it", style = MaterialTheme.typography.labelMedium) }
        Text("Needs attention", style = MaterialTheme.typography.titleSmall)
        if (flagged.isEmpty()) Text("Nothing expiring or low.", color = MaterialTheme.colorScheme.secondary)
        flagged.forEach { PantryRow(it, onDelete = { items = items.filterNot { e -> e.id == it.id } }) }
        Text("All", style = MaterialTheme.typography.titleSmall)
        rest.forEach { PantryRow(it, onDelete = { items = items.filterNot { e -> e.id == it.id } }) }
        Spacer(Modifier.height(56.dp))
    }

    if (showScanner) {
        BarcodeScannerDialog(
            onDismiss = { showScanner = false; manualCode = "" },
            onCode = { code ->
                // A late camera callback racing Cancel must not insert.
                if (showScanner) {
                    lastScan = code
                    items = items + PantryItem("b$code", "Scanned item $code", location = DEFAULT_PANTRY_LOCATION, barcode = code, aisle = "")
                    showScanner = false
                    manualCode = ""
                }
            },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PantryContentRoom(container: AppContainer) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val db = remember(container) { container.db }
    var items by remember { mutableStateOf(listOf<PantryItemEntity>()) }
    var deviceId by remember { mutableStateOf("") }
    var showScanner by remember { mutableStateOf(false) }
    var lastScan by remember { mutableStateOf<String?>(null) }
    var pantryError by remember { mutableStateOf<String?>(null) }
    var locationFilter by remember { mutableStateOf("All") }
    var locationDropdownExpanded by remember { mutableStateOf(false) }
    var editingItem by remember { mutableStateOf<PantryItemEntity?>(null) }
    var pantryDraft by remember { mutableStateOf("") }
    var pantrySuggestions by remember { mutableStateOf(listOf<SuggestEntry>()) }
    var pantrySuggestExpanded by remember { mutableStateOf(false) }
    var pantryBarcode by remember { mutableStateOf("") }
    var newLocation by remember { mutableStateOf(DEFAULT_PANTRY_LOCATION) }
    var newLocationExpanded by remember { mutableStateOf(false) }

    LaunchedEffect(db) {
        deviceId = runCatching { container.syncEngine.deviceId() }.getOrDefault("")
        items = db.pantry().liveItems()
    }

    suspend fun reload() {
        items = db.pantry().liveItems()
    }

    suspend fun refreshSnapshot() {
        runCatching { SnapshotWriter.refresh(context, db) }
    }

    fun deletePantry(row: PantryItemEntity) {
        scope.launch {
            runCatching {
                val now = System.currentTimeMillis()
                val did = deviceId.ifEmpty { container.syncEngine.deviceId() }
                val tomb = row.copy(deleted = true, updatedAt = now, deviceId = did)
                db.pantry().upsertAll(listOf(tomb))
                reload()
                container.syncEngine.enqueue(
                    SyncEnvelopeDto(
                        id = tomb.id,
                        updatedAt = Instant.ofEpochMilli(now).toString(),
                        deviceId = did,
                        deleted = true,
                        entity = "pantryItem",
                        payload = buildJsonObject {
                            put("id", tomb.id)
                            put("householdId", tomb.householdId)
                            put("name", tomb.name)
                        },
                    ),
                )
                refreshSnapshot()
            }.onFailure {
                val message = "Couldn't delete pantry item ($it)."
                Log.e("ShopScreen", message)
                pantryError = message
            }
        }
    }

    fun enqueuePantry(row: PantryItemEntity) {
        scope.launch {
            runCatching {
                val now = row.updatedAt
                val did = row.deviceId.ifEmpty { deviceId.ifEmpty { container.syncEngine.deviceId() } }
                container.syncEngine.enqueue(
                    SyncEnvelopeDto(
                        id = row.id,
                        updatedAt = Instant.ofEpochMilli(now).toString(),
                        deviceId = did,
                        entity = "pantryItem",
                        payload = buildJsonObject {
                            put("id", row.id)
                            put("householdId", row.householdId)
                            put("name", row.name)
                            put("quantity", row.quantity)
                            put("location", row.location)
                            put("aisle", row.aisle)
                            row.expiresAt?.let {
                                put("expiresAt", LocalDate.ofEpochDay(it / 86400000).format(DateTimeFormatter.ISO_DATE))
                            }
                            put("lowThreshold", row.lowThreshold)
                            put("barcode", row.barcode)
                            put("notes", row.notes)
                            put("inStock", row.inStock)
                            row.boughtAt?.let {
                                put("boughtAt", LocalDate.ofEpochDay(it / 86400000).format(DateTimeFormatter.ISO_DATE))
                            }
                        },
                    ),
                )
            }
        }
    }

    fun addScanned(code: String, prefillName: String? = null, prefillAisle: String? = null) {
        scope.launch {
            runCatching {
                val now = System.currentTimeMillis()
                val did = deviceId.ifEmpty { container.syncEngine.deviceId() }
                // Pantry by-barcode first: reuse existing row's name/aisle.
                val existing = runCatching { db.pantry().byBarcode(code) }.getOrNull()
                var name = prefillName?.takeIf { it.isNotBlank() } ?: existing?.name
                var aisle = prefillAisle?.takeIf { it.isNotBlank() } ?: existing?.aisle
                if (name.isNullOrBlank()) {
                    // Remote products/lookup (best-effort); only after it fails
                    // do we fall back to "Scanned item <code>".
                    val remote = runCatching { container.api.productLookup(code) }.getOrNull()
                    name = remote?.name?.takeIf { it.isNotBlank() } ?: "Scanned item $code"
                    if (aisle.isNullOrBlank()) {
                        aisle = remote?.aisle?.takeIf { it.isNotBlank() } ?: guessAisle(name ?: code)
                        if (name == "Scanned item $code") aisle = ""
                    }
                }
                if (aisle.isNullOrBlank() && name != "Scanned item $code") {
                    aisle = guessAisle(name ?: "")
                }
                if (existing != null && prefillName.isNullOrBlank()) {
                    lastScan = code
                    pantryError = null
                    return@launch
                }
                val row = PantryItemEntity(
                    id = UUID.randomUUID().toString(), householdId = "hh-demo",
                    name = name ?: "Scanned item $code",
                    location = DEFAULT_PANTRY_LOCATION,
                    aisle = aisle ?: "",
                    barcode = code,
                    updatedAt = now, deviceId = did,
                )
                db.pantry().upsertAll(listOf(row))
                lastScan = code
                pantryError = null
                reload()
                enqueuePantry(row)
            }.onFailure {
                val message = "Couldn't save scanned item ($it)."
                Log.e("ShopScreen", message)
                pantryError = message
            }
        }
    }

    fun addManual(barcode: String = "") {
        val text = pantryDraft.trim()
        if (text.isEmpty()) return
        scope.launch {
            runCatching {
                val now = System.currentTimeMillis()
                val did = deviceId.ifEmpty { container.syncEngine.deviceId() }
                val row = PantryItemEntity(
                    id = UUID.randomUUID().toString(), householdId = "hh-demo",
                    name = text,
                    location = newLocation.ifBlank { DEFAULT_PANTRY_LOCATION },
                    aisle = guessAisle(text),
                    barcode = barcode,
                    updatedAt = now, deviceId = did,
                )
                db.pantry().upsertAll(listOf(row))
                pantryDraft = ""
                pantryError = null
                reload()
                enqueuePantry(row)
            }.onFailure {
                val message = "Couldn't add pantry item ($it)."
                Log.e("ShopScreen", message)
                pantryError = message
            }
        }
    }

    LaunchedEffect(pantryDraft) {
        if (pantryDraft.trim().length < 2) {
            pantrySuggestions = emptyList()
            pantrySuggestExpanded = false
            return@LaunchedEffect
        }
        delay(300)
        val q = pantryDraft.trim()
        val remote = runCatching {
            container.api.suggest(q, "hh-demo", 20).suggestions
                .filter { it.name.isNotBlank() }
                .map { SuggestEntry(it.name, it.aisle, it.source.ifBlank { "remote" }, it.barcode) }
        }.getOrDefault(emptyList())
        val local = mutableListOf<SuggestEntry>()
        // Unicode-aware Kotlin-side filtering (SQLite NOCASE is ASCII-only).
        runCatching { filterSuggestCandidates(db.pantry().candidateNames(200), q) }.getOrDefault(emptyList())
            .forEach { local += SuggestEntry(it, source = "pantry") }
        runCatching { filterSuggestCandidates(db.ingredients().candidateNames(200), q) }.getOrDefault(emptyList())
            .forEach { local += SuggestEntry(it, source = "ingredient") }
        val merged = (remote + local).distinctBy { it.name.lowercase() }.take(20)
        pantrySuggestions = merged
        pantrySuggestExpanded = merged.isNotEmpty()
    }

    val locations = remember(items) {
        (listOf(DEFAULT_PANTRY_LOCATION) + items.map { it.location.ifBlank { DEFAULT_PANTRY_LOCATION } }).distinct().sorted()
    }
    val filtered = if (locationFilter == "All") items else items.filter {
        (it.location.ifBlank { DEFAULT_PANTRY_LOCATION }) == locationFilter
    }
    val rows = filtered.map {
        PantryItem(it.id, it.name, it.quantity, it.location.ifBlank { DEFAULT_PANTRY_LOCATION }, it.expiresAt, it.lowThreshold, it.barcode, it.aisle, it.notes, it.inStock, it.boughtAt)
    }
    val flagged = rows.filter {
        val s = expiryStatus(it.expiresAtMillis)
        (s != ExpiryStatus.FRESH && s != ExpiryStatus.NO_DATE) || isLowStock(it.quantity, it.lowThreshold)
    }
    val aisles = aisleGroupedNames(rows, aisleOf = { it.aisle }, nameOf = { it.name })

    Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Pantry", style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
            OutlinedButton(onClick = { showScanner = true }) { Text("Scan") }
        }
        lastScan?.let { Text("Scanned: $it", style = MaterialTheme.typography.labelMedium) }
        pantryError?.let { Text(it, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.error) }

        // Location dropdown ('Pantry' default) + location filter.
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
            ExposedDropdownMenuBox(expanded = locationDropdownExpanded, onExpandedChange = { locationDropdownExpanded = it }, modifier = Modifier.weight(1f)) {
                OutlinedTextField(
                    value = locationFilter,
                    onValueChange = {},
                    readOnly = true,
                    label = { Text("Location") },
                    trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded = locationDropdownExpanded) },
                    modifier = Modifier.menuAnchor().fillMaxWidth(),
                )
                DropdownMenu(expanded = locationDropdownExpanded, onDismissRequest = { locationDropdownExpanded = false }) {
                    (listOf("All") + locations).forEach { loc ->
                        DropdownMenuItem(text = { Text(loc) }, onClick = { locationFilter = loc; locationDropdownExpanded = false })
                    }
                }
            }
        }

        // Add field with autocomplete.
        Box {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = pantryDraft,
                    onValueChange = { pantryDraft = it; pantryBarcode = ""; pantrySuggestExpanded = true },
                    label = { Text("Add pantry item") },
                    singleLine = true,
                    modifier = Modifier.weight(1f),
                )
                Button(onClick = { pantrySuggestExpanded = false; addManual(pantryBarcode); pantryBarcode = "" }, enabled = pantryDraft.isNotBlank()) { Text("Add") }
            }
            DropdownMenu(expanded = pantrySuggestExpanded && pantrySuggestions.isNotEmpty(), onDismissRequest = { pantrySuggestExpanded = false }, modifier = Modifier.heightIn(max = 280.dp)) {
                val (ingredients, rest) = pantrySuggestions.partition { it.source == "ingredient" }
                rest.forEach { s ->
                    DropdownMenuItem(text = { Text(s.name) }, onClick = { pantryDraft = s.name; pantryBarcode = s.barcode; pantrySuggestExpanded = false })
                }
                if (ingredients.isNotEmpty()) {
                    DropdownMenuItem(text = { Text("Ingredients", style = MaterialTheme.typography.labelLarge) }, onClick = {})
                    ingredients.forEach { s ->
                        DropdownMenuItem(text = { Text(s.name) }, onClick = { pantryDraft = s.name; pantryBarcode = s.barcode; pantrySuggestExpanded = false })
                    }
                }
            }
        }
        // New-item location picker (existing locations + custom).
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
            ExposedDropdownMenuBox(expanded = newLocationExpanded, onExpandedChange = { newLocationExpanded = it }, modifier = Modifier.weight(1f)) {
                OutlinedTextField(
                    value = newLocation,
                    onValueChange = { newLocation = it },
                    label = { Text("Location (Pantry default)") },
                    trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded = newLocationExpanded) },
                    modifier = Modifier.menuAnchor().fillMaxWidth(),
                    singleLine = true,
                )
                DropdownMenu(expanded = newLocationExpanded, onDismissRequest = { newLocationExpanded = false }) {
                    locations.forEach { loc ->
                        DropdownMenuItem(text = { Text(loc) }, onClick = { newLocation = loc; newLocationExpanded = false })
                    }
                }
            }
        }

        Text("Needs attention", style = MaterialTheme.typography.titleSmall)
        if (flagged.isEmpty()) Text("Nothing expiring or low.", color = MaterialTheme.colorScheme.secondary)
        flagged.forEach { PantryRow(it, onEdit = { id -> editingItem = items.firstOrNull { it.id == id } }, onDelete = { items.firstOrNull { e -> e.id == it.id }?.let { row -> deletePantry(row) } }) }
        Text("All", style = MaterialTheme.typography.titleSmall)
        if (rows.isEmpty()) Text("Pantry is empty — scan an item to start.", color = MaterialTheme.colorScheme.secondary)
        aisles.forEach { aisle ->
            val key = normalizedAisleKey(aisle)
            val group = rows.filter { normalizedAisleKey(it.aisle) == key }.sortedBy { it.name.lowercase() }
            val header = if (aisle.trim().isEmpty()) "Other" else aisle.trim().replaceFirstChar { it.uppercase() }
            Text("$header (${group.size})", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.secondary)
            group.forEach { PantryRow(it, onEdit = { id -> editingItem = items.firstOrNull { it.id == id } }, onDelete = { items.firstOrNull { e -> e.id == it.id }?.let { row -> deletePantry(row) } }) }
        }
        Spacer(Modifier.height(56.dp))
    }

    if (showScanner) {
        BarcodeScannerDialog(
            onDismiss = { showScanner = false },
            // A late camera callback racing Cancel must not insert.
            onCode = { code -> if (showScanner) { showScanner = false; addScanned(code) } },
        )
    }

    editingItem?.let { row ->
        PantryEditDialog(
            item = row,
            locations = locations,
            onDismiss = { editingItem = null },
            onSave = { updated ->
                scope.launch {
                    runCatching {
                        val now = System.currentTimeMillis()
                        val did = deviceId.ifEmpty { container.syncEngine.deviceId() }
                        val merged = updated.copy(
                            aisle = updated.aisle.ifBlank { guessAisle(updated.name) },
                            location = updated.location.ifBlank { DEFAULT_PANTRY_LOCATION },
                            updatedAt = now, deviceId = did,
                        )
                        db.pantry().upsertAll(listOf(merged))
                        editingItem = null
                        reload()
                        enqueuePantry(merged)
                    }.onFailure {
                        pantryError = "Couldn't save pantry item ($it)."
                    }
                }
            },
            onDelete = { target ->
                editingItem = null
                deletePantry(target)
            },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PantryEditDialog(
    item: PantryItemEntity,
    locations: List<String>,
    onDismiss: () -> Unit,
    onSave: (PantryItemEntity) -> Unit,
    onDelete: (PantryItemEntity) -> Unit,
) {
    var name by remember(item.id) { mutableStateOf(item.name) }
    var quantity by remember(item.id) { mutableStateOf(item.quantity) }
    var inStock by remember(item.id) { mutableStateOf(item.inStock) }
    var notes by remember(item.id) { mutableStateOf(item.notes) }
    var aisle by remember(item.id) { mutableStateOf(item.aisle) }
    var aisleExpanded by remember { mutableStateOf(false) }
    var location by remember(item.id) { mutableStateOf(item.location.ifBlank { DEFAULT_PANTRY_LOCATION }) }
    var locationExpanded by remember { mutableStateOf(false) }
    var expiresText by remember(item.id) {
        mutableStateOf(
            item.expiresAt?.let {
                Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate().format(DateTimeFormatter.ISO_DATE)
            } ?: "",
        )
    }
    var expiresError by remember(item.id) { mutableStateOf<String?>(null) }
    var boughtText by remember(item.id) {
        mutableStateOf(
            item.boughtAt?.let {
                Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate().format(DateTimeFormatter.ISO_DATE)
            } ?: "",
        )
    }
    var boughtError by remember(item.id) { mutableStateOf<String?>(null) }
    var lowThreshold by remember(item.id) { mutableStateOf(item.lowThreshold) }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Edit pantry item") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(value = name, onValueChange = { name = it }, label = { Text("Name") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(value = notes, onValueChange = { notes = it }, label = { Text("Notes") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = { quantity = adjustQuantity(quantity, -1.0) }) { Text("−") }
                    OutlinedTextField(value = quantity, onValueChange = { quantity = it }, label = { Text("Quantity") }, singleLine = true, modifier = Modifier.weight(1f))
                    OutlinedButton(onClick = { quantity = adjustQuantity(quantity, +1.0) }) { Text("+") }
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("In stock", modifier = Modifier.weight(1f))
                    Switch(checked = inStock, onCheckedChange = { inStock = it })
                }
                ExposedDropdownMenuBox(expanded = aisleExpanded, onExpandedChange = { aisleExpanded = it }) {
                    OutlinedTextField(
                        value = aisle, onValueChange = { aisle = it }, label = { Text("Aisle") },
                        trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded = aisleExpanded) },
                        modifier = Modifier.menuAnchor().fillMaxWidth(), singleLine = true,
                    )
                    DropdownMenu(expanded = aisleExpanded, onDismissRequest = { aisleExpanded = false }) {
                        canonicalAisleDisplayNames.forEach { a ->
                            DropdownMenuItem(text = { Text(a) }, onClick = { aisle = a; aisleExpanded = false })
                        }
                    }
                }
                ExposedDropdownMenuBox(expanded = locationExpanded, onExpandedChange = { locationExpanded = it }) {
                    OutlinedTextField(
                        value = location, onValueChange = { location = it }, label = { Text("Location") },
                        trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded = locationExpanded) },
                        modifier = Modifier.menuAnchor().fillMaxWidth(), singleLine = true,
                    )
                    DropdownMenu(expanded = locationExpanded, onDismissRequest = { locationExpanded = false }) {
                        (locations + listOf(DEFAULT_PANTRY_LOCATION)).distinct().forEach { loc ->
                            DropdownMenuItem(text = { Text(loc) }, onClick = { location = loc; locationExpanded = false })
                        }
                    }
                }
                OutlinedTextField(
                    value = expiresText,
                    onValueChange = { expiresText = it; expiresError = null },
                    label = { Text("Expires (YYYY-MM-DD)") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                    isError = expiresError != null,
                )
                expiresError?.let { Text(it, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.error) }
                OutlinedTextField(
                    value = boughtText,
                    onValueChange = { boughtText = it; boughtError = null },
                    label = { Text("Bought (YYYY-MM-DD)") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                    isError = boughtError != null,
                )
                boughtError?.let { Text(it, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.error) }
                OutlinedTextField(value = lowThreshold, onValueChange = { lowThreshold = it }, label = { Text("Low threshold") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                if (item.barcode.isNotBlank()) Text("Barcode: ${item.barcode}", style = MaterialTheme.typography.labelSmall)
            }
        },
        confirmButton = {
            Button(
                onClick = {
                    // An invalid nonblank date must NOT silently clear the
                    // existing value: surface an inline error and keep the
                    // dialog open. Only blank clears.
                    val rawExpires = expiresText.trim()
                    val expires = if (rawExpires.isEmpty()) {
                        null
                    } else {
                        runCatching { LocalDate.parse(rawExpires, DateTimeFormatter.ISO_DATE).atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli() }.getOrNull()
                    }
                    if (rawExpires.isNotEmpty() && expires == null) {
                        expiresError = "Use YYYY-MM-DD."
                        return@Button
                    }
                    val rawBought = boughtText.trim()
                    val bought = if (rawBought.isEmpty()) {
                        null
                    } else {
                        runCatching { LocalDate.parse(rawBought, DateTimeFormatter.ISO_DATE).atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli() }.getOrNull()
                    }
                    if (rawBought.isNotEmpty() && bought == null) {
                        boughtError = "Use YYYY-MM-DD."
                        return@Button
                    }
                    onSave(item.copy(name = name.trim(), notes = notes.trim(), quantity = quantity.trim(), inStock = inStock, boughtAt = bought, aisle = aisle.trim(), location = location.trim(), expiresAt = expires, lowThreshold = lowThreshold.trim()))
                },
                enabled = name.trim().isNotEmpty(),
            ) { Text("Save") }
        },
        dismissButton = {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                TextButton(onClick = { onDelete(item) }) { Text("Delete") }
                TextButton(onClick = onDismiss) { Text("Cancel") }
            }
        },
    )
}

/** CameraX + MLKit barcode scanner with manual entry fallback. */
@Composable
private fun BarcodeScannerDialog(onDismiss: () -> Unit, onCode: (String) -> Unit) {
    var manualCode by remember { mutableStateOf("") }
    // Consumed/dismissed guard: a late analyzer callback after Cancel (or
    // after a first hit) must not fire onCode a second time.
    var consumed by remember { mutableStateOf(false) }
    fun fire(code: String) {
        if (!consumed) {
            consumed = true
            onCode(code)
        }
    }
    AlertDialog(
        onDismissRequest = { consumed = true; onDismiss() },
        title = { Text("Scan barcode") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                BarcodeCameraView(onScanned = ::fire)
                OutlinedTextField(
                    value = manualCode,
                    onValueChange = { manualCode = it },
                    label = { Text("Enter barcode manually") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        },
        confirmButton = {
            Button(
                onClick = {
                    val code = manualCode.trim()
                    if (code.isNotEmpty()) fire(code)
                },
                enabled = manualCode.trim().isNotEmpty(),
            ) { Text("Use this code") }
        },
        dismissButton = { TextButton(onClick = { consumed = true; onDismiss() }) { Text("Cancel") } },
    )
}

@Composable
private fun BarcodeCameraView(onScanned: (String) -> Unit) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current
    var hasPermission by remember {
        mutableStateOf(
            ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED,
        )
    }
    val handled = remember { AtomicBoolean(false) }
    val scanner = remember { BarcodeScanning.getClient() }
    val executor = remember { Executors.newSingleThreadExecutor() }
    var cameraProvider by remember { mutableStateOf<ProcessCameraProvider?>(null) }
    // Release the executor/analyzer/scanner and unbind the camera when the
    // dialog leaves composition (dismiss or successful scan).
    DisposableEffect(Unit) {
        onDispose {
            runCatching { cameraProvider?.unbindAll() }
            runCatching { scanner.close() }
            executor.shutdown()
        }
    }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        hasPermission = granted
    }
    LaunchedEffect(Unit) {
        if (!hasPermission) launcher.launch(Manifest.permission.CAMERA)
    }
    if (!hasPermission) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Camera permission needed for live scan — or enter the code manually.", style = MaterialTheme.typography.bodySmall)
            OutlinedButton(onClick = { launcher.launch(Manifest.permission.CAMERA) }) { Text("Grant camera") }
        }
        return
    }
    AndroidView(
        factory = { ctx ->
            val previewView = PreviewView(ctx)
            val cameraProviderFuture = ProcessCameraProvider.getInstance(ctx)
            cameraProviderFuture.addListener({
                val provider = cameraProviderFuture.get()
                cameraProvider = provider
                val preview = Preview.Builder().build().also {
                    it.setSurfaceProvider(previewView.surfaceProvider)
                }
                val analysis = ImageAnalysis.Builder()
                    .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                    .build()
                analysis.setAnalyzer(executor) { imageProxy ->
                    val mediaImage = imageProxy.image
                    if (mediaImage != null && !handled.get()) {
                        val image = InputImage.fromMediaImage(mediaImage, imageProxy.imageInfo.rotationDegrees)
                        scanner.process(image)
                            .addOnSuccessListener { barcodes ->
                                val code = barcodes.firstOrNull()?.rawValue?.trim().orEmpty()
                                if (code.isNotEmpty() && handled.compareAndSet(false, true)) {
                                    onScanned(code)
                                }
                            }
                            .addOnCompleteListener { imageProxy.close() }
                            .addOnFailureListener { imageProxy.close() }
                    } else {
                        imageProxy.close()
                    }
                }
                runCatching {
                    provider.unbindAll()
                    provider.bindToLifecycle(lifecycle, CameraSelector.DEFAULT_BACK_CAMERA, preview, analysis)
                }.onFailure { Log.e("ShopScreen", "Camera bind failed: $it") }
            }, ContextCompat.getMainExecutor(ctx))
            previewView
        },
        modifier = Modifier.fillMaxWidth().height(220.dp),
    )
}

@Composable
private fun PantryRow(item: PantryItem, onEdit: ((String) -> Unit)? = null, onDelete: (() -> Unit)? = null) {
    Card(
        modifier = Modifier.fillMaxWidth().let { m ->
            if (onEdit != null) m.clickable { onEdit(item.id) } else m
        },
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(12.dp)) {
            Column(Modifier.weight(1f)) {
            Text(item.name, style = MaterialTheme.typography.bodyLarge)
            if (item.notes.isNotEmpty()) Text(item.notes, style = MaterialTheme.typography.labelSmall)
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                if (item.location.isNotEmpty()) Text(item.location, style = MaterialTheme.typography.labelSmall)
                if (item.quantity.isNotEmpty()) Text(item.quantity, style = MaterialTheme.typography.labelSmall)
                if (item.aisle.isNotEmpty()) Text(item.aisle, style = MaterialTheme.typography.labelSmall)
                if (!item.inStock) {
                    Text("Out of stock", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.secondary)
                }
                if (isLowStock(item.quantity, item.lowThreshold)) {
                    Text("Low", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.tertiary)
                }
                when (expiryStatus(item.expiresAtMillis)) {
                    ExpiryStatus.EXPIRED -> Text("Expired", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.error)
                    ExpiryStatus.EXPIRING_SOON -> Text("Expiring soon", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.tertiary)
                    ExpiryStatus.FRESH, ExpiryStatus.NO_DATE -> Unit
                }
            }
            }
            if (onDelete != null) {
                IconButton(onClick = onDelete) {
                    Icon(Icons.Filled.Delete, contentDescription = "Delete ${item.name}")
                }
            }
        }
    }
}
