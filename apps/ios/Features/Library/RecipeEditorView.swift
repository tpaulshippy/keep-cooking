// Keep Cooking — Recipe editor (iOS lane, recipe-editor feature)
// apps/ios/Features/Library/RecipeEditorView.swift
//
// Dark-modal "Edit Recipe" sheet matching the Paprika-style reference:
// top-left red X (discard draft), top-right blue checkmark (save),
// collapsible DisclosureGroup sections (Info expanded by default), card
// rows bound to a draft copy. Save writes back through the same store/sync
// path the detail view uses (mutate + updatedAt bump + context.save());
// Cancel discards the draft. Difficulty, notes, and nutritionText live on
// the synced Recipe model (envelope keys, LWW) — never local-only.
// Cookbook is display-only (membership read from Cookbook models).
// Times map to prepMinutes/cookMinutes; Total is stored when edited,
// otherwise preserved/derived.

import SwiftUI
import SwiftData
import UIKit
import PhotosUI

/// Difficulty options. The selection is stored on the synced Recipe model
/// (`difficulty`, nil = unspecified) — never local-only.
public enum RecipeDifficulty: String, CaseIterable, Hashable {
    case unspecified = "Unspecified"
    case easy = "Easy"
    case medium = "Medium"
    case hard = "Hard"

    /// Stored model value → picker selection (unknown strings are unspecified).
    static func fromStored(_ raw: String?) -> RecipeDifficulty {
        RecipeDifficulty(rawValue: raw ?? "") ?? .unspecified
    }
}

public struct RecipeEditorView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var cookbooks: [Cookbook]

    private let recipe: Recipe

    @State private var infoExpanded = true
    @State private var timesExpanded = true
    @State private var descriptionExpanded = true
    @State private var ingredientsExpanded = true
    @State private var directionsExpanded = true
    @State private var notesExpanded = false
    @State private var nutritionExpanded = false

    @State private var title: String
    @State private var rating: Double?
    @State private var servingsText: String
    @State private var servingsValue: Double
    @State private var sourceUrl: String
    @State private var difficulty: RecipeDifficulty
    @State private var categoriesText: String
    @State private var photoUrlText: String
    /// Local photo draft: data URLs produced by RecipePhoto.process for a
    /// freshly picked/camera image. Prefer these over the URL field and
    /// the stored model values for preview + save.
    @State private var draftPhotoOriginal: String?
    @State private var draftPhotoLarge: String?
    @State private var draftPhotoThumb: String?
    /// True once the user taps Remove: preview clears, count drops to the
    /// URL field value, and save() Nils all three photo fields.
    @State private var photoRemoved = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showPhotoSheet = false
    @State private var showLibrary = false
    @State private var photoLoading = false
    @State private var photoError: String?

    @State private var prepText: String
    @State private var cookText: String
    @State private var descriptionText: String
    @State private var ingredientsText: String
    @State private var directionsText: String
    @State private var notesText: String
    @State private var nutritionText: String
    @State private var nutritionShowsTable = false

    /// Original prep/cook: a foreign explicit total is preserved until the
    /// user edits times, at which point the stored total is recomputed.
    private let originalPrepMinutes: Int?
    private let originalCookMinutes: Int?

    /// Original serialized lines, used to match edited lines back to their
    /// model objects so untouched rows round-trip with zero data loss.
    private let originalIngredientLines: [String]
    private let originalStepTexts: [String]

    public init(recipe: Recipe) {
        self.recipe = recipe
        _title = State(initialValue: recipe.title)
        _rating = State(initialValue: recipe.rating)
        _servingsValue = State(initialValue: recipe.servings)
        _servingsText = State(initialValue: Self.servingsString(recipe.servings))
        _sourceUrl = State(initialValue: recipe.sourceUrl)
        _difficulty = State(initialValue: RecipeDifficulty.fromStored(recipe.difficulty))
        _categoriesText = State(initialValue: recipe.categories.joined(separator: ", "))
        _photoUrlText = State(initialValue: recipe.photoThumb ?? recipe.photoOriginal ?? "")
        _prepText = State(initialValue: recipe.prepMinutes.map(String.init) ?? "")
        _cookText = State(initialValue: recipe.cookMinutes.map(String.init) ?? "")
        _descriptionText = State(initialValue: recipe.recipeDescription)
        let ings = recipe.ingredients.sorted { $0.position < $1.position }
        let ingLines = ings.map(Self.ingredientLine(for:))
        _ingredientsText = State(initialValue: ingLines.joined(separator: "\n"))
        let steps = recipe.steps.sorted { $0.position < $1.position }.map { $0.text }
        _directionsText = State(initialValue: steps.joined(separator: "\n\n"))
        _notesText = State(initialValue: recipe.notes ?? "")
        _nutritionText = State(initialValue: recipe.nutritionText ?? "")
        self.originalPrepMinutes = recipe.prepMinutes
        self.originalCookMinutes = recipe.cookMinutes
        self.originalIngredientLines = ingLines
        self.originalStepTexts = steps
    }

    // MARK: - Line serialization (lossless for untouched rows)

    /// One line per ingredient. Prefers the stored display string, but seeds
    /// carry quantity-only displays ("3 tbsp") alongside the food name
    /// ("white miso") — combine those so the name survives the round-trip.
    /// Header-style rows (e.g. "Pumpkin Filling:") pass through verbatim.
    static func ingredientLine(for ing: Ingredient) -> String {
        let display = ing.display.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = ing.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if display.isEmpty { return name }
        if name.isEmpty { return display }
        if display.localizedCaseInsensitiveContains(name)
            || name.localizedCaseInsensitiveContains(display) { return display }
        return "\(display) \(name)"
    }

    private static func servingsString(_ v: Double) -> String {
        v.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(v)) : String(v)
    }

    static func formatMinutes(_ m: Int?) -> String {
        guard let m, m > 0 else { return "" }
        if m < 60 { return "\(m) min" }
        let h = m / 60, r = m % 60
        return r == 0 ? "\(h) hr" : "\(h) hr \(r) min"
    }

    // MARK: - Derived display values

    /// Renderable photos only: absolute http(s) URLs plus inline data URLs
    /// (locally picked photos). Relative R2 keys have no public-URL
    /// resolver yet and render as placeholders.
    /// Matches the detail view's photoURL(forKey:) behavior.
    private var photoCount: Int {
        // Single user photo: 0 or 1 (picked draft, URL field, or stored
        // value — never per-variant).
        hasPhoto ? 1 : 0
    }

    /// Shared renderability check (http/https/data-image). Kept static so
    /// previews and row logic agree.
    static func isRenderablePhotoKey(_ raw: String) -> Bool {
        RecipePhoto.isRenderable(raw)
    }

    private var sourceDomain: String {
        let raw = sourceUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return recipe.source.isEmpty ? "Source" : recipe.source }
        if let url = URL(string: raw), let host = url.host, !host.isEmpty { return host }
        if let url = URL(string: "https://\(raw)"), let host = url.host, !host.isEmpty { return host }
        return recipe.source.isEmpty ? "Source" : recipe.source
    }

    private var prepMinutes: Int? {
        Int(prepText.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil }
    }

    private var cookMinutes: Int? {
        Int(cookText.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil }
    }

    private var derivedTotalMinutes: Int? {
        let p = prepMinutes ?? 0, c = cookMinutes ?? 0
        let total = p + c
        return total > 0 ? total : nil
    }

    /// True once the user edits prep/cook. A stored foreign total is shown
    /// until then; afterwards the stored total is recomputed from the edits.
    private var timesEdited: Bool {
        prepMinutes != originalPrepMinutes || cookMinutes != originalCookMinutes
    }

    private var shownTotalMinutes: Int? {
        timesEdited ? derivedTotalMinutes : (recipe.totalMinutes ?? derivedTotalMinutes)
    }

    /// Display-only: first live cookbook containing this recipe, else
    /// placeholder. Tombstoned cookbooks never surface here.
    private var cookbookName: String {
        cookbooks.first { !$0.tombstoned && $0.recipeIds.contains(recipe.id) }?.name ?? "My Cookbook"
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Body

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        section(icon: nil, title: "Info", isExpanded: $infoExpanded, id: "info") {
                            infoCard
                        }
                        section(icon: "timer", title: "Times", isExpanded: $timesExpanded, id: "times") {
                            timesCard
                        }
                        section(icon: "text.quote", title: "Description", isExpanded: $descriptionExpanded, id: "description") {
                            textCard(text: $descriptionText, id: "recipe-editor-description", minHeight: 140)
                        }
                        section(icon: "list.bullet", title: "Ingredients", isExpanded: $ingredientsExpanded, id: "ingredients") {
                            textCard(text: $ingredientsText, id: "recipe-editor-ingredients-text", minHeight: 220, font: .body)
                        }
                        section(icon: "list.number", title: "Directions", isExpanded: $directionsExpanded, id: "directions") {
                            textCard(text: $directionsText, id: "recipe-editor-directions-text", minHeight: 220)
                        }
                        section(icon: "note.text", title: "Notes", isExpanded: $notesExpanded, id: "notes") {
                            textCard(text: $notesText, id: "recipe-editor-notes-text", minHeight: 120)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            DisclosureGroup(isExpanded: $nutritionExpanded) {
                                nutritionCard
                            } label: {
                                sectionLabel(icon: "chart.pie", title: "Nutrition")
                                    .accessibilityIdentifier("recipe-editor-section-nutrition")
                            }
                            .tint(.secondary)
                        }
                        .padding(.horizontal)
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
            }
            .background(Color(.systemBackground))
            .toolbar(.hidden, for: .navigationBar)
        }
        .accessibilityIdentifier("recipe-editor")
    }

    // MARK: - Header (custom, Android-parity: neutral cancel circle,
    // muted-blue save circle; no toolbar chrome so no clipping or halo)

    private var header: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color(red: 0xE5 / 255, green: 0x73 / 255, blue: 0x73 / 255))
                    .frame(width: 48, height: 48)
                    .background(Color(.secondarySystemFill))
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .stroke(Color.primary.opacity(0.16), lineWidth: 0.75)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("recipe-editor-cancel")
            .accessibilityLabel("Discard changes")
            Text("Edit Recipe")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("recipe-editor-title")
                .frame(maxWidth: .infinity)
            Button {
                save()
            } label: {
                Image(systemName: "checkmark")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Color(red: 0x5B / 255, green: 0x9B / 255, blue: 0xD5 / 255))
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .stroke(Color.white.opacity(0.35), lineWidth: 1)
                    )
                    .opacity(canSave && !photoLoading ? 1 : 0.4)
            }
            .buttonStyle(.plain)
            .disabled(!canSave || photoLoading)
            .accessibilityIdentifier("recipe-editor-save")
            .accessibilityLabel("Save changes")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    // MARK: - Section scaffolding (dark card style)

    private func section<Content: View>(
        icon: String?, title: String, isExpanded: Binding<Bool>, id: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            DisclosureGroup(isExpanded: isExpanded) {
                content()
            } label: {
                sectionLabel(icon: icon, title: title)
                    .accessibilityIdentifier("recipe-editor-section-\(id)")
            }
            .tint(.secondary)
        }
        .padding(.horizontal)
    }

    private func sectionLabel(icon: String?, title: String) -> some View {
        HStack(spacing: 12) {
            if let icon {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 28)
            }
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minHeight: 44, alignment: .leading)
        }
    }

    private var cardStyle: some View {
        RoundedRectangle(cornerRadius: 20)
            .fill(Color(.secondarySystemBackground))
    }

    private func textCard(text: Binding<String>, id: String, minHeight: CGFloat, font: Font = .body) -> some View {
        TextEditor(text: text)
            .font(font)
            .scrollContentBackground(.hidden)
            .frame(minHeight: minHeight)
            .padding(12)
            .background(cardStyle)
            .accessibilityIdentifier(id)
    }

    // MARK: - Info card

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Recipe title", text: $title)
                .font(.title3.weight(.semibold))
                .padding(.vertical, 14)
                .accessibilityIdentifier("recipe-editor-title")
            Divider()
            photosRow
            Divider()
            ratingRow
            Divider()
            servingsRow
            Divider()
            sourceRow
            Divider()
            difficultyRow
            Divider()
            categoriesRow
            Divider()
            cookbookRow
        }
        .padding(.horizontal, 16)
        .background(cardStyle)
    }

    private var photosRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Photos")
                        .font(.body)
                    Text(photoCount == 1 ? "1 photo" : "\(photoCount) photos")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("recipe-editor-photo-count")
                }
                Spacer()
                photoThumb
            }
            .padding(.vertical, 12)
            HStack(spacing: 8) {
                if hasPhoto {
                    Button {
                        showPhotoSheet = true
                    } label: {
                        Label("Change", systemImage: "photo")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("recipe-editor-change")
                    Button(role: .destructive) {
                        removePhoto()
                    } label: {
                        Label("Remove", systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("recipe-editor-remove")
                } else {
                    Button {
                        showPhotoSheet = true
                    } label: {
                        Label("Add photo", systemImage: "photo")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("recipe-editor-add")
                }
            }
            .disabled(photoLoading)
            Text("Stays on this device and syncs to your household only.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if photoLoading {
                ProgressView("Loading photo…")
                    .font(.caption)
            }
            if let photoError {
                Text(photoError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("recipe-editor-status")
            }
            TextField("Photo URL (optional)", text: $photoUrlText)
                .font(.caption)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
#if os(iOS)
                .keyboardType(.URL)
#endif
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("recipe-editor-photo-url")
        }
        .photosPicker(isPresented: $showLibrary, selection: $pickerItem, matching: .images)
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            photoError = nil
            photoLoading = true
            Task { await loadPickedPhoto(item) }
        }
        .sheet(isPresented: $showPhotoSheet) {
            photoChoiceSheet
        }
        .sheet(isPresented: $showCamera) {
            RecipeCameraPicker { image in
                photoError = nil
                photoLoading = true
                // Same 12MB source guard as the library path: estimate
                // source bytes from a max-quality JPEG encode and reject
                // before processing (the camera gives a decoded UIImage,
                // so there are no raw transfer bytes to check).
                if let src = image.jpegData(compressionQuality: 1.0),
                   !RecipePhoto.sourceBytesOK(src) {
                    photoError = "Photo too large (over 12 MB.)"
                    photoLoading = false
                    return
                }
                applyPickedImage(image)
            }
        }
    }

    /// "Add photo" choice sheet: Take photo / Choose from library / Cancel.
    private var photoChoiceSheet: some View {
        VStack(spacing: 12) {
            Text("Add photo")
                .font(.headline)
#if os(iOS)
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button {
                    showPhotoSheet = false
                    showCamera = true
                } label: {
                    Label("Take photo", systemImage: "camera")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("recipe-editor-take")
            }
#endif
            Button {
                showPhotoSheet = false
                showLibrary = true
            } label: {
                Label("Choose from library", systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("recipe-editor-library")
            Button("Cancel", role: .cancel) {
                showPhotoSheet = false
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .padding()
        .presentationDetents([.medium])
        .accessibilityIdentifier("recipe-editor-sheet")
    }

    /// Any renderable photo in the current draft (picked data URL first,
    /// then the URL field, then the stored model values).
    private var hasPhoto: Bool {
        if photoRemoved { return Self.isRenderablePhotoKey(photoUrlText) }
        if draftPhotoThumb != nil || draftPhotoLarge != nil || draftPhotoOriginal != nil {
            return true
        }
        if Self.isRenderablePhotoKey(photoUrlText) { return true }
        if !photoRemoved {
            if Self.isRenderablePhotoKey(recipe.photoThumb ?? "") { return true }
            if Self.isRenderablePhotoKey(recipe.photoOriginal ?? "") { return true }
        }
        return false
    }

    /// Best preview key: draft data URL > URL field > stored model.
    private var previewKey: String? {
        if let d = draftPhotoThumb?.trimmingCharacters(in: .whitespacesAndNewlines),
           !d.isEmpty { return d }
        if let d = draftPhotoLarge?.trimmingCharacters(in: .whitespacesAndNewlines),
           !d.isEmpty { return d }
        if let d = draftPhotoOriginal?.trimmingCharacters(in: .whitespacesAndNewlines),
           !d.isEmpty { return d }
        let url = photoUrlText.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only a renderable URL wins: a non-renderable field (e.g. a raw
        // R2 key seeded from the stored thumb) falls through so a
        // renderable stored original still previews.
        if !url.isEmpty, Self.isRenderablePhotoKey(url) { return url }
        if !photoRemoved {
            if let s = recipe.photoThumb?.trimmingCharacters(in: .whitespacesAndNewlines),
               !s.isEmpty { return s }
            if let s = recipe.photoOriginal?.trimmingCharacters(in: .whitespacesAndNewlines),
               !s.isEmpty { return s }
        }
        return nil
    }

    @MainActor
    private func loadPickedPhoto(_ item: PhotosPickerItem) async {
        defer { photoLoading = false; pickerItem = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                photoError = "Couldn't use that photo. Try a JPG or PNG under 12 MB."
                return
            }
            guard RecipePhoto.sourceBytesOK(data) else {
                photoError = "Photo too large (over 12 MB)."
                return
            }
            guard let image = UIImage(data: data) else {
                photoError = "Couldn't use that photo. Try a JPG or PNG under 12 MB."
                return
            }
            applyPickedImage(image)
        } catch {
            photoError = "Couldn't use that photo. Try a JPG or PNG under 12 MB."
        }
    }

    private func applyPickedImage(_ image: UIImage) {
        defer { photoLoading = false }
        guard let out = RecipePhoto.process(image) else {
            photoError = "Couldn't use that photo. Try a JPG or PNG under 12 MB."
            return
        }
        photoError = nil
        photoRemoved = false
        pickerItem = nil
        draftPhotoOriginal = out.original
        draftPhotoLarge = out.large
        draftPhotoThumb = out.thumb
    }

    private func removePhoto() {
        draftPhotoOriginal = nil
        draftPhotoLarge = nil
        draftPhotoThumb = nil
        pickerItem = nil
        photoRemoved = true
        photoUrlText = ""
    }

    @ViewBuilder
    private var photoThumb: some View {
        if let key = previewKey, RecipePhoto.isDataURL(key),
           let ui = RecipePhoto.image(fromStored: key) {
            Image(uiImage: ui)
                .resizable()
                .scaledToFill()
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .accessibilityLabel("Recipe photo")
                .accessibilityIdentifier("recipe-editor-photo-thumb")
        } else if let key = previewKey,
                  let url = URL(string: key),
                  let scheme = url.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https") {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let img):
                    img.resizable().scaledToFill()
                default:
                    Image(systemName: "photo")
                        .resizable().scaledToFit().padding(20)
                        .foregroundStyle(.secondary)
                        .background(Color(.tertiarySystemFill))
                }
            }
            .frame(width: 96, height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .accessibilityIdentifier("recipe-editor-photo-thumb")
        } else {
            RoundedRectangle(cornerRadius: 16)
                .fill(Color(.tertiarySystemFill))
                .frame(width: 96, height: 96)
                .overlay {
                    Image(systemName: "photo")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("recipe-editor-photo-thumb")
        }
    }

    private var ratingRow: some View {
        HStack {
            Text("Rating")
                .font(.body)
            Spacer()
            HStack(spacing: 2) {
                ForEach(1...5, id: \.self) { star in
                    let filled = Double(star) <= (rating ?? 0)
                    Button {
                        if rating == Double(star) { rating = nil }
                        else { rating = Double(star) }
                    } label: {
                        Image(systemName: filled ? "star.fill" : "star")
                            .font(.title3)
                            .foregroundStyle(filled ? .yellow : Color(.tertiaryLabel))
                            .frame(width: 40, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rate \(star) star\(star == 1 ? "" : "s")")
                }
            }
            .accessibilityIdentifier("recipe-editor-rating")
        }
        .padding(.vertical, 6)
    }

    private var servingsRow: some View {
        HStack {
            Text("Servings")
                .font(.body)
            Spacer()
            TextField("4", text: $servingsText)
                .multilineTextAlignment(.trailing)
                .font(.body)
#if os(iOS)
                .keyboardType(.decimalPad)
#endif
                .frame(width: 64)
                .accessibilityIdentifier("recipe-editor-servings-field")
                .onChange(of: servingsText) {
                    let cleaned = servingsText.trimmingCharacters(in: .whitespaces)
                    // Shared editor range 0.25–100: never alter other values.
                    if let v = Double(cleaned), v >= 0.25, v <= 100 {
                        servingsValue = v
                    }
                }
            Stepper("", value: $servingsValue, in: 0.25...100, step: 1)
                .labelsHidden()
                .accessibilityLabel("Servings")
                .accessibilityIdentifier("recipe-editor-servings-stepper")
                .onChange(of: servingsValue) {
                    servingsText = Self.servingsString(servingsValue)
                }
        }
        .padding(.vertical, 10)
    }

    private var sourceRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(sourceDomain)
                    .font(.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                if let url = URL(string: sourceUrl), url.scheme != nil {
                    Link(destination: url) {
                        Image(systemName: "link")
                            .font(.body)
                            .foregroundStyle(Brand.accent)
                            .frame(width: 40, height: 44)
                    }
                } else {
                    Image(systemName: "link")
                        .font(.body)
                        .foregroundStyle(.secondary.opacity(0.5))
                        .frame(width: 40, height: 44)
                }
            }
            TextField("https://example.com/recipe", text: $sourceUrl)
                .font(.caption)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
#if os(iOS)
                .keyboardType(.URL)
#endif
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("recipe-editor-source-url")
        }
        .padding(.vertical, 10)
    }

    private var difficultyRow: some View {
        HStack {
            Text("Difficulty")
                .font(.body)
            Spacer()
            Picker("Difficulty", selection: $difficulty) {
                ForEach(RecipeDifficulty.allCases, id: \.self) { d in
                    Text(d.rawValue).tag(d)
                }
            }
            .pickerStyle(.menu)
            .tint(Brand.accent)
            .accessibilityIdentifier("recipe-editor-difficulty")
        }
        .padding(.vertical, 10)
    }

    private var categoriesRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "list.bullet.circle")
                .foregroundStyle(.red)
                .font(.body)
            Text("Categories")
                .font(.body)
            Spacer()
            TextField("Uncategorized", text: $categoriesText)
                .multilineTextAlignment(.trailing)
                .font(.body)
                .foregroundStyle(categoriesText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .secondary : .primary)
                .accessibilityIdentifier("recipe-editor-categories")
        }
        .padding(.vertical, 14)
    }

    /// Display-only: no cookbook field exists on the model, so this row
    /// surfaces the containing cookbook's name (or the placeholder).
    private var cookbookRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "book")
                .foregroundStyle(.red)
                .font(.body)
            Text("Cookbook")
                .font(.body)
            Spacer()
            Text(cookbookName)
                .font(.body)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 14)
        .accessibilityIdentifier("recipe-editor-cookbook")
        .accessibilityLabel("Cookbook: \(cookbookName)")
    }

    // MARK: - Times card

    private var timesCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            timeRow(
                icon: "fork.knife", title: "Prep Time",
                text: $prepText, id: "recipe-editor-prep-time"
            )
            Divider()
            timeRow(
                icon: "flame", title: "Cook Time",
                text: $cookText, id: "recipe-editor-cook-time"
            )
            Divider()
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(.red)
                    .font(.body)
                Text("Total Time")
                    .font(.body)
                Spacer()
                Text(Self.formatMinutes(shownTotalMinutes))
                    .font(.body)
                Image(systemName: "clock")
                    .font(.body)
                    .foregroundStyle(Brand.accent)
                    .frame(width: 40, height: 44)
            }
            .padding(.vertical, 10)
            .accessibilityIdentifier("recipe-editor-total-time")
            .accessibilityLabel("Total time: \(Self.formatMinutes(shownTotalMinutes).isEmpty ? "not set" : Self.formatMinutes(shownTotalMinutes))")
        }
        .padding(.horizontal, 16)
        .background(cardStyle)
    }

    private func timeRow(icon: String, title: String, text: Binding<String>, id: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(.red)
                .font(.body)
            Text(title)
                .font(.body)
            Spacer()
            TextField("", text: text, prompt: Text("").foregroundStyle(.secondary))
                .multilineTextAlignment(.trailing)
                .font(.body)
#if os(iOS)
                .keyboardType(.numberPad)
#endif
                .frame(width: 80)
                .accessibilityIdentifier("\(id)-field")
            Text("min")
                .font(.body)
                .foregroundStyle(.secondary)
            Image(systemName: "clock")
                .font(.body)
                .foregroundStyle(Brand.accent)
                .frame(width: 40, height: 44)
        }
        .padding(.vertical, 10)
        .accessibilityIdentifier(id)
    }

    // MARK: - Nutrition card

    private var nutritionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Nutrition view", selection: $nutritionShowsTable) {
                Text("Text").tag(false)
                Text("Table").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("recipe-editor-nutrition-mode")
            if nutritionShowsTable {
                nutritionTable
            } else {
                TextEditor(text: $nutritionText)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 120)
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 16)
                            .fill(Color(.tertiarySystemFill)))
                    .accessibilityIdentifier("recipe-editor-nutrition-text")
                Button("Extract to Table") {
                    nutritionShowsTable = true
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("recipe-editor-nutrition-extract")
            }
        }
        .padding(16)
        .background(cardStyle)
    }

    /// Placeholder structured view parsed from the text (source of truth
    /// stays the text, which round-trips verbatim via UserDefaults).
    private var nutritionTable: some View {
        let rows = Self.nutritionRows(from: nutritionText)
        return VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty {
                Text("No structured nutrition yet — add lines like \"Calories 250\" in Text view, then extract here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("recipe-editor-nutrition-table-empty")
            } else {
                ForEach(rows.indices, id: \.self) { i in
                    HStack {
                        Text(rows[i].label)
                            .font(.body)
                        Spacer()
                        Text(rows[i].value)
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                    if i < rows.count - 1 { Divider() }
                }
            }
            Text("Table is a preview — the text is the source of truth.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 8)
        }
        .accessibilityIdentifier("recipe-editor-nutrition-table")
    }

    static func nutritionRows(from text: String) -> [(label: String, value: String)] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { line in
                if let colon = line.firstIndex(of: ":") {
                    let label = line[..<colon].trimmingCharacters(in: .whitespaces)
                    let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    return (label.isEmpty ? line : label, value)
                }
                // Trailing-token split: "Calories 250" → ("Calories", "250").
                let parts = line.split(separator: " ")
                if parts.count >= 2 {
                    return (parts.dropLast().joined(separator: " "), String(parts.last!))
                }
                return (line, "")
            }
    }

    // MARK: - Save (same store/sync path as detail)

    /// Blank-line split for directions: each blank-line-separated paragraph
    /// is one step (internal single newlines preserved), so untouched text
    /// round-trips exactly.
    static func splitDirections(_ text: String) -> [String] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        // Split on blank lines (whitespace-only lines count as blank).
        let lines = normalized.components(separatedBy: "\n")
        var chunks: [[String]] = [[]]
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                chunks.append([])
            } else {
                chunks[chunks.count - 1].append(line)
            }
        }
        return chunks.map { $0.joined(separator: "\n") }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func save() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        recipe.title = trimmed
        recipe.rating = rating
        // Shared editor range 0.25–100: only clamp values outside it so
        // valid foreign servings (e.g. 0.5, 120→clamped) survive untouched.
        let servings = Double(servingsText.trimmingCharacters(in: .whitespaces)) ?? servingsValue
        recipe.servings = min(max(servings, 0.25), 100)
        let urlRaw = sourceUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        recipe.sourceUrl = urlRaw
        if !urlRaw.isEmpty {
            // Derive the display name from the new URL …
            if let url = URL(string: urlRaw), let host = url.host, !host.isEmpty {
                recipe.source = host
            } else if let url = URL(string: "https://\(urlRaw)"), let host = url.host {
                recipe.source = host
            } else {
                recipe.source = urlRaw
            }
            // … but a blank URL preserves the existing source name: the
            // editor offers no source-name control, so clearing the field
            // must not erase it.
        }
        let cats = categoriesText.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        recipe.categories = cats
        // Photo: a picked/camera draft wins (all three fields as data
        // URLs so the existing photoKeys envelope carries them with zero
        // API change). Remove Nils all three. Otherwise the URL field
        // drives the thumb (clearing it removes all three); untouched
        // stored originals survive so a title-only edit never drops them.
        // A renderable URL typed after Remove is a replacement, not a
        // removal: only keep the removal when the URL field is empty or
        // non-renderable, so preview and save agree.
        let photoRawForRemoval = photoUrlText.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveRemoved = photoRemoved && !Self.isRenderablePhotoKey(photoRawForRemoval)
        if effectiveRemoved {
            recipe.photoThumb = nil
            recipe.photoOriginal = nil
            recipe.photoLarge1024 = nil
        } else if draftPhotoThumb != nil || draftPhotoLarge != nil || draftPhotoOriginal != nil {
            recipe.photoThumb = draftPhotoThumb
            recipe.photoLarge1024 = draftPhotoLarge
            recipe.photoOriginal = draftPhotoOriginal
        } else {
            let photoRaw = photoUrlText.trimmingCharacters(in: .whitespacesAndNewlines)
            if photoRaw.isEmpty {
                recipe.photoThumb = nil
                recipe.photoOriginal = nil
                recipe.photoLarge1024 = nil
            } else {
                recipe.photoThumb = photoRaw
            }
        }
        // Editor metadata lives on the synced model (envelope keys), so it
        // survives cross-device sync. Verbatim text (even "") is stored so a
        // deliberate clear propagates; nil means never set.
        recipe.difficulty = (difficulty == .unspecified) ? nil : difficulty.rawValue
        recipe.notes = notesText
        recipe.nutritionText = nutritionText

        // Times map straight onto the model. A stored foreign total is kept
        // until prep/cook are edited, then recomputed from the new values.
        recipe.prepMinutes = prepMinutes
        recipe.cookMinutes = cookMinutes
        if timesEdited {
            recipe.totalMinutes = derivedTotalMinutes
        }

        // Description maps straight onto the model.
        recipe.recipeDescription = descriptionText

        // Ingredients: exact-text matches reuse their model objects (zero
        // loss, incl. group headers). Remaining edited lines pair in order
        // with remaining originals — preserving id — and are re-parsed for
        // structured quantity/unit so rows keep scaling after an edit.
        // Truly new lines become fresh rows; removed originals are deleted.
        let newIngLines = ingredientsText.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let existingIngs = recipe.ingredients.sorted { $0.position < $1.position }
        var unmatched: [String: [Ingredient]] = [:]
        for (line, ing) in zip(originalIngredientLines, existingIngs) {
            unmatched[line, default: []].append(ing)
        }
        let consumedIDs = NSMutableSet()
        var orderedIngs: [Ingredient?] = Array(repeating: nil, count: newIngLines.count)
        for (i, line) in newIngLines.enumerated() {
            if var queue = unmatched[line], !queue.isEmpty {
                let ing = queue.removeFirst()
                unmatched[line] = queue
                consumedIDs.add(ing.id)
                orderedIngs[i] = ing
            }
        }
        let leftoverIngs = existingIngs.filter { !consumedIDs.contains($0.id) }
        var li = 0
        for (i, line) in newIngLines.enumerated() where orderedIngs[i] == nil {
            if li < leftoverIngs.count {
                let ing = leftoverIngs[li]
                li += 1
                let parsed = IngredientParser.parse(line)
                ing.name = parsed.name
                ing.quantity = parsed.quantity
                ing.unit = parsed.unit
                ing.display = line
                ing.updatedAt = Date()
                orderedIngs[i] = ing
            } else {
                let parsed = IngredientParser.parse(line)
                let ing = Ingredient(recipeId: recipe.id, name: parsed.name,
                    quantity: parsed.quantity, unit: parsed.unit, display: line,
                    position: 0, updatedAt: Date(), deviceId: recipe.deviceId)
                ing.recipe = recipe
                context.insert(ing)
                orderedIngs[i] = ing
            }
        }
        for ing in leftoverIngs.dropFirst(li) { context.delete(ing) }
        for (i, ing) in orderedIngs.enumerated() { ing?.position = i }

        // Directions: same two-pass strategy. Positional pairing preserves
        // each step's id AND timers when its text is edited; untouched steps
        // reuse their objects verbatim.
        let newStepTexts = Self.splitDirections(directionsText)
        let existingSteps = recipe.steps.sorted { $0.position < $1.position }
        var unmatchedSteps: [String: [Step]] = [:]
        for (text, step) in zip(originalStepTexts, existingSteps) {
            unmatchedSteps[text, default: []].append(step)
        }
        let consumedStepIDs = NSMutableSet()
        var orderedSteps: [Step?] = Array(repeating: nil, count: newStepTexts.count)
        for (i, text) in newStepTexts.enumerated() {
            if var queue = unmatchedSteps[text], !queue.isEmpty {
                let step = queue.removeFirst()
                unmatchedSteps[text] = queue
                consumedStepIDs.add(step.id)
                orderedSteps[i] = step
            }
        }
        let leftoverSteps = existingSteps.filter { !consumedStepIDs.contains($0.id) }
        var si = 0
        for (i, text) in newStepTexts.enumerated() where orderedSteps[i] == nil {
            if si < leftoverSteps.count {
                let step = leftoverSteps[si]
                si += 1
                step.text = text
                step.updatedAt = Date()
                orderedSteps[i] = step
            } else {
                let step = Step(recipeId: recipe.id, position: 0, text: text,
                    updatedAt: Date(), deviceId: recipe.deviceId)
                step.recipe = recipe
                context.insert(step)
                orderedSteps[i] = step
            }
        }
        for step in leftoverSteps.dropFirst(si) { context.delete(step) }
        for (i, step) in orderedSteps.enumerated() { step?.position = i }

        // Last-write-wins sync: bump updatedAt so this edit beats remotes.
        recipe.updatedAt = Date()
        try? context.save()
        dismiss()
    }
}

// MARK: - Recipe photo pipeline (editor-local; sync-neutral)
//
// Pick from library (PhotosPicker) or camera (UIImagePickerController),
// downscale locally, and persist as data URLs (data:image/jpeg;base64,…)
// in the existing photoOriginal / photoLarge1024 / photoThumb string
// fields so the sync envelope (photoKeys) carries them with zero API
// change. Sizes: large = 1024 longest edge JPEG q80, thumb = 256
// square-crop JPEG q70. UIGraphicsImageRenderer re-encode strips EXIF.
// 12MB guard rejects oversized sources before decode.

/// Namespace for the editor photo pipeline. Pure helpers except the
/// UIImage render steps.
enum RecipePhoto {
    /// Hard cap on source bytes accepted (12MB guard).
    static let maxSourceBytes = 12 * 1024 * 1024

    /// True for values the UI can render: absolute http(s) URLs (remote)
    /// or inline data URLs (locally picked photos).
    static func isRenderable(_ raw: String?) -> Bool {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !s.isEmpty else { return false }
        if s.hasPrefix("data:image/") { return true }
        guard let u = URL(string: s),
              let scheme = u.scheme?.lowercased()
        else { return false }
        // Non-image data URLs (data:text/..., data:application/...) are
        // not renderable: the preview only decodes data:image/.
        return scheme == "http" || scheme == "https"
    }

    /// True for inline data URLs produced by this pipeline.
    static func isDataURL(_ raw: String?) -> Bool {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !s.isEmpty else { return false }
        return s.hasPrefix("data:image/")
    }

    /// Decode an inline data URL to a UIImage. Returns nil for http(s)
    /// URLs, R2 keys, garbage, or undecodable base64.
    static func image(fromStored stored: String?) -> UIImage? {
        guard let s = stored?.trimmingCharacters(in: .whitespacesAndNewlines),
              !s.isEmpty, s.hasPrefix("data:image/") else { return nil }
        guard let comma = s.firstIndex(of: ",") else { return nil }
        let b64 = String(s[s.index(after: comma)...])
        guard !b64.isEmpty, let data = Data(base64Encoded: b64),
              !data.isEmpty else { return nil }
        return UIImage(data: data)
    }

    static func dataURL(jpegData: Data) -> String {
        "data:image/jpeg;base64,\(jpegData.base64EncodedString())"
    }

    /// Downscale to `longEdge` longest-edge JPEG (aspect-fit). Re-encode
    /// via UIGraphicsImageRenderer strips EXIF orientation artifacts.
    static func resizedJPEG(_ image: UIImage, longEdge: CGFloat, quality: CGFloat) -> Data? {
        let w = image.size.width, h = image.size.height
        guard w > 0, h > 0 else { return nil }
        let scale = longEdge / max(w, h)
        let target: CGSize
        if scale >= 1 {
            target = CGSize(width: w, height: h)
        } else {
            target = CGSize(width: w * scale, height: h * scale)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let drawn = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return drawn.jpegData(compressionQuality: quality)
    }

    /// Square center-crop to `edge` x `edge` JPEG. The source is first
    /// normalized through an orientation-aware renderer (drawing a
    /// UIImage respects its EXIF orientation; raw cgImage pixels do not),
    /// so portrait/rotated photos crop the visible frame. Re-encode
    /// strips EXIF.
    static func squareThumbJPEG(_ image: UIImage, edge: CGFloat, quality: CGFloat) -> Data? {
        // Flatten orientation: draw (orientation-aware) into a .up image
        // so the cgImage crop below operates in visible-frame coordinates.
        let flat: UIImage = {
            guard image.imageOrientation != .up else { return image }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
            return renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: image.size))
            }
        }()
        let w = flat.size.width, h = flat.size.height
        guard w > 0, h > 0 else { return nil }
        let side = min(w, h)
        let crop = CGRect(
            x: (w - side) / 2, y: (h - side) / 2,
            width: side, height: side)
        guard let cg = flat.cgImage?.cropping(to: crop.applying(
            CGAffineTransform(scaleX: flat.scale, y: flat.scale)))
        else { return nil }
        let cropped = UIImage(cgImage: cg, scale: 1,
            orientation: .up)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: edge, height: edge), format: format)
        let drawn = renderer.image { _ in
            cropped.draw(in: CGRect(x: 0, y: 0, width: edge, height: edge))
        }
        return drawn.jpegData(compressionQuality: quality)
    }

    /// Full pipeline for a picked/camera UIImage. Returns data URLs for
    /// (original, large1024, thumb). Original is the 1024 re-encode (bounds
    /// envelope size while keeping a full-frame image); large + original
    /// share the same bytes. Nil when encoding fails or the 12MB guard trips.
    static func process(_ image: UIImage) -> (original: String, large: String, thumb: String)? {
        guard let largeData = resizedJPEG(image, longEdge: 1024, quality: 0.8),
              largeData.count <= maxSourceBytes,
              let thumbData = squareThumbJPEG(image, edge: 256, quality: 0.7),
              thumbData.count <= maxSourceBytes
        else { return nil }
        let largeURL = dataURL(jpegData: largeData)
        return (original: largeURL, large: largeURL,
                thumb: dataURL(jpegData: thumbData))
    }

    /// Guard for raw picked bytes (PhotosPicker load): reject > 12MB
    /// before UIImage decode to avoid memory spikes.
    static func sourceBytesOK(_ data: Data) -> Bool {
        !data.isEmpty && data.count <= maxSourceBytes
    }
}

#if os(iOS)
/// Camera capture sheet (UIImagePickerController). Mirrors OCRScanView's
/// CameraPicker pattern but returns a UIImage for the photo pipeline.
struct RecipeCameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coord { Coord(parent: self) }

    final class Coord: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: RecipeCameraPicker
        init(parent: RecipeCameraPicker) { self.parent = parent }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let img = info[.originalImage] as? UIImage {
                parent.onImage(img)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
#endif
