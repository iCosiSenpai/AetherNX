import AVFoundation
import SwiftUI
import UIKit
import VisionKit

// The camera reads the QR code the Mac shows beside its pairing code (docs/companion.md, Pairing by QR). Where the camera is missing, refused or
// not supported (the Simulator), the sheet says so and the code is typed instead: the Mac page keeps that path, so nothing needs the camera.

/// The QR scanner, once, for one code: the first QR code it reads is handed over and the scanner stops.
struct CodeScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    /// Whether this device can scan at all (the Simulator cannot). `isAvailable` is about the person's permission and Screen Time, not the
    /// device: `ScanSheet` asks for it after the permission, so a refused camera is not told as a missing one.
    static var isSupported: Bool { DataScannerViewController.isSupported }
    static var isAllowed: Bool { DataScannerViewController.isAvailable }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
                                                recognizesMultipleItems: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        guard !scanner.isScanning else { return }
        try? scanner.startScanning()
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onCode: (String) -> Void
        private var delivered = false

        init(onCode: @escaping (String) -> Void) {
            self.onCode = onCode
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            deliver(addedItems)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            deliver([item])
        }

        private func deliver(_ items: [RecognizedItem]) {
            guard !delivered else { return }
            for case .barcode(let code) in items {
                guard let payload = code.payloadStringValue else { continue }
                delivered = true
                onCode(payload)
                return
            }
        }
    }
}

/// The camera sheet: asks for the camera once, reads the QR code, and says in words what keeps it from reading. `onCode` gets the code's text
/// as the QR code holds it; the caller reads it (LinkPairingLink.read) and says what it means.
struct ScanSheet: View {
    let onCode: (String) -> Void
    /// The person would rather type the code: the caller takes them where it is typed, once this sheet is gone (the Mac page is already there).
    var onType: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var access: Access = .checking

    private enum Access: Equatable {
        case checking, ready, refused, unsupported
    }

    var body: some View {
        NavigationStack {
            Group {
                switch access {
                case .checking:
                    ProgressView()
                case .ready:
                    ZStack(alignment: .bottom) {
                        CodeScanner(onCode: { text in
                            onCode(text)
                            dismiss()
                        })
                        .ignoresSafeArea()
                        Text("Point the camera at the QR code on the Mac.")
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.bottom, 28)
                    }
                case .refused:
                    fallback(String(localized: "Camera access is off for AetherNX, so the code cannot be scanned. Turn it on in Settings, or type the code the Mac shows."), openSettings: true)
                case .unsupported:
                    fallback(String(localized: "This device has no camera that reads codes here. Type the code the Mac shows: it is on the Mac's screen beside the QR code."), openSettings: false)
                }
            }
            .navigationTitle("Scan the Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .task { await checkAccess() }
    }

    private func fallback(_ text: String, openSettings: Bool) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(text)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            if openSettings, let url = URL(string: UIApplication.openSettingsURLString) {
                Button("Open Settings") { openURL(url) }
                    .buttonStyle(ThemedButtonStyle())
            }
            Button("Type the Code Instead") {
                onType()
                dismiss()
            }
                .buttonStyle(ThemedButtonStyle(role: .primary))
        }
        .padding(28)
        .frame(maxWidth: 420)
    }

    private func checkAccess() async {
        guard CodeScanner.isSupported else {
            access = .unsupported
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            access = CodeScanner.isAllowed ? .ready : .refused
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            access = granted && CodeScanner.isAllowed ? .ready : .refused
        default:
            access = .refused
        }
    }
}
