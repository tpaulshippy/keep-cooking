// Keep Cooking — Lane 4 Shop/Pantry: multi-list aisle-sorted views + pantry
// Consumes Core ShoppingList/ListItem/PantryItem via snapshots (no new
// persistence, no auth/sync changes). iPad-compatible: NavigationStack
// content for the Lane 2 PadSplitView; pantry gets a two-column grid under
// .regular size class.

import SwiftUI

// MARK: - Snapshots

public struct ShopItemSnapshot: Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var quantity: String
    public var aisle: String
    public var checked: Bool
    public var recipeId: String?
    public var barcode: String
    public var notes: String
    public init(id: String, name: String, quantity: String = "",
                aisle: String = "", checked: Bool = false, recipeId: String? = nil,
                barcode: String = "", notes: String = "") {
        self.id = id; self.name = name; self.quantity = quantity
        self.aisle = aisle; self.checked = checked; self.recipeId = recipeId
        self.barcode = barcode; self.notes = notes
    }
}

public struct ShoppingListSnapshot: Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var items: [ShopItemSnapshot]
    public init(id: String, name: String, items: [ShopItemSnapshot] = []) {
        self.id = id; self.name = name; self.items = items
    }
}

public struct PantrySnapshot: Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var quantity: String
    public var location: String
    public var expiresAt: Date?
    public var lowThreshold: String
    public var barcode: String
    public var aisle: String
    public var notes: String
    public var boughtAt: Date?
    public var inStock: Bool
    public init(id: String, name: String, quantity: String = "", location: String = "Pantry",
                expiresAt: Date? = nil, lowThreshold: String = "", barcode: String = "",
                aisle: String = "", notes: String = "", boughtAt: Date? = nil, inStock: Bool = true) {
        self.id = id; self.name = name; self.quantity = quantity
        self.location = location; self.expiresAt = expiresAt
        self.lowThreshold = lowThreshold; self.barcode = barcode
        self.aisle = aisle; self.notes = notes; self.boughtAt = boughtAt
        self.inStock = inStock
    }
}

// MARK: - List filter / sort

public enum GroceryFilter: String, CaseIterable, Hashable, Sendable {
    case all = "All"
    case bought = "Bought"
    case toBuy = "To Buy"
}

public enum GrocerySort: String, CaseIterable, Hashable, Sendable {
    case aisle = "Aisle"
    case recipe = "Recipe"
}

// MARK: - Suggest field (debounced network + local fallback)

/// Add-item field with a debounced GET /api/suggest dropdown plus a local
/// fallback (filters existing pantry/list/ingredient names). Selecting a
/// row fills the name and stashes its aisle/barcode metadata; submit
/// forwards `(name, aisle, barcode)` so the caller stores them instead of
/// discarding them (falls back to nil when the text was edited after pick).
public struct SuggestField: View {
    @Binding var text: String
    var placeholder: String
    var localCandidates: [String]
    var onPickAisle: ((String) -> Void)?
    var onPickBarcode: ((String) -> Void)?
    /// Fires on suggestion selection with (name, aisle?, barcode?) so the
    /// host's Add button can forward the same metadata as onSubmit.
    var onPick: ((String, String?, String?) -> Void)?
    var onSubmit: (String, String?, String?) -> Void
    @State private var results: [SuggestResult] = []
    @State private var showDropdown = false
    @State private var task: Task<Void, Never>?
    @State private var pickedName: String?
    @State private var pickedAisle: String?
    @State private var pickedBarcode: String?

    public init(text: Binding<String>, placeholder: String = "Add item",
                localCandidates: [String] = [],
                onPickAisle: ((String) -> Void)? = nil,
                onPickBarcode: ((String) -> Void)? = nil,
                onPick: ((String, String?, String?) -> Void)? = nil,
                onSubmit: @escaping (String, String?, String?) -> Void) {
        _text = text; self.placeholder = placeholder
        self.localCandidates = localCandidates
        self.onPickAisle = onPickAisle; self.onPickBarcode = onPickBarcode
        self.onPick = onPick
        self.onSubmit = onSubmit
    }

    public var body: some View {
        VStack(spacing: 0) {
            TextField(placeholder, text: $text)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .onChange(of: text) { _, v in debounce(query: v) }
                .onSubmit { onSubmit(text, effectiveAisle, effectiveBarcode) }
            if showDropdown && !results.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Ingredients")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 2)
                    ForEach(results, id: \.name) { r in
                        Button {
                            text = r.name
                            pickedName = r.name
                            pickedAisle = r.aisle.isEmpty ? nil : r.aisle
                            pickedBarcode = r.barcode.isEmpty ? nil : r.barcode
                            if !r.aisle.isEmpty { onPickAisle?(r.aisle) }
                            if !r.barcode.isEmpty { onPickBarcode?(r.barcode) }
                            onPick?(r.name, pickedAisle, pickedBarcode)
                            showDropdown = false
                        } label: {
                            HStack {
                                Text(r.name).foregroundStyle(.primary)
                                Spacer()
                                if !r.aisle.isEmpty {
                                    Text(displayAisleName(r.aisle))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    /// Stashed metadata, valid only when the text still matches the pick
    /// (manual edits after picking discard it; the caller guesses instead).
    private var effectiveAisle: String? {
        pickedName == text ? pickedAisle : nil
    }

    private var effectiveBarcode: String? {
        pickedName == text ? pickedBarcode : nil
    }

    private func debounce(query: String) {
        task?.cancel()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 1 else {
            results = []; showDropdown = false; return
        }
        task = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            var remote: [SuggestResult] = []
            if q.count >= 2 { remote = await ShopNetwork.suggest(query: q) }
            guard !Task.isCancelled else { return }
            if remote.isEmpty {
                remote = localSuggest(query: q, candidates: localCandidates)
                    .map { SuggestResult(name: $0, aisle: guessAisle(for: $0)) }
            }
            results = remote
            showDropdown = !remote.isEmpty
        }
    }
}

// MARK: - Quantity stepper (numeric-prefix quantities)

public struct QuantityStepperRow: View {
    @Binding var quantity: String
    public init(quantity: Binding<String>) { _quantity = quantity }
    public var body: some View {
        HStack {
            TextField("Quantity", text: $quantity)
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
            Stepper("", value: Binding(
                get: { numericPrefix(quantity) ?? 1 },
                set: { quantity = setNumericPrefix(quantity, to: $0) }
            ), in: 0...99, step: 1)
            .labelsHidden()
        }
    }
}

/// Locale-aware decimal parsing for the stepper (same approach as Android:
/// parse the numeric prefix with the locale decimal separator, keep the
/// unit suffix text after the numeric prefix untouched).
private let stepperNumberFormatter: NumberFormatter = {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.locale = Locale.current
    return f
}()

/// Splits "1,5 kg" into ("1,5", "kg"): the longest leading run of
/// number-ish characters (digits, signs, locale decimal/grouping
/// separators plus ASCII "."/"," fallbacks).
private func splitNumericPrefix(_ s: String) -> (head: String, unit: String) {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    let decSep = Locale.current.decimalSeparator ?? "."
    let grpSep = Locale.current.groupingSeparator ?? ","
    var i = t.startIndex
    while i < t.endIndex {
        let c = t[i]
        if c.isNumber { i = t.index(after: i); continue }
        let sc = String(c)
        if sc == decSep || sc == grpSep || c == "." || c == "," || c == "+" || c == "-" {
            i = t.index(after: i); continue
        }
        break
    }
    let head = String(t[..<i])
    let unit = String(t[i...]).trimmingCharacters(in: .whitespaces)
    return (head, unit)
}

private func numericPrefix(_ s: String) -> Double? {
    let (head, _) = splitNumericPrefix(s)
    let trimmed = head.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty, trimmed.contains(where: { $0.isNumber }) else { return nil }
    if let n = stepperNumberFormatter.number(from: trimmed) { return n.doubleValue }
    // ASCII fallback (e.g. "." typed under a "," locale).
    return Double(trimmed.replacingOccurrences(of: ",", with: "."))
}

private func setNumericPrefix(_ s: String, to v: Double) -> String {
    let (_, unit) = splitNumericPrefix(s)
    let n: String
    if v.truncatingRemainder(dividingBy: 1) == 0 {
        n = String(Int(v))
    } else {
        n = stepperNumberFormatter.string(from: NSNumber(value: v)) ?? String(v)
    }
    return unit.isEmpty ? n : "\(n) \(unit)"
}

// MARK: - Aisle picker row (canonical 15 + Other)

public struct AislePickerRow: View {
    @Binding var aisle: String
    public init(aisle: Binding<String>) { _aisle = aisle }
    public var body: some View {
        Picker("Aisle", selection: Binding(
            get: { canonicalAisleValue(aisle) },
            set: { aisle = $0 }
        )) {
            ForEach(canonicalAisles + ["other"], id: \.self) { a in
                Text(displayAisleName(a)).tag(a)
            }
        }
    }
}

private func canonicalAisleValue(_ raw: String) -> String {
    let k = normalizedAisleKey(raw)
    if k.isEmpty { return "other" }
    if canonicalAisles.contains(k) { return k }
    return "other"
}

// MARK: - Edit grocery item

/// Edit Grocery Item screen: Ingredient field + Notes, Quantity stepper,
/// Aisle picker row, Grocery List picker row.
public struct EditGroceryItemView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var notes: String
    @State private var quantity: String
    @State private var aisle: String
    @State private var listId: String
    private let lists: [(id: String, name: String)]
    var onSave: (_ name: String, _ notes: String, _ quantity: String, _ aisle: String, _ listId: String) -> Void

    public init(item: ShopItemSnapshot, currentListId: String,
                lists: [(id: String, name: String)],
                onSave: @escaping (String, String, String, String, String) -> Void) {
        _name = State(initialValue: item.name)
        _notes = State(initialValue: item.notes)
        _quantity = State(initialValue: item.quantity)
        _aisle = State(initialValue: item.aisle.isEmpty ? guessAisle(for: item.name) : item.aisle)
        _listId = State(initialValue: currentListId)
        self.lists = lists; self.onSave = onSave
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Item") {
                    TextField("Ingredient", text: $name)
                        .textInputAutocapitalization(.words)
                    TextField("Notes", text: $notes)
                }
                Section("Quantity") {
                    QuantityStepperRow(quantity: $quantity)
                }
                Section {
                    AislePickerRow(aisle: $aisle)
                    Picker("Grocery List", selection: $listId) {
                        ForEach(lists, id: \.id) { l in
                            Text(l.name).tag(l.id)
                        }
                    }
                }
            }
            .navigationTitle("Edit Grocery Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(name.trimmingCharacters(in: .whitespacesAndNewlines),
                               notes, quantity, aisle, listId)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - Edit pantry item

/// Edit Pantry Item screen: Ingredient + Notes, Quantity stepper, In Stock
/// toggle, Bought date, Expires, Aisle picker, Location picker (existing
/// locations + custom).
public struct EditPantryItemView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var notes: String
    @State private var quantity: String
    @State private var inStock: Bool
    @State private var hasBoughtDate: Bool
    @State private var boughtAt: Date
    @State private var hasExpiry: Bool
    @State private var expiresAt: Date
    @State private var aisle: String
    @State private var location: String
    @State private var customLocation = ""
    private let existingLocations: [String]
    var onSave: (_ name: String, _ notes: String, _ quantity: String, _ inStock: Bool,
                  _ boughtAt: Date?, _ expiresAt: Date?, _ aisle: String, _ location: String) -> Void

    public init(item: PantrySnapshot, existingLocations: [String] = [],
                onSave: @escaping (String, String, String, Bool, Date?, Date?, String, String) -> Void) {
        _name = State(initialValue: item.name)
        _notes = State(initialValue: item.notes)
        _quantity = State(initialValue: item.quantity)
        _inStock = State(initialValue: item.inStock)
        _hasBoughtDate = State(initialValue: item.boughtAt != nil)
        _boughtAt = State(initialValue: item.boughtAt ?? Date())
        _hasExpiry = State(initialValue: item.expiresAt != nil)
        _expiresAt = State(initialValue: item.expiresAt ?? Date())
        _aisle = State(initialValue: item.aisle.isEmpty ? guessAisle(for: item.name) : item.aisle)
        _location = State(initialValue: item.location.isEmpty ? "Pantry" : item.location)
        self.existingLocations = existingLocations; self.onSave = onSave
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Item") {
                    TextField("Ingredient", text: $name)
                        .textInputAutocapitalization(.words)
                    TextField("Notes", text: $notes)
                }
                Section("Stock") {
                    QuantityStepperRow(quantity: $quantity)
                    Toggle("In Stock", isOn: $inStock)
                }
                Section("Dates") {
                    Toggle("Bought date", isOn: $hasBoughtDate)
                    if hasBoughtDate {
                        DatePicker("Bought", selection: $boughtAt, displayedComponents: .date)
                    }
                    Toggle("Expires", isOn: $hasExpiry)
                    if hasExpiry {
                        DatePicker("Expires", selection: $expiresAt, displayedComponents: .date)
                    }
                }
                Section("Placement") {
                    AislePickerRow(aisle: $aisle)
                    Picker("Location", selection: $location) {
                        ForEach(pickerValues, id: \.self) { v in
                            Text(pickerLabel(for: v)).tag(v)
                        }
                    }
                    if location == "__custom__" {
                        TextField("Custom location", text: $customLocation)
                            .textInputAutocapitalization(.words)
                    }
                }
            }
            .navigationTitle("Edit Pantry Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let loc = location == "__custom__"
                            ? (customLocation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "Pantry" : customLocation.trimmingCharacters(in: .whitespacesAndNewlines))
                            : location
                        onSave(name.trimmingCharacters(in: .whitespacesAndNewlines), notes,
                               quantity, inStock,
                               hasBoughtDate ? boughtAt : nil,
                               hasExpiry ? expiresAt : nil, aisle, loc)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private var pickerValues: [String] {
        var base = existingLocations.filter { !$0.isEmpty }
        if !base.contains(location) && location != "__custom__" && !location.isEmpty {
            base.append(location)
        }
        if base.isEmpty { base = ["Pantry"] }
        return base + ["__custom__"]
    }

    private func pickerLabel(for value: String) -> String {
        value == "__custom__" ? "Custom…" : value
    }
}

// MARK: - Grocery lists sheet (create / swipe-delete / add)

public struct GroceryListsSheet: View {
    @Environment(\.dismiss) private var dismiss
    var lists: [ShoppingListSnapshot]
    var selectedId: String?
    var onSelect: (String) -> Void
    var onAdd: (String) -> Void
    var onDelete: (String) -> Void
    var onRename: ((String, String) -> Void)?
    var onDuplicate: ((String) -> Void)?
    @State private var newName = ""
    @State private var renameId: String?
    @State private var renameText = ""

    public init(lists: [ShoppingListSnapshot], selectedId: String? = nil,
                onSelect: @escaping (String) -> Void,
                onAdd: @escaping (String) -> Void,
                onDelete: @escaping (String) -> Void,
                onRename: ((String, String) -> Void)? = nil,
                onDuplicate: ((String) -> Void)? = nil) {
        self.lists = lists; self.selectedId = selectedId
        self.onSelect = onSelect; self.onAdd = onAdd
        self.onDelete = onDelete; self.onRename = onRename; self.onDuplicate = onDuplicate
    }

    public var body: some View {
        NavigationStack {
            List {
                ForEach(lists) { list in
                    Button {
                        onSelect(list.id)
                        dismiss()
                    } label: {
                        HStack {
                            Text(list.name).foregroundStyle(.primary)
                            Spacer()
                            Text("\(list.items.count)")
                                .font(.subheadline).foregroundStyle(.secondary)
                            if list.id == selectedId {
                                Image(systemName: "checkmark").font(.subheadline.weight(.semibold))
                            }
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) { onDelete(list.id) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                    .swipeActions(edge: .leading) {
                        if onDuplicate != nil {
                            Button { onDuplicate?(list.id) } label: {
                                Label("Duplicate", systemImage: "plus.square.on.square")
                            }
                            .tint(Brand.accent)
                        }
                    }
                    .contextMenu {
                        if onRename != nil {
                            Button("Rename") {
                                renameId = list.id
                                renameText = list.name
                            }
                        }
                        if onDuplicate != nil {
                            Button("Duplicate") { onDuplicate?(list.id) }
                        }
                        Button("Delete", role: .destructive) { onDelete(list.id) }
                    }
                }
                .onDelete { offsets in
                    for i in offsets { onDelete(lists[i].id) }
                }
                Section("New list") {
                    HStack {
                        TextField("Name", text: $newName)
                            .submitLabel(.done)
                            .onSubmit(add)
                        Button("Add", action: add)
                            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .navigationTitle("Grocery Lists")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Rename list", isPresented: Binding(
                get: { renameId != nil }, set: { if !$0 { renameId = nil } }
            )) {
                TextField("Name", text: $renameText)
                Button("Save") {
                    if let id = renameId { onRename?(id, renameText) }
                    renameId = nil
                }
                Button("Cancel", role: .cancel) { renameId = nil }
            }
        }
    }

    private func add() {
        let t = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        onAdd(t)
        newName = ""
    }
}

// MARK: - Shopping lists (aisle-sorted, check-off)

/// Multi-list view: each list groups unchecked items under aisle-sorted
/// Section headers, shows an "X of Y left" progress header, and keeps
/// checked items collapsible. `onToggle(listId:itemId:)` persists the flip
/// via the caller's SwiftData context. `onAddItem(listId:name:aisle:barcode:)`
/// persists a manually added row (nil = add row hidden); the suggest field
/// forwards picked aisle/barcode metadata when the user chose a suggestion.
public struct ShopListsView: View {
    private let lists: [ShoppingListSnapshot]
    var onToggle: ((String, String) -> Void)?
    var onAddRecipeToList: ((String) -> Void)? // recipeId -> scaled add sheet
    var onAddItem: ((String, String, String?, String?) -> Void)? // (listId, name, aisle, barcode) -> insert item
    var onEditItem: ((String, ShopItemSnapshot) -> Void)? // (listId, item) -> edit screen
    var onBarcode: ((String, String) -> Void)? // (listId, code) -> lookup insert
    /// (listId) -> tombstone list (sync-safe delete). Nil hides the UI.
    var onDeleteList: ((String) -> Void)?
    /// (listId, itemId) -> remove item + bump parent list (sync picks it up
    /// via the parent envelope). Nil hides the UI.
    var onDeleteItem: ((String, String) -> Void)?
    var localSuggestNames: [String] = []
    /// Recipe id → title for the Sort By Recipe group headers.
    var recipeNames: [String: String] = [:]
    @State private var collapsedChecked: Set<String> = []
    @State private var drafts: [String: String] = [:]
    @State private var pickedMeta: [String: (name: String, aisle: String?, barcode: String?)] = [:]
    @State private var showScannerFor: String? = nil
    @State private var searchText = ""
    @State private var filter: GroceryFilter = .all
    @State private var sort: GrocerySort = .aisle
    @State private var pendingListDelete: ShoppingListSnapshot?
    @State private var pendingItemDelete: PendingItemDelete?

    public init(lists: [ShoppingListSnapshot],
                onToggle: ((String, String) -> Void)? = nil,
                onAddRecipeToList: ((String) -> Void)? = nil,
                onAddItem: ((String, String, String?, String?) -> Void)? = nil,
                onDeleteList: ((String) -> Void)? = nil,
                onDeleteItem: ((String, String) -> Void)? = nil) {
        self.lists = lists; self.onToggle = onToggle
        self.onAddRecipeToList = onAddRecipeToList; self.onAddItem = onAddItem
        self.onDeleteList = onDeleteList; self.onDeleteItem = onDeleteItem
    }

    public init(lists: [ShoppingListSnapshot],
                onToggle: ((String, String) -> Void)? = nil,
                onAddRecipeToList: ((String) -> Void)? = nil,
                onAddItem: ((String, String, String?, String?) -> Void)? = nil,
                onEditItem: ((String, ShopItemSnapshot) -> Void)?,
                onBarcode: ((String, String) -> Void)?,
                localSuggestNames: [String],
                recipeNames: [String: String] = [:],
                onDeleteList: ((String) -> Void)? = nil,
                onDeleteItem: ((String, String) -> Void)? = nil) {
        self.lists = lists; self.onToggle = onToggle
        self.onAddRecipeToList = onAddRecipeToList; self.onAddItem = onAddItem
        self.onEditItem = onEditItem; self.onBarcode = onBarcode
        self.localSuggestNames = localSuggestNames
        self.recipeNames = recipeNames
        self.onDeleteList = onDeleteList; self.onDeleteItem = onDeleteItem
    }

    public var body: some View {
        Group {
            if lists.isEmpty {
                emptyListsView
            } else {
                filledListsView
            }
        }
        .safeAreaPadding(.bottom, 8)
        .confirmationDialog(
            pendingListDelete.map { "Delete \"\($0.name)\"?" } ?? "Delete this list?",
            isPresented: Binding(
                get: { pendingListDelete != nil },
                set: { if !$0 { pendingListDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let target = pendingListDelete {
                    onDeleteList?(target.id)
                }
                pendingListDelete = nil
            }
            .accessibilityIdentifier("shop-confirm-delete")
            Button("Cancel", role: .cancel) { pendingListDelete = nil }
        } message: {
            Text(pendingListDelete.map { "This removes \"\($0.name)\" and its items." } ?? "")
        }
        .confirmationDialog(
            pendingItemDelete.map { "Delete \"\($0.name)\"?" } ?? "Delete this item?",
            isPresented: Binding(
                get: { pendingItemDelete != nil },
                set: { if !$0 { pendingItemDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let target = pendingItemDelete {
                    onDeleteItem?(target.listId, target.itemId)
                }
                pendingItemDelete = nil
            }
            .accessibilityIdentifier("shop-confirm-delete")
            Button("Cancel", role: .cancel) { pendingItemDelete = nil }
        } message: {
            Text(pendingItemDelete.map { "This removes \"\($0.name)\" from the list." } ?? "")
        }
        .sheet(item: Binding(
            get: { showScannerFor.map { ScannerID(id: $0) } },
            set: { showScannerFor = $0?.id }
        )) { holder in
            BarcodeScannerStub { code in
                onBarcode?(holder.id, code)
            }
        }
    }

    private var emptyListsView: some View {
        ContentUnavailableView {
            Label("No lists yet", systemImage: "cart")
        } description: {
            Text("Add a week to a list from the Plan tab.")
        }
    }

    private var filledListsView: some View {
        VStack(spacing: 0) {
            // Add-item row(s) + Purchased filter + Sort By (sticky top bar).
            VStack(spacing: 8) {
                ForEach(lists) { list in
                    if onAddItem != nil || onBarcode != nil {
                        addRow(for: list)
                    }
                }
                HStack {
                    Picker("Purchased", selection: $filter) {
                        ForEach(GroceryFilter.allCases, id: \.self) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                    Spacer()
                    SwiftUI.Menu {
                        ForEach(GrocerySort.allCases, id: \.self) { s in
                            Button {
                                sort = s
                            } label: {
                                HStack {
                                    Text(s.rawValue)
                                    if sort == s {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        Label("Sort By: \(sort.rawValue)", systemImage: "arrow.up.arrow.down")
                            .font(.subheadline)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            List {
                ForEach(lists) { list in
                    listProgressSection(for: list)
                    ForEach(visibleAisles(in: list), id: \.self) { aisle in
                        Section(groupHeader(aisle: aisle, count: visibleItems(in: list, aisle: aisle).count)) {
                            ForEach(visibleItems(in: list, aisle: aisle)) { item in
                                itemRow(listId: list.id, item: item)
                            }
                        }
                    }
                    if !filteredChecked(in: list).isEmpty && filter != .toBuy {
                        Section {
                            DisclosureGroup(isExpanded: checkedBinding(for: list.id)) {
                                ForEach(filteredChecked(in: list)) { item in
                                    itemRow(listId: list.id, item: item)
                                }
                            } label: {
                                Text("Checked (\(filteredChecked(in: list).count))")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    } else if list.items.isEmpty {
                        Section {
                            Text(onAddItem == nil ? "Nothing here yet." : "Nothing here yet — add the first item above.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .accessibilityIdentifier("lists-view")
            // Sticky bottom panel: search pins above the home indicator.
            Divider()
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $searchText)
                    .submitLabel(.search)
                    .accessibilityIdentifier("shopping-search-field")
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Clear search")
                    .accessibilityIdentifier("shopping-search-clear")
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemBackground))
        }
    }

    /// Add-item row for one list (sticky top bar). Forwards picked
    /// suggestion metadata on submit; the scan button needs onBarcode.
    private func addRow(for list: ShoppingListSnapshot) -> some View {
        HStack {
            SuggestField(text: draftBinding(for: list.id),
                         placeholder: "Add item",
                         localCandidates: localSuggestNames,
                         onPick: { name, aisle, barcode in
                pickedMeta[list.id] = (name, aisle, barcode)
            },
                         onSubmit: { name, aisle, barcode in
                submitDraft(for: list.id, name: name,
                            aisle: aisle, barcode: barcode)
            })
            .accessibilityIdentifier("add-item-field-\(list.id)")
            if onBarcode != nil {
                Button {
                    showScannerFor = list.id
                } label: {
                    Image(systemName: "barcode.viewfinder")
                }
                .accessibilityIdentifier("list-scan-button-\(list.id)")
            }
            Button("Add") {
                let draft = draftText(for: list.id)
                if let m = pickedMeta[list.id], m.name == draft {
                    submitDraft(for: list.id, name: draft,
                                aisle: m.aisle, barcode: m.barcode)
                } else {
                    submitDraft(for: list.id)
                }
            }
                .buttonStyle(.bordered)
                .disabled(draftText(for: list.id)
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private struct ScannerID: Identifiable {
        var id: String
    }

    private struct PendingItemDelete: Identifiable {
        var listId: String
        var itemId: String
        var name: String
        var id: String { itemId }
    }

    // MARK: Sections

    private func listProgressSection(for list: ShoppingListSnapshot) -> some View {
        let total = list.items.count
        let left = list.items.filter { !$0.checked }.count
        return Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(list.name).font(.headline)
                    Spacer()
                    Text("\(left) of \(total) left")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if onDeleteList != nil {
                        Button(role: .destructive) {
                            pendingListDelete = list
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("shop-delete-list-\(list.id)")
                        .accessibilityLabel("Delete \(list.name)")
                    }
                }
                if total > 0 {
                    ProgressView(value: Double(total - left), total: Double(total))
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func itemRow(listId: String, item: ShopItemSnapshot) -> some View {
        HStack(spacing: 12) {
            Button { onToggle?(listId, item.id) } label: {
                Image(systemName: item.checked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.checked ? .green : .secondary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("list-item-toggle")
            Button {
                onEditItem?(listId, item)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.body)
                            .strikethrough(item.checked)
                            .foregroundStyle(item.checked ? .secondary : .primary)
                        if !item.quantity.isEmpty {
                            Text(item.quantity)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !item.notes.isEmpty {
                            Text(item.notes)
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    if !item.aisle.isEmpty {
                        Text(displayAisleName(item.aisle))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
        }
        .accessibilityIdentifier("shop-item-row-\(item.id)")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if onDeleteItem != nil {
                Button(role: .destructive) {
                    pendingItemDelete = PendingItemDelete(listId: listId, itemId: item.id, name: item.name)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .accessibilityIdentifier("shop-delete-item-\(item.id)")
            }
        }
        .contextMenu {
            if onDeleteItem != nil {
                Button("Delete", role: .destructive) {
                    pendingItemDelete = PendingItemDelete(listId: listId, itemId: item.id, name: item.name)
                }
            }
        }
    }

    // MARK: Grouping (aisle-sorted via aisleSortKey)

    /// Section header: "SNACKS 1" style for aisles; recipe title for recipes.
    private func groupHeader(aisle: String, count: Int) -> String {
        if sort == .recipe {
            if aisle.isEmpty { return "No recipe (\(count))" }
            return "\(recipeNames[aisle] ?? "Recipe") \(count)"
        }
        return aisleGroupHeader(aisle: aisle, count: count)
    }

    private func matchesSearch(_ item: ShopItemSnapshot) -> Bool {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return true }
        return item.name.lowercased().contains(q)
            || item.notes.lowercased().contains(q)
    }

    private func filteredUnchecked(in list: ShoppingListSnapshot) -> [ShopItemSnapshot] {
        list.items.filter { item in
            guard !item.checked && matchesSearch(item) else { return false }
            switch filter {
            case .all, .toBuy: return true
            case .bought: return false
            }
        }
    }

    private func filteredChecked(in list: ShoppingListSnapshot) -> [ShopItemSnapshot] {
        list.items.filter { item in
            guard item.checked && matchesSearch(item) else { return false }
            switch filter {
            case .all, .bought: return true
            case .toBuy: return false
            }
        }
    }

    private func visibleAisles(in list: ShoppingListSnapshot) -> [String] {
        switch sort {
        case .aisle:
            return aisleGroupedNames(items: filteredUnchecked(in: list),
                                     aisleOf: { $0.aisle }, nameOf: { $0.name })
        case .recipe:
            // Sort By Recipe: group by recipe, ordered by recipe title
            // ("No recipe" for nil, "Recipe" fallback), stable by id.
            var seen: [String] = []
            for item in filteredUnchecked(in: list) {
                let key = item.recipeId ?? ""
                if !seen.contains(key) { seen.append(key) }
            }
            return seen.sorted {
                let lt = $0.isEmpty ? "No recipe" : (recipeNames[$0] ?? "Recipe")
                let rt = $1.isEmpty ? "No recipe" : (recipeNames[$1] ?? "Recipe")
                if lt != rt { return lt.localizedCaseInsensitiveCompare(rt) == .orderedAscending }
                return $0 < $1
            }
        }
    }

    private func visibleItems(in list: ShoppingListSnapshot, aisle: String) -> [ShopItemSnapshot] {
        switch sort {
        case .aisle:
            let key = normalizedAisleKey(aisle)
            return filteredUnchecked(in: list)
                .filter { normalizedAisleKey($0.aisle) == key }
                .sorted { $0.name.lowercased() < $1.name.lowercased() }
        case .recipe:
            return filteredUnchecked(in: list)
                .filter { ($0.recipeId ?? "") == aisle }
                .sorted { $0.name.lowercased() < $1.name.lowercased() }
        }
    }

    private func uncheckedAisles(in list: ShoppingListSnapshot) -> [String] {
        let items = list.items.filter { !$0.checked }
        return aisleGroupedNames(items: items, aisleOf: { $0.aisle }, nameOf: { $0.name })
    }

    private func uncheckedItems(in list: ShoppingListSnapshot, aisle: String) -> [ShopItemSnapshot] {
        let key = normalizedAisleKey(aisle)
        return list.items.filter { !$0.checked && normalizedAisleKey($0.aisle) == key }
            .sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    private func checkedItems(in list: ShoppingListSnapshot) -> [ShopItemSnapshot] {
        list.items.filter { $0.checked }
            .sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    private func checkedBinding(for listId: String) -> Binding<Bool> {
        Binding(
            get: { !collapsedChecked.contains(listId) },
            set: {
                if $0 { collapsedChecked.remove(listId) }
                else { collapsedChecked.insert(listId) }
            })
    }

    private func draftText(for listId: String) -> String { drafts[listId] ?? "" }

    private func draftBinding(for listId: String) -> Binding<String> {
        Binding(get: { drafts[listId] ?? "" }, set: { drafts[listId] = $0 })
    }

    private func submitDraft(for listId: String, name: String? = nil,
                             aisle: String? = nil, barcode: String? = nil) {
        let text = (name ?? draftText(for: listId)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        onAddItem?(listId, text, aisle, barcode)
        drafts[listId] = ""
        pickedMeta[listId] = nil
    }

    // Kept for callers that sort a flat item array (unchecked first, then aisle).
    func sortedItems(_ items: [ShopItemSnapshot]) -> [ShopItemSnapshot] {
        items.sorted {
            let kl = aisleSortKey(aisle: $0.aisle, name: $0.name)
            let kr = aisleSortKey(aisle: $1.aisle, name: $1.name)
            if $0.checked != $1.checked { return !$0.checked } // unchecked first
            if kl.0 != kr.0 { return kl.0 < kr.0 }
            if kl.1 != kr.1 { return kl.1 < kr.1 }
            return kl.2 < kr.2
        }
    }
}

// MARK: - Recipe -> list (scaled)

/// Adds one recipe's ingredients to a list, scaled to `targetServings`.
/// Pure helper so the sheet + tests share logic.
public func recipeLinesToList(inputs: [PlanGroceryInput]) -> [AggregatedItem] {
    aggregateWeekToList(inputs)
}

// MARK: - Pantry (locations + expiry + low-stock + barcode)

public struct PantryView: View {
    private let items: [PantrySnapshot]
    @State private var showScanner = false
    var onBarcode: ((String) -> Void)?
    var onEdit: ((PantrySnapshot) -> Void)?
    var onAdd: ((String, String?, String?) -> Void)?
    /// (pantryId) -> tombstone item (sync-safe delete). Nil hides the UI.
    var onDelete: ((String) -> Void)?
    var localSuggestNames: [String] = []
    @State private var draft = ""
    @State private var pickedName: String?
    @State private var pickedAisle: String?
    @State private var pickedBarcode: String?
    @State private var searchText = ""
    @State private var pendingPantryDelete: PantrySnapshot?

    public init(items: [PantrySnapshot], onBarcode: ((String) -> Void)? = nil,
                onDelete: ((String) -> Void)? = nil) {
        self.items = items; self.onBarcode = onBarcode
        self.onDelete = onDelete
    }

    public init(items: [PantrySnapshot],
                onBarcode: ((String) -> Void)?,
                onEdit: ((PantrySnapshot) -> Void)?,
                onAdd: ((String, String?, String?) -> Void)?,
                localSuggestNames: [String],
                onDelete: ((String) -> Void)? = nil) {
        self.items = items; self.onBarcode = onBarcode
        self.onEdit = onEdit; self.onAdd = onAdd
        self.localSuggestNames = localSuggestNames
        self.onDelete = onDelete
    }

    public var body: some View {
        List {
            if onAdd != nil {
                Section {
                    HStack {
                        SuggestField(text: $draft, placeholder: "Add pantry item",
                                     localCandidates: localSuggestNames,
                                     onPick: { name, aisle, barcode in
                            pickedName = name; pickedAisle = aisle; pickedBarcode = barcode
                        },
                                     onSubmit: { name, aisle, barcode in
                            submitDraft(name: name, aisle: aisle, barcode: barcode)
                        })
                        Button("Add") {
                            let d = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                            if let pn = pickedName, pn == d {
                                submitDraft(name: d, aisle: pickedAisle, barcode: pickedBarcode)
                            } else {
                                submitDraft()
                            }
                        }
                            .buttonStyle(.bordered)
                            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search pantry", text: $searchText)
                            .submitLabel(.search)
                    }
                }
            }
            // Scan lived in nav-bar chrome that section roots no longer show
            // (Pantry has no NavigationStack), so it lives in content now.
            Section {
                Button {
                    showScanner = true
                } label: {
                    Label("Scan barcode", systemImage: "barcode.viewfinder")
                }
                .accessibilityIdentifier("pantry-scan-button")
            }
            Section("Needs attention") {
                ForEach(flaggedItems) { item in
                    pantryRow(item)
                }
                if flaggedItems.isEmpty {
                    Text("Nothing expiring or low.").foregroundStyle(.secondary)
                }
            }
            ForEach(groupedAisles, id: \.self) { aisle in
                Section(aisleGroupHeader(aisle: aisle, count: groupedItems(aisle: aisle).count)) {
                    ForEach(groupedItems(aisle: aisle)) { item in
                        pantryRow(item)
                    }
                }
            }
        }
        .sheet(isPresented: $showScanner) {
            BarcodeScannerStub { code in onBarcode?(code) }
        }
        .confirmationDialog(
            pendingPantryDelete.map { "Delete \"\($0.name)\"?" } ?? "Delete this item?",
            isPresented: Binding(
                get: { pendingPantryDelete != nil },
                set: { if !$0 { pendingPantryDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let target = pendingPantryDelete {
                    onDelete?(target.id)
                }
                pendingPantryDelete = nil
            }
            .accessibilityIdentifier("shop-confirm-delete")
            Button("Cancel", role: .cancel) { pendingPantryDelete = nil }
        } message: {
            Text(pendingPantryDelete.map { "This removes \"\($0.name)\" from the pantry." } ?? "")
        }
    }

    private var searched: [PantrySnapshot] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return items }
        return items.filter {
            $0.name.lowercased().contains(q) || $0.notes.lowercased().contains(q)
        }
    }

    private var flaggedItems: [PantrySnapshot] {
        searched.filter {
            expiryStatus(expiresAt: $0.expiresAt) != .fresh
                && expiryStatus(expiresAt: $0.expiresAt) != .noDate
                || isLowStock(quantity: $0.quantity, threshold: $0.lowThreshold)
        }
    }

    private var groupedAisles: [String] {
        aisleGroupedNames(items: sortedRest, aisleOf: { $0.aisle }, nameOf: { $0.name })
    }

    private func groupedItems(aisle: String) -> [PantrySnapshot] {
        let key = normalizedAisleKey(aisle)
        return sortedRest.filter { normalizedAisleKey($0.aisle) == key }
    }

    private var sortedRest: [PantrySnapshot] {
        searched.sorted {
            let kl = aisleSortKey(aisle: $0.aisle, name: $0.name)
            let kr = aisleSortKey(aisle: $1.aisle, name: $1.name)
            if kl.0 != kr.0 { return kl.0 < kr.0 }
            if kl.1 != kr.1 { return kl.1 < kr.1 }
            return kl.2 < kr.2
        }
    }

    private func submitDraft(name: String? = nil, aisle: String? = nil,
                             barcode: String? = nil) {
        let t = (name ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        onAdd?(t, aisle, barcode)
        draft = ""
        pickedName = nil; pickedAisle = nil; pickedBarcode = nil
    }

    private func pantryRow(_ item: PantrySnapshot) -> some View {
        Button {
            onEdit?(item)
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(item.name).font(.headline)
                    HStack(spacing: 6) {
                        if !item.location.isEmpty {
                            Text(item.location).font(.caption).foregroundStyle(.secondary)
                        }
                        if !item.quantity.isEmpty {
                            Text(item.quantity).font(.caption).foregroundStyle(.secondary)
                        }
                        if let bought = item.boughtAt {
                            Text("Bought \(bought, style: .date)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !item.aisle.isEmpty {
                            Text(displayAisleName(item.aisle))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !item.notes.isEmpty {
                            Text(item.notes).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if !item.inStock {
                            Text("Out of stock").font(.caption.bold()).foregroundStyle(.orange)
                        }
                        if isLowStock(quantity: item.quantity, threshold: item.lowThreshold) {
                            Text("Low").font(.caption.bold()).foregroundStyle(.orange)
                        }
                        switch expiryStatus(expiresAt: item.expiresAt) {
                        case .expired:
                            Text("Expired").font(.caption.bold()).foregroundStyle(.red)
                        case .expiringSoon:
                            Text("Expiring soon").font(.caption.bold()).foregroundStyle(.orange)
                        case .fresh, .noDate:
                            EmptyView()
                        }
                    }
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pantry-item-row-\(item.id)")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if onDelete != nil {
                Button(role: .destructive) {
                    pendingPantryDelete = item
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .accessibilityIdentifier("pantry-delete-item-\(item.id)")
            }
        }
        .contextMenu {
            if onDelete != nil {
                Button("Delete", role: .destructive) {
                    pendingPantryDelete = item
                }
            }
        }
    }
}
