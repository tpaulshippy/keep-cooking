// Keep Cooking — Lane 4 Shop: barcode scanner via AVFoundation
// Real AVCaptureSession scanner (AVCaptureMetadataOutput ean13/ean8/upce)
// with manual entry fallback. Contract: the view reports a scanned string
// (EAN/UPC digits) via onScan. Camera permission is requested on appear;
// denied/restricted states fall back to manual entry.

import SwiftUI
import AVFoundation

/// Barcode scanner sheet. Shows the live camera preview when authorized,
/// otherwise (or alongside) a manual entry field. `onScan` fires once per
/// distinct scanned code and for manual entries.
public struct BarcodeScannerStub: View {
    var onScan: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var manualCode: String = ""
    @State private var permission: String = BarcodeScannerStub.cameraPermission()
    @State private var lastCode: String = ""
    @State private var showDeniedHint = false

    public init(onScan: @escaping (String) -> Void) {
        self.onScan = onScan
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if permission == "authorized" {
                    BarcodePreviewView(onCode: handleCode)
                        .frame(height: 280)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(.secondary.opacity(0.4), lineWidth: 1)
                        }
                    if !lastCode.isEmpty {
                        Text("Scanned: \(lastCode)")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(.quaternary)
                        .frame(height: 180)
                        .overlay {
                            VStack(spacing: 8) {
                                Image(systemName: "barcode.viewfinder")
                                    .font(.system(size: 48))
                                    .foregroundStyle(.secondary)
                                Text("Camera: \(permission)")
                                    .font(.caption).foregroundStyle(.secondary)
                                if showDeniedHint {
                                    Text("Allow camera access in Settings to scan, or enter the code below.")
                                        .font(.caption).foregroundStyle(.secondary)
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal)
                                } else {
                                    Button("Enable camera") { requestAccess() }
                                        .font(.subheadline)
                                }
                            }
                        }
                }
                TextField("Enter barcode manually", text: $manualCode)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.numberPad)
                    .accessibilityIdentifier("barcode-manual-field")
                Button("Use this code") {
                    let code = manualCode.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !code.isEmpty else { return }
                    onScan(code)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(manualCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("barcode-use-code")
                Spacer()
            }
            .padding()
            .navigationTitle("Scan barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                if permission == "not determined" { requestAccess() }
                else if permission == "denied" || permission == "restricted" { showDeniedHint = true }
            }
        }
    }

    private func handleCode(_ code: String) {
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty, c != lastCode else { return }
        lastCode = c
        onScan(c)
        dismiss()
    }

    private func requestAccess() {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
                permission = BarcodeScannerStub.cameraPermission()
                showDeniedHint = !granted
            }
        }
    }

    // MARK: AVFoundation seam

    /// Current camera authorization state as a display string.
    static func cameraPermission() -> String {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return "authorized"
        case .notDetermined: return "not determined"
        case .denied: return "denied"
        case .restricted: return "restricted"
        @unknown default: return "unknown"
        }
    }

    /// Live-scan wiring point: capture session emitting EAN-13 / EAN-8 /
    /// UPC-E codes. Returns nil when camera access is unavailable.
    static func makeCaptureSession() -> AVCaptureSession? {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return nil }
        let session = AVCaptureSession()
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return nil }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return nil }
        session.addOutput(output)
        output.metadataObjectTypes = [.ean13, .ean8, .upce]
        return session
    }
}

// MARK: - Live preview (UIViewControllerRepresentable)

private struct BarcodePreviewView: UIViewControllerRepresentable {
    var onCode: (String) -> Void

    func makeUIViewController(context: Context) -> BarcodePreviewController {
        BarcodePreviewController(onCode: onCode)
    }

    func updateUIViewController(_ uiViewController: BarcodePreviewController, context: Context) {}
}

private final class BarcodePreviewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let onCode: (String) -> Void
    private var session: AVCaptureSession?
    private var previewLayer: AVCaptureVideoPreviewLayer?
    /// Dedicated serial queue for ALL capture-session work (configuration,
    /// startRunning/stopRunning, metadata callbacks). The main thread only
    /// attaches the preview layer and publishes UI state.
    private static let sessionQueue = DispatchQueue(label: "com.keepcooking.barcodescanner")

    init(onCode: @escaping (String) -> Void) {
        self.onCode = onCode
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        Self.sessionQueue.async { [weak self] in
            guard let session = BarcodeScannerStub.makeCaptureSession() else { return }
            if let output = session.outputs.compactMap({ $0 as? AVCaptureMetadataOutput }).first,
               let strongSelf = self {
                output.setMetadataObjectsDelegate(strongSelf, queue: Self.sessionQueue)
            }
            session.startRunning()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.session == nil else { return }
                self.session = session
                let preview = AVCaptureVideoPreviewLayer(session: session)
                preview.videoGravity = .resizeAspectFill
                preview.frame = self.view.bounds
                self.previewLayer?.removeFromSuperlayer()
                self.previewLayer = preview
                self.view.layer.addSublayer(preview)
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let session {
            Self.sessionQueue.async { session.stopRunning() }
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput,
                        didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        for obj in metadataObjects.compactMap({ $0 as? AVMetadataMachineReadableCodeObject }) {
            if [.ean13, .ean8, .upce].contains(obj.type),
               let code = obj.stringValue, !code.isEmpty {
                // Callback arrives on sessionQueue: hop back to the main
                // thread for UI state (lastCode/dismiss live there).
                let callback = onCode
                DispatchQueue.main.async { callback(code) }
                return
            }
        }
    }
}
