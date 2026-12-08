import AVFoundation
import SwiftUI
import Vision
import VisionKit

struct BarcodeScannerSheet: View {
    @Environment(\.ainsiTheme) private var theme
    let onCode: (String) -> Void

    private enum Camera { case checking, scanning, denied, unavailable }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.openURL) private var openURL
    @State private var camera = Camera.checking
    @State private var digits = ""
    @State private var finished = false
    @FocusState private var enteringCode: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: MainTabLayout.gap) {
                    cameraPanel
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Barcode number").font(.headline)
                        TextField("Digits below the bars", text: $digits)
                            .font(.title3.monospacedDigit())
                            .keyboardType(.numberPad)
                            .focused($enteringCode)
                            .accessibilityIdentifier("barcode.input")
                            .padding(12)
                            .background(theme.bg, in: RoundedRectangle(cornerRadius: 14))
                            .onSubmit { submit(digits) }
                        if !digits.isEmpty && BarcodeCode.validated(digits) == nil {
                            Text("Check the digits, including any leading zeros.")
                                .font(.footnote).foregroundStyle(theme.muted)
                        }
                        Button { submit(digits) } label: {
                            Text("Look up product").font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 28)
                        }
                        .ainsiActionStyle(prominent: true)
                        .controlSize(.large)
                        .disabled(BarcodeCode.validated(digits) == nil || finished)
                        .accessibilityIdentifier("barcode.lookup")
                    }.panel()
                    Text("New lookups send the code to Open Food Facts.")
                        .font(.footnote).foregroundStyle(theme.muted)
                    BarcodeAnalysisPreference()
                }.padding(.vertical, MainTabLayout.top)
            }
            .scrollDismissesKeyboard(.interactively)
            .mainTabPage()
            .navigationTitle("Scan barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { finished = true; dismiss() }
                        .accessibilityIdentifier("barcode.cancel")
                }
                if enteringCode {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { enteringCode = false }
                            .accessibilityIdentifier("barcode.done")
                    }
                }
            }
            .task(id: scenePhase) {
                guard scenePhase == .active, !finished else { return }
                guard DataScannerViewController.isSupported,
                      UIImagePickerController.isSourceTypeAvailable(.camera) else {
                    camera = .unavailable
                    return
                }
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                guard !Task.isCancelled else { return }
                if !granted { camera = AVCaptureDevice.authorizationStatus(for: .video) == .restricted ? .unavailable : .denied }
                else { camera = DataScannerViewController.isAvailable ? .scanning : .unavailable }
            }
            .onDisappear { finished = true }
        }
        .tint(theme.accent)
    }

    @ViewBuilder private var cameraPanel: some View {
        switch camera {
        case .checking:
            ProgressView("Preparing camera…").frame(maxWidth: .infinity)
        case .scanning:
            if enteringCode {
                Button("Resume scanning", systemImage: "barcode.viewfinder") { enteringCode = false }
                    .ainsiActionStyle()
            } else if scenePhase == .active && !finished {
                LiveBarcodeCamera(onCode: { code in
                    guard !enteringCode, scenePhase == .active else { return }
                    submit(code)
                }, onFailure: { camera = .unavailable })
                    .frame(height: verticalSizeClass == .compact ? 160 : 252)
                    .clipShape(RoundedRectangle(cornerRadius: 24))
                Text("Scan a barcode or GS1 product QR code.")
                    .font(.subheadline).foregroundStyle(theme.muted)
            }
        case .denied, .unavailable:
            VStack(alignment: .leading, spacing: 10) {
                Label(camera == .denied ? "Camera access is off" : "Enter the barcode manually",
                      systemImage: "barcode.viewfinder").font(.headline)
                if camera == .denied {
                    Text("Allow camera access in Settings to scan, or enter the number below.")
                        .font(.subheadline).foregroundStyle(theme.muted)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }.ainsiActionStyle()
                }
            }
        }
    }

    private func submit(_ raw: String) {
        guard !finished, let code = BarcodeCode.validated(raw) else { return }
        finished = true
        enteringCode = false
        onCode(code)
        dismiss()
    }
}

private struct LiveBarcodeCamera: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        // UPC-A is reported as EAN-13 with a leading zero.
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean8, .ean13, .qr])],
            // A marketing QR alongside the EAN mustn't block the product scan.
            recognizesMultipleItems: true, isHighFrameRateTrackingEnabled: false,
            isGuidanceEnabled: false, isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        Task { @MainActor [weak scanner] in
            guard let scanner, scanner.delegate != nil else { return }
            do { try scanner.startScanning() } catch { onFailure() }
        }
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.delegate = nil
        controller.stopScanning()
    }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var parent: LiveBarcodeCamera
        init(parent: LiveBarcodeCamera) { self.parent = parent }

        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for case .barcode(let barcode) in addedItems {
                guard let raw = barcode.payloadStringValue, let code = BarcodeCode.validated(raw) else { continue }
                scanner.delegate = nil
                scanner.stopScanning()
                parent.onCode(code)
                return
            }
        }

        func dataScanner(_ scanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            parent.onFailure()
        }
    }
}


struct BarcodeAnalysisPreference: View {
    @Environment(\.ainsiTheme) private var theme
    @AppStorage("barcodeAutoFill") private var autoFill: Bool?
    var showsPanel = true

    var body: some View {
        if showsPanel {
            preference.panel()
        } else {
            preference
        }
    }

    private var preference: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Fill missing nutrients automatically", isOn: Binding(get: { autoFill ?? false }, set: { autoFill = $0 }))
                .font(.subheadline.bold()).accessibilityIdentifier("barcode.autoFill")
            Text("When signed in, this sends the product name, ingredients, serving and nutrition to OpenAI after each scan.")
                .font(.footnote).foregroundStyle(theme.muted)
        }
    }
}
