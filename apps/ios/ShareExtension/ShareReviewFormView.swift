// Keep Cooking — Share Clip In-Sheet Review
// apps/ios/ShareExtension/ShareReviewFormView.swift
//
// Paprika-style review/edit form shown INSIDE the Share sheet after
// `ClipClient.clip` resolves. The host-app banner flow stays as fallback;
// this form only appears when the live clip call succeeded.
//
// UIKit only — no SwiftUI, no host-app imports. Extension-safe.
// `ClipReport` / `ClipRequest` / `ClipClient` / `DeviceAuth` come from the
// two shared files the fixer adds to the extension target
// (Features/Ingest/ClipModels.swift, Sync/DeviceAuth.swift).

#if canImport(UIKit)
import UIKit

/// Events from the in-sheet review form.
protocol ShareReviewFormDelegate: AnyObject {
    /// Top-bar X: the sheet must `cancelRequest`.
    func reviewFormDidTapClose(_ form: ShareReviewFormView)
    /// Top-bar Save: serialize the edited report + `ShareStore.stageClip`.
    func reviewFormDidTapSave(_ form: ShareReviewFormView)
    /// Any edit: the owner refreshes Save availability.
    func reviewFormDidChange(_ form: ShareReviewFormView)
}

/// Review/edit form: editable title, servings stepper + numeric field,
/// multiline ingredients, multiline steps, read-only source host row.
///
/// Explicit dynamic colors (never hardcoded black/white), Dynamic Type
/// throughout, accessibilityIdentifiers for UI testing.
final class ShareReviewFormView: UIView {

    weak var delegate: ShareReviewFormDelegate?

    private let accent: UIColor = .systemOrange

    // MARK: - Top bar

    private let topBar = UIStackView()
    private let closeButton = UIButton(type: .system)
    private let headingLabel = UILabel()
    private let saveButton = UIButton(type: .system)

    // MARK: - Fields

    private let scrollView = UIScrollView()
    private let stack = UIStackView()

    private let titleCaption = UILabel()
    private let titleField = UITextField()

    private let servingsCaption = UILabel()
    private let servingsRow = UIStackView()
    private let servingsStepper = UIStepper()
    private let servingsField = UITextField()

    private let ingredientsCaption = UILabel()
    private let ingredientsView = UITextView()
    private let stepsCaption = UILabel()
    private let stepsView = UITextView()

    private let sourceCaption = UILabel()
    private let sourceLabel = UILabel()

    // MARK: - Change tracking (untouched sections keep the original structs)

    private var initialTitle = ""
    private var initialServings: Double?
    private var initialIngredientsText = ""
    private var initialStepsText = ""
    private var servingsTouched = false

    // MARK: - Init

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ShareReviewFormView: no storyboard")
    }

    // MARK: - Public API

    /// Fill the form from a live clip report. Resets change tracking.
    func populate(title: String,
                  servings: Double?,
                  ingredientLines: String,
                  stepLines: String,
                  sourceHost: String) {
        initialTitle = title
        initialServings = servings
        initialIngredientsText = ingredientLines
        initialStepsText = stepLines
        servingsTouched = false

        titleField.text = title
        if let s = servings {
            servingsStepper.value = min(max(s, 1), 24)
            servingsField.text = Self.servingsText(s)
        } else {
            servingsStepper.value = 4
            servingsField.text = "4"
        }
        ingredientsView.text = ingredientLines
        stepsView.text = stepLines
        sourceLabel.text = sourceHost.isEmpty ? "—" : sourceHost
        refreshSaveEnabled()
    }

    /// Raw edited title (owner trims + gates blank before saving).
    var editedTitle: String { titleField.text ?? "" }

    /// Blank-looking titles (spaces/newlines) can never be saved.
    var isSavable: Bool {
        !editedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Servings to stage: the stepper value once touched, else the original.
    var servingsChanged: Bool { servingsTouched }
    var editedServings: Double? {
        guard servingsTouched else { return initialServings }
        let raw = (servingsField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let d = Self.parseServings(raw) { return min(max(d, 1), 24) }
        return min(max(servingsStepper.value, 1), 24)
    }

    /// Locale-aware servings parse: NumberFormatter (current locale) first
    /// so comma decimals work, Double init as fallback.
    private static func parseServings(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        if let n = formatter.number(from: trimmed)?.doubleValue, n > 0 { return n }
        if let d = Double(trimmed), d > 0 { return d }
        return nil
    }

    /// One ingredient per non-blank line.
    var ingredientsChanged: Bool { ingredientsView.text != initialIngredientsText }
    var ingredientLines: [String] {
        ingredientsView.text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// One step per non-blank line.
    var stepsChanged: Bool { stepsView.text != initialStepsText }
    var stepLines: [String] {
        stepsView.text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    func setSaveEnabled(_ enabled: Bool) {
        saveButton.isEnabled = enabled
        saveButton.alpha = enabled ? 1.0 : 0.5
    }

    // MARK: - Layout

    private func build() {
        backgroundColor = .systemBackground // explicit: never black-on-black

        // Top bar: X | heading | ✓ Save
        topBar.axis = .horizontal
        topBar.alignment = .center
        topBar.spacing = 8
        topBar.translatesAutoresizingMaskIntoConstraints = false

        closeButton.setImage(UIImage(systemName: "xmark"), for: .normal)
        closeButton.tintColor = accent
        closeButton.accessibilityLabel = "Close"
        closeButton.accessibilityIdentifier = "ShareCloseButton"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        closeButton.setContentHuggingPriority(.required, for: .horizontal)

        headingLabel.text = "Review recipe"
        headingLabel.font = UIFont.preferredFont(forTextStyle: .headline)
        headingLabel.textColor = .label
        headingLabel.adjustsFontForContentSizeCategory = true

        saveButton.setTitle("✓ Save", for: .normal)
        saveButton.titleLabel?.font = UIFont.preferredFont(forTextStyle: .headline)
        saveButton.backgroundColor = accent.withAlphaComponent(0.16)
        saveButton.setTitleColor(accent, for: .normal)
        saveButton.tintColor = accent
        saveButton.layer.cornerRadius = 10
        saveButton.layer.masksToBounds = true
        saveButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
        saveButton.accessibilityIdentifier = "ShareSaveButton"
        saveButton.addTarget(self, action: #selector(saveTapped), for: .touchUpInside)
        saveButton.setContentHuggingPriority(.required, for: .horizontal)

        topBar.addArrangedSubview(closeButton)
        topBar.addArrangedSubview(headingLabel)
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        topBar.addArrangedSubview(spacer)
        topBar.addArrangedSubview(saveButton)
        addSubview(topBar)

        // Scrollable form (small sheets + large text must never clip).
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        stack.axis = .vertical
        stack.spacing = 10
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 12, left: 0, bottom: 8, right: 0)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        styleCaption(titleCaption, text: "Title")
        titleField.borderStyle = .roundedRect
        titleField.font = UIFont.preferredFont(forTextStyle: .body)
        titleField.textColor = .label
        titleField.adjustsFontForContentSizeCategory = true
        titleField.autocapitalizationType = .sentences
        titleField.accessibilityLabel = "Title"
        titleField.accessibilityIdentifier = "ShareTitleField"
        titleField.addTarget(self, action: #selector(fieldChanged), for: .editingChanged)

        styleCaption(servingsCaption, text: "Servings")
        servingsRow.axis = .horizontal
        servingsRow.alignment = .center
        servingsRow.spacing = 10
        servingsStepper.minimumValue = 1
        servingsStepper.maximumValue = 24
        servingsStepper.stepValue = 1
        servingsStepper.accessibilityLabel = "Servings"
        servingsStepper.accessibilityIdentifier = "ShareServingsStepper"
        servingsStepper.addTarget(self, action: #selector(stepperChanged), for: .valueChanged)
        servingsField.borderStyle = .roundedRect
        servingsField.font = UIFont.preferredFont(forTextStyle: .body)
        servingsField.textColor = .label
        servingsField.adjustsFontForContentSizeCategory = true
        servingsField.keyboardType = .decimalPad
        servingsField.textAlignment = .center
        servingsField.accessibilityLabel = "Servings"
        servingsField.accessibilityIdentifier = "ShareServingsField"
        servingsField.addTarget(self, action: #selector(fieldChanged), for: .editingChanged)
        servingsField.addTarget(self, action: #selector(servingsFieldCommitted), for: .editingDidEnd)
        servingsField.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            servingsField.widthAnchor.constraint(equalToConstant: 72),
        ])
        servingsRow.addArrangedSubview(servingsStepper)
        servingsRow.addArrangedSubview(servingsField)

        styleCaption(ingredientsCaption, text: "Ingredients")
        styleTextView(ingredientsView, identifier: "ShareIngredientsView", height: 120)
        ingredientsView.accessibilityLabel = "Ingredients"

        styleCaption(stepsCaption, text: "Steps")
        styleTextView(stepsView, identifier: "ShareStepsView", height: 140)
        stepsView.accessibilityLabel = "Steps"

        styleCaption(sourceCaption, text: "Source")
        sourceLabel.font = UIFont.preferredFont(forTextStyle: .footnote)
        sourceLabel.textColor = .secondaryLabel // explicit secondary text
        sourceLabel.numberOfLines = 1
        sourceLabel.lineBreakMode = .byTruncatingMiddle
        sourceLabel.adjustsFontForContentSizeCategory = true
        sourceLabel.accessibilityIdentifier = "ShareSourceLabel"

        [titleCaption, titleField,
         servingsCaption, servingsRow,
         ingredientsCaption, ingredientsView,
         stepsCaption, stepsView,
         sourceCaption, sourceLabel].forEach(stack.addArrangedSubview)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 8),
            topBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            topBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

            scrollView.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            scrollView.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -8),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])
    }

    private func styleCaption(_ label: UILabel, text: String) {
        label.text = text
        label.font = UIFont.preferredFont(forTextStyle: .footnote)
        label.textColor = .secondaryLabel
        label.adjustsFontForContentSizeCategory = true
    }

    private func styleTextView(_ tv: UITextView, identifier: String, height: CGFloat) {
        tv.font = UIFont.preferredFont(forTextStyle: .body)
        tv.textColor = .label // explicit primary text
        tv.adjustsFontForContentSizeCategory = true
        tv.backgroundColor = .secondarySystemBackground
        tv.layer.cornerRadius = 10
        tv.layer.masksToBounds = true
        tv.isScrollEnabled = true
        tv.delegate = self
        tv.accessibilityIdentifier = identifier
        tv.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tv.heightAnchor.constraint(equalToConstant: height),
        ])
    }

    private static func servingsText(_ s: Double) -> String {
        s.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(s)) : String(s)
    }

    private func refreshSaveEnabled() {
        setSaveEnabled(isSavable)
    }

    // MARK: - Actions

    @objc private func closeTapped() {
        delegate?.reviewFormDidTapClose(self)
    }

    @objc private func saveTapped() {
        delegate?.reviewFormDidTapSave(self)
    }

    @objc private func fieldChanged() {
        if servingsField.isFirstResponder { servingsTouched = true }
        refreshSaveEnabled()
        delegate?.reviewFormDidChange(self)
    }

    @objc private func stepperChanged() {
        servingsTouched = true
        servingsField.text = Self.servingsText(servingsStepper.value)
        refreshSaveEnabled()
        delegate?.reviewFormDidChange(self)
    }

    @objc private func servingsFieldCommitted() {
        let raw = (servingsField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let d = Self.parseServings(raw) {
            let clamped = min(max(d, 1), 24)
            servingsTouched = true
            servingsStepper.value = clamped
            servingsField.text = Self.servingsText(clamped)
        } else {
            servingsField.text = Self.servingsText(servingsStepper.value)
        }
        refreshSaveEnabled()
        delegate?.reviewFormDidChange(self)
    }
}

// MARK: - UITextViewDelegate

extension ShareReviewFormView: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        delegate?.reviewFormDidChange(self)
    }
}
#endif
