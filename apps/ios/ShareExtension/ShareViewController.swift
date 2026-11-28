// Keep Cooking — Lane 3 Capture
// apps/ios/ShareExtension/ShareViewController.swift
//
// Share Sheet: imports URL from Safari / IG / TikTok → clips IN THE SHEET
// (Paprika-style: loading → review/edit → saving → Saved ✓ + Done).
// The host-app banner flow stays as fallback: when the live clip call fails,
// the URL is enqueued via ShareStore and a Done-only card points at the app
// banner (share extensions cannot foreground the app —
// NSExtensionContext.open is unsupported from share-services).
//
// Extension target links ShareStore + ShareReviewFormView + the two shared
// files the fixer adds here (Features/Ingest/ClipModels.swift for
// ClipRequest/ClipReport/ClipClient, Sync/DeviceAuth.swift for enrollment +
// signing). The host app auto-saves staged ClipReport JSON on foreground.
//
// Xcode setup (manual, one time):
//  1. Add "Share Extension" target named KeepCookingShare, link this file +
//     ShareStore.swift + ShareReviewFormView.swift + ClipModels.swift +
//     DeviceAuth.swift.
//  2. Enable App Groups capability on BOTH targets: group.com.smidgen.share.
//  3. NSExtensionActivationRule: NSExtensionActivationSupportsWebURLWithMaxCount = 1
//     (+ NSExtensionActivationSupportsText for caption shares).
//
// NOTE: UIKit only — no SwiftUI, no host-app imports. This file must stay
// extension-safe (it compiles into the Share Extension target only).

#if canImport(UIKit)
import UIKit
import UniformTypeIdentifiers

public final class ShareViewController: UIViewController {
    // MARK: - Theme (dark-mode + light-mode safe)

    /// Warm cooking accent that reads on both light and dark backgrounds.
    private let accent: UIColor = .systemOrange
    private var didFinish = false
    /// State lock: set when loading resolves to review/success/failure (or cancel).
    /// Distinct from didFinish (request completed) so success/failure buttons
    /// can still call completeRequest after the status is shown.
    private var didSettle = false

    // MARK: - In-sheet clip state

    /// In-flight clip Task (cancellable on X / timeout / deinit).
    private var clipTask: Task<Void, Never>?
    /// True while `ClipClient.clip` is in flight (network watchdog target).
    private var loadingClip = false
    /// The live report from `clip()` — edits apply onto this, then re-encode.
    /// Never decoded from JSON: the contract keeps the in-memory report.
    private var clipReport: ClipReport?
    private var clipSourceURL: String?

    // MARK: - UI (status card)

    private let card = UIView()
    private let iconWrap = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let hintLabel = UILabel()
    private let cancelButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)

    // MARK: - UI (review form)

    private var reviewForm: ShareReviewFormView!

    // MARK: - Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        buildUI()
        setState(.loading)
        extractAndResolve()
    }

    deinit {
        clipTask?.cancel()
    }

    // MARK: - Layout

    private func buildUI() {
        // Explicit background so the sheet is never black-on-black.
        view.backgroundColor = .systemBackground

        card.backgroundColor = .secondarySystemBackground
        card.layer.cornerRadius = 20
        card.layer.masksToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 28, left: 24, bottom: 24, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        // App mark: tinted disc + SF Symbol, visible in both modes.
        iconWrap.backgroundColor = accent.withAlphaComponent(0.16)
        iconWrap.layer.cornerRadius = 32
        iconWrap.layer.masksToBounds = true
        iconWrap.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconWrap.widthAnchor.constraint(equalToConstant: 64),
            iconWrap.heightAnchor.constraint(equalToConstant: 64),
        ])
        iconView.image = UIImage(systemName: "book.closed.fill")
        iconView.tintColor = accent
        iconView.contentMode = .scaleAspectFit
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconWrap.addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: iconWrap.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconWrap.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 30),
            iconView.heightAnchor.constraint(equalToConstant: 30),
        ])

        titleLabel.text = "Keep Cooking"
        titleLabel.font = UIFont.preferredFont(forTextStyle: .headline)
        titleLabel.textColor = .label // explicit: never black-on-black
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontForContentSizeCategory = true

        statusLabel.text = "Finding recipe…"
        statusLabel.font = UIFont.preferredFont(forTextStyle: .body)
        statusLabel.textColor = .label // explicit primary text
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.accessibilityIdentifier = "ShareStatusLabel"

        spinner.hidesWhenStopped = true
        spinner.color = .secondaryLabel
        spinner.accessibilityIdentifier = "ShareSpinner"

        hintLabel.text = "Hang tight…"
        hintLabel.font = UIFont.preferredFont(forTextStyle: .footnote)
        hintLabel.textColor = .secondaryLabel // explicit secondary text
        hintLabel.textAlignment = .center
        hintLabel.numberOfLines = 0
        hintLabel.adjustsFontForContentSizeCategory = true

        cancelButton.setTitle("Cancel", for: .normal)
        cancelButton.titleLabel?.font = UIFont.preferredFont(forTextStyle: .body)
        cancelButton.tintColor = accent
        cancelButton.accessibilityIdentifier = "ShareCancelButton"
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)

        // In-sheet Saved + failure dismissal: plain Done.
        doneButton.setTitle("Done", for: .normal)
        doneButton.titleLabel?.font = UIFont.preferredFont(forTextStyle: .body)
        doneButton.tintColor = accent
        doneButton.accessibilityIdentifier = "ShareDoneButton"
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        doneButton.isHidden = true

        [iconWrap, titleLabel, statusLabel, spinner, hintLabel, cancelButton, doneButton].forEach(stack.addArrangedSubview)

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            card.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 340),
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])

        // Review/edit form fills the sheet; visible in .review only.
        let form = ShareReviewFormView()
        form.delegate = self
        form.isHidden = true
        form.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(form)
        NSLayoutConstraint.activate([
            form.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            form.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            form.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            form.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        reviewForm = form
    }

    // MARK: - States (always on main thread)

    private enum SheetState {
        case loading
        case review
        case saving
        case saved
        case fallback(String)
        case failure(String)
    }

    private func setState(_ state: SheetState) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.setState(state) }
            return
        }
        switch state {
        case .loading:
            reviewForm.isHidden = true
            card.isHidden = false
            iconView.image = UIImage(systemName: "book.closed.fill")
            iconView.tintColor = accent
            iconWrap.backgroundColor = accent.withAlphaComponent(0.16)
            statusLabel.text = "Finding recipe…"
            hintLabel.text = "Hang tight…"
            spinner.startAnimating()
            // Loading: work in flight → Cancel only.
            cancelButton.isHidden = false
            doneButton.isHidden = true
        case .review:
            spinner.stopAnimating()
            card.isHidden = true
            cancelButton.isHidden = true
            doneButton.isHidden = true
            reviewForm.isHidden = false
        case .saving:
            reviewForm.isHidden = true
            card.isHidden = false
            iconView.image = UIImage(systemName: "book.closed.fill")
            iconView.tintColor = accent
            iconWrap.backgroundColor = accent.withAlphaComponent(0.16)
            statusLabel.text = "Saving…"
            hintLabel.text = "Hang tight…"
            spinner.startAnimating()
            // Saving: no buttons — the stage completes immediately.
            cancelButton.isHidden = true
            doneButton.isHidden = true
        case .saved:
            reviewForm.isHidden = true
            card.isHidden = false
            iconView.image = UIImage(systemName: "checkmark.circle.fill")
            iconView.tintColor = .systemGreen
            iconWrap.backgroundColor = UIColor.systemGreen.withAlphaComponent(0.15)
            statusLabel.text = "Saved ✓"
            hintLabel.text = "Opens in Keep Cooking"
            spinner.stopAnimating()
            // In-sheet save: Done only (host auto-saved; nothing to open).
            cancelButton.isHidden = true
            doneButton.isHidden = false
        case .fallback(let message):
            reviewForm.isHidden = true
            card.isHidden = false
            iconView.image = UIImage(systemName: "checkmark.circle.fill")
            iconView.tintColor = .systemGreen
            iconWrap.backgroundColor = UIColor.systemGreen.withAlphaComponent(0.15)
            statusLabel.text = message
            hintLabel.text = "Open Keep Cooking to review your clip"
            spinner.stopAnimating()
            // FALLBACK (clip failed, URL enqueued for the app banner):
            // Done only — extensions cannot foreground the app.
            cancelButton.isHidden = true
            doneButton.isHidden = false
        case .failure(let message):
            reviewForm.isHidden = true
            card.isHidden = false
            iconView.image = UIImage(systemName: "exclamationmark.circle.fill")
            iconView.tintColor = .systemRed
            iconWrap.backgroundColor = UIColor.systemRed.withAlphaComponent(0.12)
            statusLabel.text = message
            hintLabel.text = "Try sharing a link from Safari."
            spinner.stopAnimating()
            // Failure: Done replaces Cancel (same Done behavior).
            cancelButton.isHidden = true
            doneButton.isHidden = false
        }
    }

    @objc private func cancelTapped() {
        clipTask?.cancel()
        complete(with: NSError(domain: NSCocoaErrorDomain,
                               code: NSUserCancelledError,
                               userInfo: [NSLocalizedDescriptionKey: "Share cancelled"]))
    }

    /// Dismissal: just completes.
    @objc private func doneTapped() {
        finishCompletion()
    }

    /// Single-shot completeRequest wrapper (main thread).
    private func finishCompletion() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.finishCompletion() }
            return
        }
        guard !didFinish else { return }
        didFinish = true
        didSettle = true
        spinner.stopAnimating()
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }

    // MARK: - Extraction (robust, never leaves the sheet blank)

    /// Resolves the shared URL, then clips IN THE SHEET (review/edit/save).
    /// Non-URL text takes the legacy banner path (enqueue + fallback card).
    private func extractAndResolve() {
        guard let context = extensionContext else {
            finish(message: "Nothing to share", success: false)
            return
        }
        let items = context.inputItems.compactMap { $0 as? NSExtensionItem }
        let providers = items.flatMap { $0.attachments ?? [] }
        // Also accept a shared URL via attributed text when no attachments exist.
        let attributedFallback = items.compactMap { $0.attributedContentText?.string }.first
        guard !providers.isEmpty || (attributedFallback?.isEmpty == false) else {
            finish(message: "Nothing to share", success: false)
            return
        }

        // Safety net: if a host never calls our loadItem completion back, the
        // sheet must still show a final status (never linger blank / spinner forever).
        // Skipped once extraction resolved into a clip task (the clip watchdog
        // below owns the timeout from there). No-op when any finish/cancel
        // already ran (didSettle/didFinish single-shot).
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, !self.didSettle, !self.didFinish, self.clipTask == nil else { return }
            self.finish(message: "Couldn't read that share", success: false)
        }

        // Priority order: URL → webURL fallback → plain text.
        // UTType.url.identifier == "public.url"; the legacy "public.url" string is
        // the on-disk form Safari/Chrome hand us (the UTType.webURL fallback path).
        let urlTypeIDs = [UTType.url.identifier, "public.url"]
        let webURLFallbackTypeIDs = ["public.url"]
        let textTypeIDs = [
            UTType.plainText.identifier,   // "public.plain-text"
            UTType.text.identifier,        // "public.text"
            "public.plain-text",
            "public.text",
            "public.utf8-plain-text",
        ]

        if let provider = firstProvider(in: providers, claiming: urlTypeIDs) {
            loadString(from: provider, typeIDs: urlTypeIDs) { [weak self] raw in
                guard let self else { return }
                if let s = self.firstURLString(from: raw) {
                    self.deliverResolved(s)
                } else {
                    // URL slot claimed but unusable — fall through to text.
                    self.tryTextProviders(providers, textTypeIDs: textTypeIDs, attributedFallback: attributedFallback)
                }
            }
            return
        }
        if let provider = firstProvider(in: providers, claiming: webURLFallbackTypeIDs) {
            loadString(from: provider, typeIDs: webURLFallbackTypeIDs) { [weak self] raw in
                guard let self else { return }
                if let s = self.firstURLString(from: raw) {
                    self.deliverResolved(s)
                } else {
                    self.tryTextProviders(providers, textTypeIDs: textTypeIDs, attributedFallback: attributedFallback)
                }
            }
            return
        }
        tryTextProviders(providers, textTypeIDs: textTypeIDs, attributedFallback: attributedFallback)
    }

    private func tryTextProviders(_ providers: [NSItemProvider],
                                  textTypeIDs: [String],
                                  attributedFallback: String?) {
        guard let provider = firstProvider(in: providers, claiming: textTypeIDs) else {
            // Last resort: attributed text carries the URL (deliverResolved
            // handles non-URL text via the legacy banner path). The old
            // middle branch re-checking the same attributed string as text
            // was unreachable: firstURLString returns non-nil for any
            // non-empty string, so reaching its else means the string is
            // nil/empty and the text check could never succeed.
            if let s = firstURLString(from: attributedFallback) {
                deliverResolved(s)
            } else {
                finish(message: "Nothing to share", success: false)
            }
            return
        }
        loadString(from: provider, typeIDs: textTypeIDs) { [weak self] raw in
            guard let self else { return }
            // Accept a pasted URL inside longer caption text; otherwise keep
            // the text itself on the legacy banner path (host handles it).
            if let text = self.coercedString(raw)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                if let url = ClipboardDetectorShim.firstURL(in: text) {
                    self.deliverResolved(url)
                } else {
                    self.deliverLegacyText(text)
                }
            } else if let s = self.firstURLString(from: attributedFallback) {
                self.deliverResolved(s)
            } else {
                self.finish(message: "Nothing to share", success: false)
            }
        }
    }

    /// Resolved string that carries a URL → clip in the sheet.
    /// Plain strings without a URL → legacy banner path.
    private func deliverResolved(_ s: String) {
        // Late loadItem callbacks after cancel/timeout must not proceed.
        guard !didFinish, !didSettle else { return }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            finish(message: "Nothing to share", success: false)
            return
        }
        if let url = ClipboardDetectorShim.firstURL(in: trimmed) {
            beginClip(url)
        } else {
            deliverLegacyText(trimmed)
        }
    }

    /// Legacy banner path: enqueue for the host app, show Open + Done.
    /// Used for non-URL text and as the fallback when the live clip fails.
    private func deliverLegacyText(_ s: String) {
        guard !didFinish, !didSettle else { return }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            finish(message: "Nothing to share", success: false)
            return
        }
        ShareStore.enqueue(url: trimmed)
        finish(message: "Saved to Keep Cooking ✓", success: true)
    }

    // MARK: - In-sheet clip (loading → review → saving → saved)

    private func beginClip(_ urlString: String) {
        guard !didFinish, !didSettle else { return }
        clipSourceURL = urlString
        loadingClip = true
        setState(.loading) // ensure "Finding recipe…" while clip runs
        clipTask = Task { [weak self] in
            await self?.runClip(urlString: urlString)
        }
        // Network watchdog: a hung clip falls back to the banner flow
        // (enqueue for the app banner) — never strands the spinner.
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) { [weak self] in
            guard let self, !self.didFinish, !self.didSettle, self.loadingClip else { return }
            self.clipTask?.cancel()
            self.fallBackToBanner(urlString)
        }
    }

    private func runClip(urlString: String) async {
        let baseURL = ShareConfig.baseURL
        do {
            // Enroll before the first signed POST: on a fresh install the
            // server does not know this key yet and prod rejects the clip
            // with 401. Re-reads the id afterwards (409 recovery rotates it).
            let enrolledId = DeviceAuth.currentDeviceId()
            await DeviceAuth.enrollIfNeeded(baseURL: baseURL, deviceId: enrolledId)
            if Task.isCancelled { return }
            let did = DeviceAuth.currentDeviceId()
            let client = ClipClient(baseURL: baseURL,
                                    userId: ShareConfig.userId,
                                    deviceId: did,
                                    signer: DeviceAuth.requestSigner(deviceId: did))
            // PII note: never log the URL, caption, or report contents.
            let report = try await client.clip(ClipRequest(url: urlString, source: .url))
            if Task.isCancelled { return }
            await MainActor.run { [weak self] in
                self?.showReview(report)
            }
        } catch {
            await MainActor.run { [weak self] in
                self?.fallBackToBanner(urlString)
            }
        }
    }

    private func showReview(_ report: ClipReport) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.showReview(report) }
            return
        }
        guard !didFinish, !didSettle else { return }
        loadingClip = false
        clipReport = report
        let ingredients = (report.recipe.ingredients ?? []).map {
            ($0.display?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? $0.name
        }.joined(separator: "\n")
        let steps = (report.recipe.steps ?? []).map { $0.text }.joined(separator: "\n")
        let host = clipHostString(report.recipe.sourceUrl ?? clipSourceURL)
        reviewForm.populate(title: report.recipe.title,
                            servings: report.recipe.servings,
                            ingredientLines: ingredients,
                            stepLines: steps,
                            sourceHost: host)
        didSettle = true // status locked; dismissal is via X / Save
        setState(.review)
    }

    /// Clip failed (offline/auth/server) → banner fallback: enqueue the URL
    /// (host banner picks it up) and show the Done-only card.
    /// Late callbacks after cancel or review must not downgrade the sheet.
    private func fallBackToBanner(_ urlString: String) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.fallBackToBanner(urlString) }
            return
        }
        guard !didFinish, !didSettle else { return }
        clipTask = nil
        loadingClip = false
        ShareStore.enqueue(url: urlString)
        finish(message: "Saved to Keep Cooking ✓", success: true)
    }

    /// Save = apply edits onto the in-memory report, re-encode, stage for the
    /// host (which auto-saves on foreground). Encode failure → failure state.
    private func saveReview() {
        guard !didFinish, let report = clipReport else { return }
        let title = reviewForm.editedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            reviewForm.setSaveEnabled(false)
            return
        }
        setState(.saving)
        var edited = report
        edited.recipe.title = title
        if reviewForm.servingsChanged {
            edited.recipe.servings = reviewForm.editedServings
        }
        if reviewForm.ingredientsChanged {
            let joined = reviewForm.ingredientLines.joined(separator: "\n")
            edited.recipe.ingredients = IngredientParser.parseLines(joined).map {
                ClipIngredientInput(name: $0.name.isEmpty ? $0.display : $0.name,
                                    quantity: $0.quantity,
                                    unit: $0.unit.isEmpty ? nil : $0.unit,
                                    display: $0.display)
            }
        }
        if reviewForm.stepsChanged {
            edited.recipe.steps = reviewForm.stepLines.map { ClipStepInput(text: $0) }
        }
        let json: String
        do {
            let data = try JSONEncoder().encode(edited)
            guard let s = String(data: data, encoding: .utf8) else {
                throw ShareClipStagingError.stringEncoding
            }
            json = s
        } catch {
            didSettle = true
            loadingClip = false
            setState(.failure("Couldn't save that recipe. Try again."))
            return
        }
        let staged = ShareStore.stageClip(json: json)
        guard staged else {
            didSettle = true
            loadingClip = false
            setState(.failure("Couldn't save that recipe. Try again."))
            return
        }
        clipReport = edited
        didSettle = true
        loadingClip = false
        clipTask = nil
        setState(.saved)
    }

    private func clipHostString(_ urlString: String?) -> String {
        guard let s = urlString, let u = URL(string: s), let h = u.host, !h.isEmpty else {
            return urlString?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        return h
    }

    private func firstProvider(in providers: [NSItemProvider], claiming typeIDs: [String]) -> NSItemProvider? {
        for id in typeIDs {
            if let match = providers.first(where: { $0.hasItemConformingToTypeIdentifier(id) }) {
                return match
            }
        }
        return nil
    }

    /// Loads the first type ID the provider supports and coerces URL / String / Data.
    private func loadString(from provider: NSItemProvider,
                            typeIDs: [String],
                            completion: @escaping (Any?) -> Void) {
        let supported = typeIDs.first(where: { provider.hasItemConformingToTypeIdentifier($0) })
            ?? typeIDs.first
            ?? UTType.plainText.identifier
        provider.loadItem(forTypeIdentifier: supported, options: nil) { value, error in
            // Hop to main HERE so everything downstream (status text, enqueue,
            // completeRequest) runs on main inside the load completion — no
            // fixed-timer race: we dismiss only after the load actually finishes.
            DispatchQueue.main.async {
                if error != nil && value == nil {
                    completion(nil)
                } else {
                    completion(value)
                }
            }
        }
    }

    /// Accepts URL, String, and Data payloads; trims; extracts the first URL when embedded.
    private func firstURLString(from value: Any?) -> String? {
        guard let s = coercedString(value)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !s.isEmpty else { return nil }
        return ClipboardDetectorShim.firstURL(in: s) ?? s
    }

    private func coercedString(_ value: Any?) -> String? {
        switch value {
        case let url as URL:
            return url.absoluteString
        case let s as String:
            return s
        case let data as Data:
            return String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .utf16)
        case .none:
            return nil
        case let other?:
            // Defensive: some hosts hand us NSURL-bridged or opaque objects.
            let described = String(describing: other).trimmingCharacters(in: .whitespacesAndNewlines)
            return described.isEmpty ? nil : described
        }
    }

    private func finish(message: String, success: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.didSettle, !self.didFinish else { return }
            self.didSettle = true // single-shot: status locks; dismissal is via buttons
            self.setState(success ? .fallback(message) : .failure(message))
            // No auto-dismiss timer: user taps Done to dismiss.
            // completeRequest runs in doneTapped via finishCompletion.
        }
    }

    private func complete(with error: Error) {
        guard !didFinish else { return }
        didFinish = true
        didSettle = true
        spinner.stopAnimating()
        extensionContext?.cancelRequest(withError: error)
    }
}

// MARK: - Review form delegate

extension ShareViewController: ShareReviewFormDelegate {
    func reviewFormDidTapClose(_ form: ShareReviewFormView) {
        cancelTapped() // X → cancelRequest, same as Cancel
    }

    func reviewFormDidTapSave(_ form: ShareReviewFormView) {
        saveReview()
    }

    func reviewFormDidChange(_ form: ShareReviewFormView) {
        form.setSaveEnabled(form.isSavable)
    }
}

/// Encode-side failures staging the reviewed report (never the URL/contents).
private enum ShareClipStagingError: Error {
    case stringEncoding
}

/// Minimal URL finder (mirrors ClipboardDetector; ShareExtension target
/// cannot import Features/Ingest, so this shim is intentional).
private enum ClipboardDetectorShim {
    static func firstURL(in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: #"https?://[^\s]+"#) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, range: range),
              let r = Range(m.range, in: text) else { return nil }
        // Trim trailing punctuation unlikely to be part of the URL.
        return String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".,);]}!\"'"))
    }
}
#endif
