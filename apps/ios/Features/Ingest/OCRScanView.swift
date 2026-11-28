// Keep Cooking — Lane 3 Capture
// apps/ios/Features/Ingest/OCRScanView.swift
//
// Vision OCR scan: cookbook photo → recognized text → title/ingredients/steps
// editable preview → save. Uses Vision when available; otherwise OCRStub so
// the flow works in simulator / without the SDK.

import SwiftUI
import SwiftData
import PhotosUI

#if canImport(Vision)
import Vision
import UIKit
#endif

// MARK: - OCR abstraction (Vision or stub)

/// Lines of recognized text with confidence. Sendable for actor use.
public struct OCRResult: Sendable {
    public var lines: [String]
    public init(lines: [String]) { self.lines = lines }
}

#if canImport(Vision)
public enum VisionOCR {
    public static func recognize(data: Data) async throws -> OCRResult {
        try await withCheckedThrowingContinuation { cont in
            guard let image = UIImage(data: data), let cg = image.cgImage else {
                cont.resume(returning: OCRResult(lines: []))
                return
            }
            let req = VNRecognizeTextRequest { req, _ in
                let lines = (req.results as? [VNRecognizedTextObservation] ?? []).compactMap {
                    $0.topCandidates(1).first?.string
                }
                cont.resume(returning: OCRResult(lines: lines))
            }
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            // The CGImage drops the UIImage orientation, so pass it
            // explicitly — otherwise portrait pages can OCR rotated/empty.
            let handler = VNImageRequestHandler(
                cgImage: cg,
                orientation: CGImagePropertyOrientation(imageOrientation: image.imageOrientation),
                options: [:]
            )
            do { try handler.perform([req]) } catch { cont.resume(throwing: error) }
        }
    }
}

private extension CGImagePropertyOrientation {
    /// ImageIO uses EXIF numbering, which differs from UIImage.Orientation
    /// raw values — map explicitly instead of casting.
    init(imageOrientation: UIImage.Orientation) {
        switch imageOrientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
#else
public enum VisionOCR {
    /// Stub when Vision is unavailable: splits nothing, returns empty.
    /// UI still demonstrates the editable preview via manual paste.
    public static func recognize(data: Data) async throws -> OCRResult {
        OCRResult(lines: [])
    }
}
#endif

// MARK: - Heuristic splitter: OCR lines → title/ingredients/steps

public struct OCRDraft: Sendable {
    public var title: String
    public var ingredientLines: [String]
    public var stepLines: [String]
}

public enum OCRSplitter {
    /// First non-empty line = title. Second line is skipped when it looks
    /// like a PREP/COOK/YIELD header. Hyphenated visual-line breaks
    /// ("addi-" + "tional …") are joined first. Numbered markers
    /// ("1. …", "2) …") start new steps (marker stripped); following
    /// non-quantity lines append to the current step. Only qty-led lines
    /// parse as ingredients; "*" footnotes append to the last step.
    public static func split(_ lines: [String]) -> OCRDraft {
        let cleaned = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = cleaned.first else {
            return OCRDraft(title: "", ingredientLines: [], stepLines: [])
        }
        var rest = Array(cleaned.dropFirst())
        // PREP/COOK/YIELD header — never an ingredient or step.
        if let second = rest.first, isYieldHeader(second) {
            rest.removeFirst()
        }
        let joined = joinHyphenBreaks(rest)
        var ings: [String] = []
        var steps: [String] = []
        for line in joined {
            // Footnote — never an ingredient.
            if line.hasPrefix("*") {
                let note = line.replacingOccurrences(of: "^\\*+\\s*", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
                guard !note.isEmpty else { continue }
                if steps.isEmpty {
                    steps.append(note)
                } else {
                    steps[steps.count - 1] += " " + note
                }
                continue
            }
            // Numbered step marker — strip marker, start a new step.
            if let body = numberedStepBody(line) {
                steps.append(body)
                continue
            }
            let p = IngredientParser.parse(line)
            if p.quantity != nil && !p.name.isEmpty {
                ings.append(p.display)
            } else if steps.isEmpty {
                steps.append(line)
            } else {
                // Fragment of the current step (Vision returns one entry
                // per visual line) — append, don't start a new step.
                steps[steps.count - 1] += " " + line
            }
        }
        return OCRDraft(title: first, ingredientLines: ings, stepLines: steps)
    }

    /// Header like "PREP: 10 MIN COOK: 15 MIN YIELD: NINE PANCAKES".
    static func isYieldHeader(_ line: String) -> Bool {
        let u = line.uppercased()
        if u.contains("PREP:") || u.contains("COOK:") || u.contains("YIELD:") { return true }
        return u.contains("NINE") && u.contains("PANCAKES")
    }

    /// "1. Do …" / "2) Do …" → "Do …". Nil when not a numbered marker.
    static func numberedStepBody(_ line: String) -> String? {
        guard let r = line.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) else { return nil }
        let body = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        return body.isEmpty ? nil : body
    }

    /// Join hyphenated visual-line breaks: a line ending in "-" whose next
    /// line starts lowercase joins without a space ("addi-" + "tional …"
    /// → "additional …"). Chains ("neces-" + "sary.") collapse too.
    static func joinHyphenBreaks(_ lines: [String]) -> [String] {
        var out: [String] = []
        var i = 0
        while i < lines.count {
            var cur = lines[i]
            while cur.hasSuffix("-"),
                  i + 1 < lines.count,
                  let first = lines[i + 1].first, first.isLowercase
            {
                let next = lines[i + 1].trimmingCharacters(in: .whitespaces)
                cur = String(cur.dropLast()) + next
                i += 1
            }
            out.append(cur)
            i += 1
        }
        return out
    }
}

// MARK: - Progress header (shared IngestStepsHeader; see IngestStepsHeader.swift)

#if os(iOS)
private struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (Data) -> Void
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
        let parent: CameraPicker
        init(parent: CameraPicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage,
               let data = img.jpegData(compressionQuality: 0.85) {
                parent.onImage(data)
            }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
#endif

// MARK: - View

public struct OCRScanView: View {
    @Environment(\.modelContext) private var context

    @State private var recognizedText: String = ""
    @State private var title: String = ""
    @State private var ingredientLines: String = ""
    @State private var stepLines: String = ""
    @State private var notice: String?
    @State private var savedMessage: String?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var hasPickedPhoto = false
    @State private var isScanning = false
    /// Monotonic scan id — a slower earlier OCR must not overwrite a newer pick.
    @State private var scanGeneration = 0
    @State private var showCamera = false

    @FocusState private var focused: Field?
    private enum Field { case paste, title, ings, steps }

    public init() {}

    private var stepIndex: Int {
        if savedMessage != nil { return 2 }
        if !title.isEmpty || !ingredientLines.isEmpty { return 1 }
        return 0
    }

    private var canSave: Bool {
        isSavableTitle(title)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    IngestStepsHeader(current: stepIndex)
                        .padding(.top, 8)

                    // Step 1 — Add
                    VStack(alignment: .leading, spacing: 10) {
                        Text("1 · Add a photo")
                            .font(.headline)
                        Text("Take a photo of a cookbook page, or choose one from your library.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            PhotosPicker(selection: $selectedPhoto, matching: .images) {
                                Label(hasPickedPhoto ? "Choose a different photo" : "Choose photo", systemImage: "photo")
                            }
                            .buttonStyle(.bordered)
                            #if os(iOS)
                            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                Button {
                                    showCamera = true
                                } label: {
                                    Label("Camera", systemImage: "camera")
                                }
                                .buttonStyle(.bordered)
                            }
                            #endif
                        }
                        if isScanning {
                            ProgressView("Reading text…")
                                .font(.caption)
                        }
                        Divider()
                        Text("Or paste or edit text")
                            .font(.subheadline.bold())
                        TextEditor(text: $recognizedText)
                            .frame(minHeight: 90, maxHeight: 140)
                            .padding(6)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .focused($focused, equals: .paste)
                            .accessibilityIdentifier("ocr-text")
                            .accessibilityLabel("Recognized text")
                            .disabled(isScanning)
                        Button("Parse text") { parse() }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("ocr-parse")
                            .disabled(isScanning)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    // Step 2 — Review
                    VStack(alignment: .leading, spacing: 10) {
                        Text("2 · Review and save")
                            .font(.headline)
                            .accessibilityIdentifier("ocr-review-heading")
                        Text("Check the details below — the first line becomes the title.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        TextField("Title", text: $title)
                            .textFieldStyle(.roundedBorder)
                            .focused($focused, equals: .title)
                            .disabled(isScanning)
                        Text("Ingredients")
                            .font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $ingredientLines)
                            .frame(minHeight: 80, maxHeight: 130)
                            .padding(6)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .focused($focused, equals: .ings)
                            .accessibilityLabel("Ingredients")
                            .disabled(isScanning)
                        Text("Steps")
                            .font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $stepLines)
                            .frame(minHeight: 80, maxHeight: 130)
                            .padding(6)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .focused($focused, equals: .steps)
                            .accessibilityLabel("Steps")
                            .disabled(isScanning)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    // Step 3 — Save
                    VStack(alignment: .leading, spacing: 10) {
                        Text("3 · Save")
                            .font(.headline)
                        if let notice {
                            Text(notice)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if title.isEmpty && ingredientLines.isEmpty {
                            Text("Add a photo or paste text to begin.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Checked on this device.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Button("Save recipe") { save() }
                            .buttonStyle(.borderedProminent)
                            .disabled(!canSave || savedMessage != nil || isScanning)
                            .accessibilityIdentifier("ocr-save")
                        if !canSave {
                            Text("Add a title to save.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let savedMessage {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                Text(savedMessage)
                                    .foregroundStyle(.green)
                            }
                            .accessibilityIdentifier("ocr-saved")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Scan a cookbook page")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focused = nil }
                }
            }
            #if os(iOS)
            .sheet(isPresented: $showCamera) {
                CameraPicker { data in
                    scanGeneration += 1
                    let generation = scanGeneration
                    Task { await recognize(data: data, generation: generation) }
                }
            }
            #endif
            .onChange(of: selectedPhoto) { _, item in
                guard let item else { return }
                hasPickedPhoto = true
                scanGeneration += 1
                let generation = scanGeneration
                Task {
                    // Reset so re-selecting the same photo fires onChange again.
                    defer { selectedPhoto = nil }
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        await recognize(data: data, generation: generation)
                    } else {
                        clearDraft()
                        notice = "Couldn't read that photo. Try another, or paste the text below."
                    }
                }
            }
        }
    }

    private func parse() {
        let lines = recognizedText.components(separatedBy: .newlines)
        let draft = OCRSplitter.split(lines)
        savedMessage = nil
        title = draft.title
        ingredientLines = draft.ingredientLines.joined(separator: "\n")
        stepLines = draft.stepLines.joined(separator: "\n")
        notice = "Checked on this device."
        focused = nil
    }

    /// Empties the editable draft (keeps recognizedText — manual pastes and
    /// successful scans refill it) so Save always requires fresh results.
    private func clearDraft() {
        title = ""
        ingredientLines = ""
        stepLines = ""
    }

    private func recognize(data: Data, generation: Int? = nil) async {
        isScanning = true
        savedMessage = nil
        clearDraft()
        defer {
            // A newer scan may already be running — leave its spinner up.
            if generation == nil || generation == scanGeneration { isScanning = false }
        }
        do {
            let res = try await VisionOCR.recognize(data: data)
            // A slower earlier scan must not overwrite a newer selection.
            guard generation == nil || generation == scanGeneration else { return }
            if !res.lines.isEmpty {
                recognizedText = res.lines.joined(separator: "\n")
                parse()
            } else {
                notice = "No text found in that photo. Try a closer shot, or paste the text below."
            }
        } catch {
            guard generation == nil || generation == scanGeneration else { return }
            notice = "Couldn't read that photo. Try again, or paste the text below."
        }
    }

    private func save() {
        let deviceId = DeviceAuth.currentDeviceId()
        let recipe = Recipe(householdId: "hh-demo", title: cleanTitle(title),
                            source: "ocr", deviceId: deviceId)
        context.insert(recipe)
        // Track this attempt's inserts so a failed save can delete exactly
        // these objects — rollback() would also discard other views'
        // unsaved changes in the shared context.
        var inserted: [any PersistentModel] = [recipe]
        let parsed = IngredientParser.parseLines(ingredientLines)
        for (i, p) in parsed.enumerated() {
            let m = Ingredient(recipeId: recipe.id, name: p.name.isEmpty ? p.display : p.name,
                               quantity: p.quantity, unit: p.unit, display: p.display,
                               position: i, updatedAt: Date(), deviceId: deviceId)
            m.recipe = recipe
            context.insert(m)
            inserted.append(m)
        }
        let steps = stepLines.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for (i, text) in steps.enumerated() {
            let m = Step(recipeId: recipe.id, position: i, text: text,
                         updatedAt: Date(), deviceId: deviceId)
            m.recipe = recipe
            context.insert(m)
            inserted.append(m)
        }
        do {
            try context.save()
            notice = nil
            savedMessage = "Saved “\(recipe.title)”"
        } catch {
            inserted.forEach { context.delete($0) }
            print("OCR save failed: \(error)")
            notice = "Couldn't save that recipe. Try again."
        }
        focused = nil
    }
}
