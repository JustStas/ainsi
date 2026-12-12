import AVFoundation
import SwiftUI
import Vision
import VisionKit

// VisionKit owns the camera session. Change only the rear LED, and release
// the configuration lock immediately so scanning and autofocus can continue.
@MainActor @Observable final class BarcodeTorch {
    private(set) var isOn = false
    private(set) var isAvailable = true
    private(set) var failed = false
    private let setPower: (Bool) throws -> Void
    private var observations: [NSKeyValueObservation] = []

    init(setPower: @escaping (Bool) throws -> Void) {
        self.setPower = setPower
    }

    static func backCamera() -> BarcodeTorch? {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              device.hasTorch else { return nil }
        let torch = BarcodeTorch { on in
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            let mode: AVCaptureDevice.TorchMode = on ? .on : .off
            guard device.isTorchModeSupported(mode), !on || device.isTorchAvailable else {
                throw AVError(.torchLevelUnavailable)
            }
            device.torchMode = mode
        }
        // iOS can temporarily take the torch away, for example when the device gets hot.
        torch.isAvailable = device.isTorchAvailable
        torch.observations = [
            device.observe(\.isTorchAvailable) { [weak torch] device, _ in
                Task { @MainActor in
                    torch?.isAvailable = device.isTorchAvailable
                    if !device.isTorchAvailable { torch?.turnOff() }
                }
            },
            device.observe(\.torchMode) { [weak torch] device, _ in
                Task { @MainActor in
                    if device.torchMode == .off { torch?.isOn = false }
                }
            }
        ]
        return torch
    }

    func toggle() {
        guard isAvailable || isOn else { return }
        do {
            try setPower(!isOn)
            isOn.toggle()
            failed = false
        } catch {
            failed = true
        }
    }

    func turnOff() {
        if isOn { toggle() }
        if !isOn { failed = false }
    }
}

struct BarcodeScannerSheet: View {
    @Environment(\.ainsiTheme) private var theme
    let onCode: (String) -> Void

    private enum Camera { case checking, scanning, denied, unavailable }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.openURL) private var openURL
    @State private var camera = Camera.checking
    @State private var torch: BarcodeTorch?
    #if DEBUG && targetEnvironment(simulator)
    private var simulatedScanner: Bool {
        UserDefaults.standard.string(forKey: "testDiary") != nil && UserDefaults.standard.bool(forKey: "testBarcodeTorch")
    }
    #endif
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
                    Button("Cancel") {
                        torch?.turnOff()
                        finished = true
                        dismiss()
                    }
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
                guard scenePhase == .active, !finished else {
                    torch?.turnOff()
                    return
                }
                #if DEBUG && targetEnvironment(simulator)
                if simulatedScanner {
                    if torch == nil { torch = BarcodeTorch { _ in } }
                    camera = .scanning
                    return
                }
                #endif
                guard DataScannerViewController.isSupported,
                      UIImagePickerController.isSourceTypeAvailable(.camera) else {
                    camera = .unavailable
                    return
                }
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                guard !Task.isCancelled else { return }
                if !granted { camera = AVCaptureDevice.authorizationStatus(for: .video) == .restricted ? .unavailable : .denied }
                else if DataScannerViewController.isAvailable {
                    if torch == nil { torch = .backCamera() }
                    camera = .scanning
                } else { camera = .unavailable }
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
                preview
                    .frame(height: verticalSizeClass == .compact ? 160 : 252)
                    .clipShape(RoundedRectangle(cornerRadius: 24))
                    .overlay(alignment: .topTrailing) {
                        if let torch, torch.isAvailable || torch.isOn {
                            torchButton(torch).padding(12)
                        }
                    }
                    .onDisappear { torch?.turnOff() }
                if torch?.failed == true {
                    Text("Couldn’t switch the flashlight. Try again.")
                        .font(.footnote).foregroundStyle(theme.muted)
                }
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

    @ViewBuilder private var preview: some View {
        #if DEBUG && targetEnvironment(simulator)
        if simulatedScanner { Color(white: 0.18) } else { liveCamera }
        #else
        liveCamera
        #endif
    }

    private var liveCamera: some View {
        LiveBarcodeCamera(torch: torch, onCode: { code in
            guard !enteringCode, scenePhase == .active else { return }
            submit(code)
        }, onFailure: { camera = .unavailable })
    }

    private func torchButton(_ torch: BarcodeTorch) -> some View {
        Button { torch.toggle() } label: {
            Image(systemName: torch.isOn ? "flashlight.on.fill" : "flashlight.off.fill")
                .font(.title2)
                .foregroundStyle(torch.isOn ? Color.black : .white)
                .frame(width: 46, height: 46)
                .background(torch.isOn ? Color.yellow : .black.opacity(0.72), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("barcode.torch")
        .accessibilityLabel("Flashlight")
        .accessibilityValue(torch.isOn ? "On" : "Off")
        .sensoryFeedback(.selection, trigger: torch.isOn)
    }

    private func submit(_ raw: String) {
        guard !finished, let code = BarcodeCode.validated(raw) else { return }
        torch?.turnOff()
        finished = true
        enteringCode = false
        onCode(code)
        dismiss()
    }
}

private struct LiveBarcodeCamera: UIViewControllerRepresentable {
    let torch: BarcodeTorch?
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
        coordinator.parent.torch?.turnOff()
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
                parent.torch?.turnOff()
                scanner.delegate = nil
                scanner.stopScanning()
                parent.onCode(code)
                return
            }
        }

        func dataScanner(_ scanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            parent.torch?.turnOff()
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
