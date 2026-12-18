import Foundation
import AVFoundation
import SwiftUI
import PhotosUI
import ImageIO
import OSLog

extension Binding where Value == [FoodDraft] {
    // SwiftUI can still read a focused field while its row is leaving the screen.
    // Resolve by identity, never by the position a row used to occupy.
    func editor(for snapshot: FoodDraft) -> Binding<FoodDraft> {
        Binding<FoodDraft>(
            get: { wrappedValue.first { $0.id == snapshot.id } ?? snapshot },
            set: { updated in
                guard updated.id == snapshot.id,
                      let index = wrappedValue.firstIndex(where: { $0.id == snapshot.id }) else { return }
                wrappedValue[index] = updated
            }
        )
    }
}

struct CaptureMealRequest: Equatable {
    enum Input { case camera, barcode }
    let id = UUID()
    let store: CaptureDraftStore
    let restoresDraft: Bool
    var input: Input? = nil
}

@MainActor private func reportAnalysisProgress(_ stage: String, count: Int, nutritionProgress: Int, id: UUID) {
    let message = count > 0 ? "\(count) \(count == 1 ? "food" : "foods") · \(stage)" : stage
    let step: Int
    if stage.hasPrefix("Checking") { step = 95 }
    else if stage.hasPrefix("Calculating") { step = 40 + nutritionProgress * 54 / 100 }
    else if count > 0 { step = 35 }
    else if stage.hasPrefix("Reading nutrition") { step = 25 }
    else if stage.hasPrefix("Searching") { step = 15 }
    else { step = 8 }
    AnalysisBackground.shared.update(id: id, message: message, step: step, total: 100)
    AnalysisLive.update(id: id, stage: stage, count: count)
}

// The correction belongs to the editor, not the short-lived comment sheet.
// Home retains this same editor when a saved entry is minimized.
@MainActor @Observable final class CaptureWork {
    var session: CaptureSession
    var previous: (before: FoodDraft, after: FoodDraft, summary: String)?
    private(set) var request: FoodCorrection?
    private(set) var failure: String?
    private(set) var stage = ""
    private(set) var name = ""
    private var runID: UUID?
    private var task: Task<Void, Never>?
    private let pause = AnalysisPause()
    var updating: Bool { runID != nil }

    init(_ session: CaptureSession) { self.session = session }

    func start(_ correction: FoodCorrection, saved: Bool, country: String, checkpoint: @escaping () -> Void) {
        guard !updating else { return }
        let id = UUID()
        runID = id
        request = correction
        failure = nil
        stage = "Updating the food…"
        name = correction.current.name
        task = Task {
            do {
                try await AnalysisDiagnostics.track(.correction, preferred: FoodAnalysisPreferences.current().model) { @MainActor in
                    let result = try await AnalysisPause.$current.withValue(pause) {
                        let result = try await analyze(correction, saved: saved, country: country, id: id)
                        try await AnalysisPause.checkpoint()
                        return result
                    }
                    guard runID == id else { throw CancellationError() }
                    AnalysisDiagnostics.step(.applying)
                    try apply(result, to: correction)
                }
                guard runID == id else { return }
                finish(success: true)
                checkpoint()
                if UIApplication.shared.applicationState == .active {
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7)
                }
            } catch {
                guard runID == id else { return }
                failure = error.localizedDescription
                finish(success: false)
            }
        }
        AnalysisBackground.shared.begin(id: id, message: stage, total: 100, onExpiration: {
            if self.runID == id, UIApplication.shared.applicationState != .active { self.pause.pause() }
        }, onFallback: {
            if self.runID == id { AnalysisLive.start(id: id) }
        })
    }

    func resume() { pause.resume() }

    func cancel() {
        task?.cancel()
        finish(success: false)
    }

    private func finish(success: Bool) {
        if let id = runID {
            AnalysisLive.end(id: id, success: success)
            AnalysisBackground.shared.finish(id: id, success: success)
        }
        runID = nil
        task = nil
        pause.resume()
        if success { request = nil }
    }

    private func analyze(_ correction: FoodCorrection, saved: Bool, country: String, id: UUID) async throws -> Analysis {
        #if DEBUG
        if CorrectionFixture.enabled {
            if UserDefaults.standard.bool(forKey: "testSlowCorrection") {
                try await Task.sleep(for: .seconds(11))
            }
            return Analysis(items: [CorrectionFixture.wrap(corrected: true)], summary: "Updated the tortilla.")
        }
        #endif
        return try await Analyzer.analyze(images: session.photos.map(\.jpeg),
            note: saved ? correction.current.name : session.note,
            restaurant: saved ? correction.current.restaurant : session.restaurant,
            country: country, city: session.city, website: session.website, correction: correction,
            preview: { names in
                guard self.runID == id, let name = names.first, !name.isEmpty else { return }
                self.name = name
            }, progress: { stage, percent in
                guard self.runID == id else { return }
                self.stage = stage
                reportAnalysisProgress(stage, count: 1, nutritionProgress: percent, id: id)
            })
    }

    private func apply(_ result: Analysis, to request: FoodCorrection) throws {
        guard let index = session.drafts.firstIndex(where: { $0.id == request.current.id }),
              result.items.count == 1, let item = result.items.first,
              let updated = session.drafts[index].corrected(with: item, request: request, quantityChanged: result.quantityChanged) else {
            throw CorrectionError()
        }
        previous = (session.drafts[index], updated, session.summary)
        session.drafts[index] = updated
        session.summary = session.drafts.count == 1 ? result.summary : ""
    }
}

struct Capture: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var noteFocused: Bool
    @ScaledMetric(relativeTo: .caption) private var macroWidth: CGFloat = 72
    let day: String
    let manual: Bool
    let editing: Food?
    let reusing: Food?
    let shared: Bool
    let embedded: Bool
    let barcode: String?
    let mealRequest: CaptureMealRequest?
    @State private var keyboardVisible = false
    @State private var showingBarcodeScanner = false
    @State private var pendingBarcode: String?
    @State private var scannedBarcode: BarcodeCode?
    @State private var barcodeProblem: String?
    @State private var readingLabel = false
    @State private var barcodeAttempt = 0
    @State private var cachedBarcode = false
    private enum ConsentRequest: Identifiable {
        case meal(ObjectIdentifier)
        case nutrients(UUID, autoFill: Bool)
        var id: String {
            switch self {
            case .meal: "meal"
            case .nutrients(let id, _): id.uuidString
            }
        }
    }
    @State private var pendingConsent: ConsentRequest?
    @State private var qualityRequest: FoodDraft?
    @State private var failedQualityID: UUID?
    let onAddToSelection: (([Food]) -> Void)?
    private let onManualSave: (([Food]) -> Void)?
    let onClose: (() -> Void)?
    let onDatePinned: ((Bool) -> Void)?
    let onLoggedDay: ((String) -> Void)?
    let onSaved: (() -> Void)?

    @EnvironmentObject private var store: Diary
    @ObservedObject private var auth = Auth.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandedFood: UUID?
    @State private var correcting: FoodDraft?
    @State private var cameraImage: UIImage?
    @State private var selected: [PhotosPickerItem] = []
    @State private var loadingPhotos = false
    @State private var photoLoadID = UUID()
    @State private var analysisID = UUID()
    @State private var analysisPause = AnalysisPause()
    @State private var analysisProgress = ""
    @State private var previewNames: [String] = []
    @State private var previewPhoto: CapturePhoto?
    @State private var removedPhoto: (photo: CapturePhoto, index: Int)?
    @AccessibilityFocusState private var focusedPhoto: UUID?
    @AccessibilityFocusState private var undoPhotoFocused: Bool
    @AppStorage("foodRegion") private var preferredCountry = "GB"
    @State private var pickingRegion = false
    @State private var pickingPlace = false
    @State private var showingCamera = false
    @State private var showingLogin = false
    private struct ManualEntry: Identifiable {
        let id = UUID()
        let store: CaptureDraftStore?
        let draft: CaptureDraft
    }
    @State private var manualEntry: ManualEntry?
    private var showingManual: Bool { manualEntry != nil }
    @State private var saveWarning: FoodSaveWarning?
    @State private var foodList: RecentFoodsSheet.Request?
    @State private var showingFavorites = false
    @State private var shortcutPresented = false
    @State private var showingPrivacy = false
    @State private var showingRestaurant = false
    @State private var confirmingDelete = false
    @State private var error: String?
    private struct AnalysisIssue {
        let message: String
        var interrupted = false
    }
    @State private var analysisIssue: AnalysisIssue?
    @State private var diagnostics: DiagnosticReport?
    @State private var sharedFood: ShareAttachment?
    private static let analysisLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Ainsi", category: "MealAnalysis")
    @State private var task: Task<Void, Never>?

    private enum Recovery { case unchecked, ready, offered, unreadable }
    @State private var recovery = Recovery.unchecked
    @State private var lastStored: CaptureDraft?
    @State private var work: CaptureWork
    private var session: CaptureSession {
        get { work.session }
        nonmutating set { work.session = newValue }
    }
    private let onMinimize: ((CaptureWork) -> Void)?
    @State private var mealStore: CaptureDraftStore?
    // A new Add tab request must not cancel a correction in a different draft.
    @State private var parkedUpdates: [URL: (work: CaptureWork, original: CaptureDraft)] = [:]
    @State private var queuedMeal: CaptureMealRequest?
    @State private var switchAfterAnalysis: CaptureMealRequest?
    @State private var showingLibrary = false
    @State private var cameraDenied = false
    @State private var manualPlace = false
    @State private var canRetryLookup = false
    @FocusState private var restaurantFocused: Bool
    @AccessibilityFocusState private var analyzeFocused: Bool
    @AppStorage("barcodeAutoFill") private var autoFill: Bool?
    @State private var chooseAutoFill = false
    @State private var pickingDay = false
    @State private var confirmingDiscard = false
    @State private var confirmingBack = false
    @State private var confirmingClose = false
    @State private var pendingWrite: Task<Void, Never>?
    @State private var draftWriteFailed = false

    init(day: String, manual: Bool, editing: Food? = nil, reusing: Food? = nil, shared: Bool = false,
         repeating: [Food] = [], embedded: Bool = false, barcode: String? = nil,
         mealRequest: CaptureMealRequest? = nil,
         resumedWork: CaptureWork? = nil, onMinimize: ((CaptureWork) -> Void)? = nil,
         initialName: String = "", onAddToSelection: (([Food]) -> Void)? = nil,
         onManualSave: (([Food]) -> Void)? = nil,
         onClose: (() -> Void)? = nil, onDatePinned: ((Bool) -> Void)? = nil, onLoggedDay: ((String) -> Void)? = nil, onSaved: (() -> Void)? = nil) {
        self.day = day
        self.manual = manual
        self.editing = editing
        self.reusing = reusing ?? repeating.first
        self.shared = shared
        self.onAddToSelection = onAddToSelection
        self.onManualSave = onManualSave
        self.onClose = onClose
        self.onDatePinned = onDatePinned
        self.embedded = embedded
        self.barcode = barcode
        self.mealRequest = mealRequest
        self.onLoggedDay = onLoggedDay
        self.onSaved = onSaved
        var initial = CaptureSession()
        // A presented editor owns its destination even if the dashboard rolls over at midnight.
        if !embedded { initial.select(day) }
        if let editing { initial.drafts = [FoodDraft(editing)] }
        else if manual { initial.drafts = [FoodDraft(Food(name: initialName))] }
        else { initial.drafts = RecentFoods.repeatDrafts(reusing.map { [$0] } ?? repeating) }
        _initialDrafts = State(initialValue: initial.drafts)
        _work = State(initialValue: resumedWork ?? CaptureWork(initial))
        self.onMinimize = onMinimize
    }

    private var reviewing: Bool { !session.drafts.isEmpty }
    // The expanded budget and validation message can exceed the height left by the keyboard.
    private var scrollReviewActions: Bool { !work.updating && task == nil && typeSize.isAccessibilitySize && (reviewing || keyboardVisible) }
    private var orderReview: Bool {
        (embedded || reusing != nil) && (session.drafts.usesOrderReview || session.drafts.count > 1)
    }
    private var newManual: Bool { manual && editing == nil && session.drafts.count == 1 }
    private var canPickDay: Bool {
        !needsRecovery && onAddToSelection == nil && !work.updating && task == nil
    }
    private var reviewAnimation: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.22) }
    private var loggingDay: String { session.destination(for: day) }
    private var country: String { session.draftCountry ?? preferredCountry }
    private var hasSheetChanges: Bool {
        !embedded && (work.updating || loggingDay != day || session.drafts != initialDrafts || !session.photos.isEmpty || !session.note.isEmpty || loadingPhotos || !selected.isEmpty || cameraImage != nil || task != nil)
    }
    @State private var initialDrafts: [FoodDraft]
    private var needsRecovery: Bool { (embedded || barcode != nil) && recovery != .ready }
    private var draftStore: CaptureDraftStore? {
        if let barcode { return try? store.captureDraftStore.label(for: barcode) }
        return mealStore
    }
    private var hasInput: Bool { !session.photos.isEmpty || (barcode == nil && !session.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }

    private var title: String {
        if work.updating { return "Correct food" }
        if task != nil { return barcode == nil ? "Review meal" : "Review product" }
        if barcode != nil { return reviewing ? "Review product" : readingLabel ? "Nutrition label" : "Barcode" }
        if editing != nil { return "Edit food" }
        if shared { return "Shared food" }
        if session.drafts.count > 1 { return "Review meal" }
        if reusing != nil { return "Review food" }
        if manual { return "Manual entry" }
        return reviewing ? "Review meal" : "Add food"
    }

    var body: some View {
        NavigationStack {
            // Keep controls out of the save button's hit area, including
            // while the keyboard moves. The action itself retains its glass style.
            VStack(spacing: 0) {
                content
                    .scrollDismissesKeyboard(.interactively)
                    .disabled(task != nil)
                    .clipped()
                    .contentShape(Rectangle())
                if !needsRecovery && !scrollReviewActions {
                    footer
                }
            }
            .mainTabPage()
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                // Keyboard notifications also reach the form underneath a sheet.
                guard !showingBarcodeScanner, scannedBarcode == nil, !showingManual,
                      foodList == nil, !shortcutPresented, correcting == nil, !pickingPlace, !pickingRegion,
                      !showingLogin, !pickingDay, diagnostics == nil, sharedFood == nil else { return }
                keyboardVisible = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardVisible = false
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { captureToolbar }
            .confirmationDialog("Discard the entire draft?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("Discard draft", role: .destructive, action: resetDraft)
            }
            .confirmationDialog("Leave this review?", isPresented: $confirmingBack, titleVisibility: .visible) {
                Button("Edit description and photos") {
                    session.drafts.removeAll()
                    expandedFood = nil
                    session.summary = ""
                    checkpoint()
                }.accessibilityIdentifier("scan.keepInput")
                Button("Discard entire draft", role: .destructive, action: resetDraft)
                    .accessibilityIdentifier("scan.discardEntire")
            } message: {
                Text("Going back clears the analysis and your edits. You can keep your description and photos or discard the entire draft.")
            }
            .sheet(item: $pendingConsent) { request in
                AnalysisConsentSheet {
                    switch request {
                    case .meal(let editor):
                        if ObjectIdentifier(work) == editor { startAnalysis() }
                    case .nutrients(let id, let automatic):
                        if let draft = session.drafts.first(where: { $0.id == id }) {
                            requestNutrients(draft, autoFill: automatic)
                        }
                    }
                }
            }
            .sheet(isPresented: $showingPrivacy) {
                NavigationStack {
                    ScrollView {
                        Text(barcode != nil
                             ? "Analysis sends your photos and description to OpenAI. Ainsi keeps photos on this device until you log or discard the draft. Only product details sync through iCloud."
                             : "Draft text and results sync through iCloud. Ainsi keeps photos on this device until you log or discard the draft. Analysis sends your description, photos and restaurant details to OpenAI. Ainsi tries to trim order numbers, payment and delivery details on recognised English Deliveroo receipts. Other images may be sent in full. Crop private details before adding photos. Apple Maps uses your location for nearby search.")
                            .padding()
                    }
                    .navigationTitle("How analysis uses your data")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { showingPrivacy = false } }
                }.presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $pickingDay) {
                JournalCalendarPicker(date: Binding(get: { Day.date(loggingDay) }, set: { date in
                    let key = Day.key(date)
                    session.select(key)
                    if embedded { onLoggedDay?(key) }
                }), today: Day.calendar.startOfDay(for: Date()), identifier: "scan.picker",
                   onClose: { pickingDay = false })
            }
            .sheet(isPresented: $pickingPlace, onDismiss: {
                if manualPlace {
                    manualPlace = false
                    showingRestaurant = true
                    restaurantFocused = true
                }
            }) {
                Nearby(enterManually: { manualPlace = true }) { place in
                    session.restaurant = place.name
                    session.city = place.city
                    session.website = place.website
                    if !place.country.isEmpty { session.draftCountry = place.country.uppercased() }
                }
            }
            .sheet(isPresented: $pickingRegion) {
                RegionPicker(title: "Meal country") { code in
                    if country != code {
                        session.city = ""
                        session.website = ""
                    }
                    session.draftCountry = code
                }
            }
            .sheet(isPresented: $showingLogin, onDismiss: {
                if auth.connected && !reviewing { analyzeFocused = true }
            }) { LoginScreen() }
            .sheet(isPresented: $showingBarcodeScanner, onDismiss: {
                if let code = pendingBarcode {
                    pendingBarcode = nil
                    scannedBarcode = BarcodeCode(id: code)
                }
            }) {
                BarcodeScannerSheet { pendingBarcode = $0 }
            }
            .sheet(item: $scannedBarcode) { scan in
                Capture(day: loggingDay, manual: false, barcode: scan.id, onLoggedDay: onLoggedDay, onSaved: {
                    scannedBarcode = nil
                    onSaved?()
                })
            }
            .sheet(item: $manualEntry) { entry in
                Capture(day: entry.draft.day, manual: true, initialName: entry.draft.manualName ?? "",
                        onManualSave: { finishManualEntry(entry, saved: $0) },
                        onLoggedDay: onLoggedDay, onSaved: {
                    manualEntry = nil
                    onSaved?()
                })
            }
            .sheet(item: $foodList) { list in
                RecentFoodsSheet(day: loggingDay, onLoggedDay: onLoggedDay, onSaved: {
                    foodList = nil
                    onSaved?()
                }, request: list)
            }
            .sheet(item: $correcting) { draft in
                CorrectionSheet(draft: draft, summary: session.summary, savedEntry: editing != nil,
                                comment: work.request?.current.id == draft.id ? work.request?.comment ?? "" : "") { request in
                    qualityRequest = nil
                    correcting = nil
                    startCorrection(request)
                }
            }
            .sheet(item: $previewPhoto) { AnalysisPhotoPreview(photo: $0) }
            .sheet(item: $diagnostics) { DiagnosticShareSheet(report: $0) }
            .sheet(item: $sharedFood) { ShareFile(url: $0.url) }
            .fullScreenCover(isPresented: $showingCamera) { CameraView(image: $cameraImage).ignoresSafeArea() }
            .onChange(of: cameraImage) { _, image in
                if let image, session.photos.count < Analyzer.maximumImages {
                    let id = UUID()
                    photoLoadID = id
                    loadingPhotos = true
                    Task {
                        let photo = await Task.detached(priority: .userInitiated) { CapturePhoto(image: image) }.value
                        guard photoLoadID == id else { return }
                        loadingPhotos = false
                        session.photos.append(photo)
                    }
                }
                cameraImage = nil
            }
            .task(id: selected) { await loadPhotos() }
            .photosPicker(isPresented: $showingLibrary, selection: $selected,
                          maxSelectionCount: max(1, Analyzer.maximumImages - session.photos.count), matching: .images)
            .alert("Camera access is off", isPresented: $cameraDenied) {
                Button("Choose from Library") { showingLibrary = true }
                if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Fill missing nutrients automatically?", isPresented: $chooseAutoFill) {
                Button("Enable auto-fill") {
                    if let draft = session.drafts.first { requestNutrients(draft, autoFill: true) }
                }
                Button("Keep manual", role: .cancel) { autoFill = false }
            } message: {
                Text("After each scan, Ainsi can send the product name, ingredients, serving and nutrition to OpenAI. Change this in Settings or Barcode.")
            }
            .alert(analysisIssue?.interrupted == true ? "Analysis interrupted" : "Analysis failed", isPresented: Binding(
                get: { scenePhase == .active && analysisIssue != nil },
                set: { if !$0 && scenePhase == .active { analysisIssue = nil } }
            ), presenting: analysisIssue) { issue in
                if issue.interrupted { Button("Try again", action: startAnalysis) }
                diagnosticsButton
                Button(issue.interrupted ? "Keep editing" : "Close", role: .cancel) {}
            } message: { Text($0.message) }
            .alert("Unable to continue", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) {
                Button("Close", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
        .tint(theme.accent)
        .interactiveDismissDisabled(hasSheetChanges)
        .foodSaveConfirmation($saveWarning) { confirmed in saveReview(confirmed: confirmed) }
        .alert("Stop the current analysis?", isPresented: Binding(
            get: { switchAfterAnalysis != nil }, set: { if !$0 { switchAfterAnalysis = nil } }
        ), presenting: switchAfterAnalysis) { request in
            Button("Keep analyzing", role: .cancel) { onLoggedDay?(loggingDay) }
                .accessibilityIdentifier("scan.keepAnalysis")
            Button("Stop and switch", role: .destructive) { switchMeal(to: request, allowStopping: true) }
                .accessibilityIdentifier("scan.confirmSwitch")
        } message: { _ in
            Text("Your description and photos will stay in the food log as a draft. You’ll need to start the analysis again.")
        }
        .task(id: barcodeAttempt) {
            guard let barcode else { return }
            if recovery == .unchecked { checkForDraft() }
            if !needsRecovery, !reviewing, !readingLabel { await lookupProduct(barcode) }
        }
        .task(id: qualityRequest) {
            if let qualityRequest { await estimateQuality(qualityRequest) }
        }
        .onAppear {
            if embedded, mealStore == nil { openRequestedMeal(mealRequest) }
            if draftWriteFailed { checkpoint() }
        }
        .onChange(of: mealRequest) { _, request in openRequestedMeal(request) }
        .onChange(of: snapshot) { _, draft in scheduleWrite(draft) }
        .onChange(of: loadingPhotos || !selected.isEmpty) { _, importing in
            if !importing, let queuedMeal {
                self.queuedMeal = nil
                switchMeal(to: queuedMeal)
            }
        }
        .onChange(of: session.pinned || loadingPhotos || showingManual || foodList != nil || shortcutPresented || scannedBarcode != nil || showingBarcodeScanner) { _, pinned in
            if embedded { onDatePinned?(pinned) }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("AinsiDraftsImported"))) { notification in
            guard notification.object as? URL == store.captureDraftStore.directory else { return }
            refreshCloudDraft()
        }
        .onReceive(NotificationCenter.default.publisher(for: .ainsiMealDraftRemoved)) { notification in
            if let directory = notification.object as? URL { invalidateRemovedMeal(at: directory) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            if draftWriteFailed { checkpoint() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                analysisPause.resume()
                work.resume()
                for update in parkedUpdates.values { update.work.resume() }
            }
            #if DEBUG && targetEnvironment(simulator)
            if phase == .background && isTestDiary && UserDefaults.standard.bool(forKey: "ainsiExpireOnBackground") {
                AnalysisBackground.shared.expire(id: analysisID)
            }
            #endif
            if phase != .active || draftWriteFailed { checkpoint() }
        }
        .onDisappear {
            checkpoint()
            if !embedded { stopAnalysis() }
        }
    }

    @ToolbarContentBuilder private var captureToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) { dateField }
        ToolbarItem(placement: .cancellationAction) {
            if work.updating, let onMinimize {
                Button("Minimize", systemImage: "chevron.down") { onMinimize(work) }
                    .accessibilityIdentifier("correction.minimize")
            } else if embedded {
                if reviewing && task == nil && hasInput {
                    Button("Back to description and photos", systemImage: "chevron.left") { confirmingBack = true }
                        .accessibilityIdentifier("scan.back")
                } else {
                    Button("Close meal", systemImage: "xmark") {
                        hideKeyboard()
                        checkpoint()
                        if !draftWriteFailed { onClose?() }
                    }
                    .accessibilityHint("Keep any draft in the food log")
                    .accessibilityIdentifier("scan.close")
                }
            } else {
                Button("Close", systemImage: "xmark") {
                    if hasSheetChanges { confirmingClose = true } else { dismiss() }
                }
                .accessibilityIdentifier("food.close")
                .alert("Discard unsaved changes?", isPresented: $confirmingClose) {
                    Button("Discard changes", role: .destructive) { discardAndClose() }
                    Button("Keep editing", role: .cancel) {}
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if keyboardVisible {
                Button("Done", systemImage: "keyboard.chevron.compact.down") { hideKeyboard(); checkpoint() }
            } else if newManual {
                Menu { addAnother } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel("Food options").accessibilityIdentifier("food.options")
            } else if !embedded, !work.updating, task == nil, session.drafts.count == 1,
                      let food = session.drafts.first?.food, food.sourceType != "apple_health" {
                FoodShareButton(food: food, attachment: $sharedFood).labelStyle(.iconOnly)
            } else if embedded && !needsRecovery {
                Menu {
                    if !snapshot.isEmpty {
                        Button("New meal", systemImage: "square.and.pencil", action: startNew)
                            .accessibilityIdentifier("scan.new")
                    }
                    if !reviewing && task == nil {
                        Button("Restaurant and country", systemImage: "mappin.and.ellipse") {
                            showingRestaurant = true
                        }.accessibilityIdentifier("scan.place")
                    }
                    Button("How analysis uses your data", systemImage: "info.circle") { showingPrivacy = true }
                        .accessibilityIdentifier("scan.privacy")
                    if !work.updating && task == nil && !snapshot.isEmpty {
                        Button("Discard draft", systemImage: "trash", role: .destructive) { confirmingDiscard = true }
                            .accessibilityIdentifier("scan.clear")
                    }
                } label: { Image(systemName: "ellipsis") }
                .accessibilityLabel("Meal options")
                .accessibilityIdentifier("scan.options")
            }
        }
    }

    private var content: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: MainTabLayout.gap) {
                    if needsRecovery { recoveryPanel }
                    else if work.updating { pendingReview(work.stage, names: [work.name]) }
                    else if task != nil { pendingReview(analysisProgress, names: previewNames) }
                    else if reviewing { review }
                    else if let barcode, !readingLabel { barcodeFallback(barcode) }
                    else { choosePhoto }
                }
                .padding(.vertical, MainTabLayout.top)
                if !needsRecovery && scrollReviewActions { footer }
            }
            .id(work.updating ? 2 : (reviewing || task != nil ? 1 : 0))
            .onChange(of: showingFavorites) {
                // Reveal the start of the new list only if the old one had scrolled past it.
                reader.scrollTo("foodShortcutsTop")
            }
            .onChange(of: session.drafts.count) { previous, count in
                if !orderReview, previous > 0, count > previous, let id = session.drafts.last?.id {
                    reader.scrollTo(id, anchor: .top)
                }
            }
            .onChange(of: work.previous?.after) { _, change in
                if change != nil { withAnimation(reviewAnimation) { reader.scrollTo("correctionDelta", anchor: .top) } }
            }
            .onChange(of: expandedFood) { _, id in
                if orderReview, let id {
                    withAnimation(reviewAnimation) { reader.scrollTo(id, anchor: .top) }
                }
            }
        }
    }

    private var dateField: some View {
        let key = recovery == .offered ? lastStored?.day ?? day : loggingDay
        let date = Day.date(key)
        return Button { pickingDay = true } label: {
            JournalDateTitle(title: title, date: date, today: .now, showsChevron: canPickDay)
        }
        .buttonStyle(.plain).disabled(!canPickDay)
        .accessibilityLabel("Logging for " + date.formatted(.dateTime.day().month(.wide).year().locale(journalLocale)))
        .accessibilityValue(title)
        .accessibilityIdentifier(embedded || editing != nil ? "scan.day" : "food.day")
    }

    private var mealDescription: some View {
        // Keep a single native multiline editor and a stable font throughout composition.
        // Only the sizing text is capped. The editor can scroll past the sixth line.
        let font = Font.title3.weight(.medium)
        return ZStack(alignment: .topLeading) {
            if session.note.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("What did you eat?").font(noteFocused ? font : .title2.bold())
                        .foregroundStyle(noteFocused ? theme.muted : theme.ink)
                    if !noteFocused {
                        Text("Tap to describe your meal or add a photo")
                            .font(.subheadline).foregroundStyle(theme.muted)
                    }
                }
            } else {
                // A zero-width space counts a trailing Return without changing the draft.
                Text(verbatim: session.note + "\u{200B}").font(font).lineLimit(6).hidden()
            }
        }
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
        .accessibilityHidden(true)
        .overlay {
            TextEditor(text: $work.session.note)
                .font(font)
                .foregroundStyle(theme.ink)
                .scrollContentBackground(.hidden)
                .focused($noteFocused)
                .accessibilityLabel("What did you eat?")
                .accessibilityIdentifier("scan.note")
                // Align the text container with the card and clip scrolled lines to it.
                .padding(.vertical, -8)
                .clipped()
                .padding(.horizontal, -5)
        }
    }

    @ViewBuilder private var choosePhoto: some View {
        VStack(alignment: .leading, spacing: 14) {
            if barcode == nil {
                mealDescription
            } else {
                Text("Include the nutrition table and product name.").font(.subheadline)
                TextField("Product name or portion (optional)", text: $work.session.note, axis: .vertical)
                    .accessibilityIdentifier("scan.note")
            }
            foodOptions
            if barcode == nil {
                Divider()
                Button(action: openManualEntry) {
                    HStack(spacing: 12) {
                        Image(systemName: "square.and.pencil").foregroundStyle(theme.positive)
                        Text("Enter nutrition manually").font(.body.weight(.medium))
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(theme.muted)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityIdentifier("scan.manual")
            }
        }.panel()
        if barcode == nil {
            if hasInput || noteFocused || showingRestaurant || !session.restaurant.isEmpty || country != preferredCountry {
                restaurantOptions
            }
            if snapshot.isEmpty && !noteFocused && !loadingPhotos {
                MealShortcuts(day: loggingDay, isPresenting: $shortcutPresented, foodList: $foodList,
                              favorites: $showingFavorites, onLoggedDay: onLoggedDay, onSaved: onSaved)
                    .background(alignment: .top) { Color.clear.frame(height: 1).id("foodShortcutsTop") }
            }
        } else {
            Button("Enter manually", action: enterBarcodeManually)
                .ainsiActionStyle().accessibilityIdentifier("barcode.manual")
            Button("How analysis uses your data", systemImage: "info.circle") { showingPrivacy = true }
                .font(.footnote).foregroundStyle(theme.muted).accessibilityIdentifier("scan.privacy")
        }
        #if DEBUG
        if isTestDiary && !UserDefaults.standard.bool(forKey: "testFoodLayout") {
            Button("Sample photo") {
                let preview = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 120)).image { _ in
                    ("Lunch · 1 serving" as NSString).draw(at: CGPoint(x: 15, y: 42),
                                                          withAttributes: [.font: UIFont.systemFont(ofSize: 20)])
                }
                session.photos.append(CapturePhoto(image: preview))
            }.accessibilityIdentifier(barcode == nil ? "scan.sample" : "barcode.sample")
                .disabled(session.photos.count >= Analyzer.maximumImages)
        }
        #endif
    }

    private var foodOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !session.photos.isEmpty || barcode != nil {
                CardPair(alignment: .center) {
                    Text("Photos").font(.headline)
                } trailing: {
                    Text("\(session.photos.count) of \(Analyzer.maximumImages)").font(.caption).foregroundStyle(theme.muted)
                }
            }
            if !session.photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(session.photos.enumerated()), id: \.element.id) { index, photo in
                            let position = "\(index + 1) of \(session.photos.count)"
                            ZStack(alignment: .topTrailing) {
                                Button { previewPhoto = photo } label: {
                                    Image(uiImage: photo.image).resizable().scaledToFill()
                                        .frame(width: 128, height: 145)
                                        .clipShape(RoundedRectangle(cornerRadius: 16))
                                        // A wide image must not intercept the next photo’s remove button.
                                        .contentShape(Rectangle())
                                }
                                .accessibilityLabel("Preview photo " + position + " for analysis")
                                .accessibilityFocused($focusedPhoto, equals: photo.id)
                                .accessibilityIdentifier("scan.previewPhoto")
                                Button {
                                    guard let current = session.photos.firstIndex(where: { $0.id == photo.id }) else { return }
                                    removedPhoto = (session.photos.remove(at: current), current)
                                    undoPhotoFocused = true
                                } label: {
                                    Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, .black.opacity(0.78)).font(.title2)
                                        .frame(width: 44, height: 44).contentShape(Rectangle())
                                }
                                .accessibilityLabel("Remove photo " + position)
                                .accessibilityIdentifier("scan.removePhoto")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            if let removedPhoto, session.photos.count < Analyzer.maximumImages {
                Button("Undo removal of photo \(removedPhoto.index + 1)") {
                    session.photos.insert(removedPhoto.photo, at: min(removedPhoto.index, session.photos.count))
                    self.removedPhoto = nil
                    focusedPhoto = removedPhoto.photo.id
                }.frame(minHeight: 44)
                    .accessibilityFocused($undoPhotoFocused)
                    .accessibilityIdentifier("scan.undoRemovePhoto")
            }
            let columns = Array(repeating: GridItem(.flexible(), spacing: 7),
                                count: typeSize.isAccessibilitySize ? 1 : barcode == nil ? 3 : 2)
            LazyVGrid(columns: columns, spacing: 10) {
                let cameraAvailable = UIImagePickerController.isSourceTypeAvailable(.camera)
                Group {
                    Button(action: openCamera) {
                        Label("Camera", systemImage: "camera").frame(maxWidth: .infinity)
                    }.accessibilityIdentifier("scan.camera")
                        .disabled(!cameraAvailable || session.photos.count >= Analyzer.maximumImages)
                }
                PhotosPicker(selection: $selected, maxSelectionCount: max(1, Analyzer.maximumImages - session.photos.count), matching: .images) {
                    Label("Photos", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                }.accessibilityIdentifier("scan.photos")
                    .disabled(session.photos.count >= Analyzer.maximumImages)
                if barcode == nil {
                    Button(action: openScanner) {
                        Label("Barcode", systemImage: "barcode.viewfinder").frame(maxWidth: .infinity)
                    }.accessibilityIdentifier("scan.barcode")
                }
            }
            .labelStyle(ScanLabelStyle()).buttonStyle(.plain)
            .disabled(loadingPhotos)
            if loadingPhotos { ProgressView("Loading photos…").font(.subheadline) }
        }
    }

    private var restaurantOptions: some View {
        DisclosureGroup(isExpanded: $showingRestaurant) {
            VStack(alignment: .leading, spacing: 13) {
                Button { pickingPlace = true } label: {
                    Label("Nearby restaurants", systemImage: "location.fill").font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                }.accessibilityIdentifier("scan.nearby")
                Divider()
                Button { pickingRegion = true } label: {
                    HStack {
                        Text("Meal country").foregroundStyle(theme.muted)
                        Spacer()
                        Text(RegionPicker.name(country)).multilineTextAlignment(.trailing)
                        Image(systemName: "chevron.down").font(.caption.bold())
                    }.font(.subheadline)
                }.accessibilityIdentifier("scan.country")
                if country != preferredCountry {
                    Button("Use \(RegionPicker.name(country)) as default") {
                        preferredCountry = country
                    }
                    .font(.subheadline).accessibilityIdentifier("scan.defaultCountry")
                }
                TextField("Restaurant name", text: placeField($work.session.restaurant)).focused($restaurantFocused)
                    .accessibilityIdentifier("scan.restaurant")
                TextField("City", text: placeField($work.session.city)).accessibilityIdentifier("scan.city")
                if let host = URL(string: session.website)?.host {
                    Label(host, systemImage: "link").font(.caption).foregroundStyle(theme.muted)
                }
            }.padding(.top, 12)
        } label: {
            Label(session.restaurant.isEmpty ? "Restaurant and country" : session.restaurant, systemImage: "mappin.and.ellipse").font(.headline)
                .accessibilityIdentifier("scan.restaurantOptions")
        }.panel()
    }

    @ViewBuilder private func barcodeFallback(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(code, systemImage: "barcode").font(.headline.monospacedDigit())
            if let barcodeProblem {
                Text(barcodeProblem).font(.subheadline).foregroundStyle(theme.muted)
                Button(action: beginLabel) {
                    Label("Use a nutrition label", systemImage: "camera").frame(maxWidth: .infinity, minHeight: 30)
                }.ainsiActionStyle(prominent: true).accessibilityIdentifier("barcode.label")
                Button("Enter manually", action: enterBarcodeManually)
                    .ainsiActionStyle().accessibilityIdentifier("barcode.manual")
                if canRetryLookup {
                    Button("Try again") { self.barcodeProblem = nil; barcodeAttempt += 1 }
                        .font(.subheadline.bold()).frame(minHeight: 44).accessibilityIdentifier("barcode.retry")
                }
            } else {
                ProgressView("Looking up product…")
            }
        }.panel()
    }

    private func beginLabel() {
        qualityRequest = nil
        readingLabel = true
        cachedBarcode = false
        session.drafts = []
        initialDrafts = []
        session.summary = ""
    }

    private func enterBarcodeManually() {
        let draft = FoodDraft(Food())
        session.drafts = [draft]
        initialDrafts = [draft]
        session.summary = ""
    }

    @MainActor private func lookupProduct(_ code: String) async {
        canRetryLookup = false
        let cache = store.barcodeStore
        if barcodeAttempt == 0, let saved = cache.load(code) {
            cachedBarcode = true
            reviewProduct(saved)
            return
        }
        cachedBarcode = false
        do {
            guard let food = try await cache.fetch(code) else {
                try Task.checkCancellation()
                barcodeProblem = "No usable nutrition data found in Open Food Facts. Add the label once to remember this product on your iPhone."
                return
            }
            try Task.checkCancellation()
            if barcodeAttempt == 0 { try? cache.save(food, code: code) }
            reviewProduct(food)
        } catch {
            if !Task.isCancelled {
                canRetryLookup = true
                barcodeProblem = error.localizedDescription
            }
        }
    }

    private var isTestDiary: Bool {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "testDiary") != nil
        #else
        return false
        #endif
    }

    private func reviewProduct(_ food: Food) {
        let draft = FoodDraft(food)
        session.drafts = [draft]
        initialDrafts = [draft]
        failedQualityID = nil
        if UIApplication.shared.applicationState == .active {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
        }
        #if DEBUG && targetEnvironment(simulator)
        if isTestDiary, draft.needsQualityEstimate, UserDefaults.standard.bool(forKey: "testBarcodeAnalysis") {
            qualityRequest = draft
            return
        }
        #endif
        if draft.needsQualityEstimate, auth.connected, !isTestDiary {
            if autoFill == true { requestNutrients(draft, autoFill: true) }
            else if autoFill == nil { chooseAutoFill = true }
        }
    }

    private func requestNutrients(_ draft: FoodDraft, autoFill automatic: Bool = false) {
        guard auth.connected else { showingLogin = true; return }
        guard AnalysisConsent.shared.allowed else {
            // A previous version may already have enabled automatic uploads.
            // Cancelling the new permission must leave future scans manual.
            if automatic { autoFill = false }
            pendingConsent = .nutrients(draft.id, autoFill: automatic)
            return
        }
        if automatic { autoFill = true }
        failedQualityID = nil
        qualityRequest = draft
    }

    private func estimatedNutrients(for food: Food) async throws -> Food {
        #if DEBUG && targetEnvironment(simulator)
        if isTestDiary, UserDefaults.standard.bool(forKey: "testBarcodeAnalysis") {
            try await Task.sleep(for: .seconds(UserDefaults.standard.bool(forKey: "ainsiTestStop") ? 120 : 6))
            var result = food
            result.quality = ["potassiumMg": 420]
            return result
        }
        #endif
        guard !isTestDiary else { throw CancellationError() }
        return try await Analyzer.enrichQuality(food)
    }

    @MainActor private func estimateQuality(_ request: FoodDraft) async {
        guard let food = request.food else { qualityRequest = nil; return }
        defer {
            if !Task.isCancelled, qualityRequest == request { qualityRequest = nil }
        }
        do {
            try await AnalysisDiagnostics.track(.nutrients) { @MainActor in
                let result = try await estimatedNutrients(for: food)
                guard !Task.isCancelled, qualityRequest == request,
                      let index = session.drafts.firstIndex(where: { $0.id == request.id }) else { throw CancellationError() }
                AnalysisDiagnostics.step(.applying)
                guard let updated = session.drafts[index].enriched(with: result, requestedFor: request) else {
                    throw CorrectionError()
                }
                session.drafts[index] = updated
                if let barcode, initialDrafts == [request] {
                    initialDrafts = [FoodDraft(result)]
                    if barcodeAttempt == 0 { try? store.barcodeStore.save(result, code: barcode) }
                }
            }
        } catch {
            if !Task.isCancelled, qualityRequest == request { failedQualityID = request.id }
        }
    }

    private var diagnosticsButton: some View {
        Button("Share diagnostics") {
            hideKeyboard()
            diagnostics = DiagnosticReport()
        }
    }

    @ViewBuilder private func qualityAction(_ draft: FoodDraft) -> some View {
        if draft.canFillMissingNutrients, qualityRequest?.id != draft.id {
            VStack(alignment: .leading, spacing: 4) {
                if failedQualityID == draft.id {
                    Text("Couldn’t fill in missing nutrients. You can still save this food.")
                        .font(.footnote).foregroundStyle(theme.muted)
                    diagnosticsButton.frame(minHeight: 44)
                }
                Button {
                    hideKeyboard()
                    requestNutrients(draft)
                } label: {
                    Label(failedQualityID == draft.id ? "Retry" : "Fill missing nutrients", systemImage: "sparkles")
                        .font(.subheadline.bold()).frame(minHeight: 44)
                }.disabled(qualityRequest != nil).accessibilityIdentifier("food.estimateQuality")
                Text("Sends the food name, serving, ingredients and nutrition to OpenAI.")
                    .font(.caption).foregroundStyle(theme.muted)
            }
        }
    }

    private func placeField(_ field: Binding<String>) -> Binding<String> {
        Binding(get: { field.wrappedValue }, set: { value in
            if field.wrappedValue != value { session.website = "" }
            field.wrappedValue = value
        })
    }

    @ViewBuilder private var review: some View {
        if let failure = work.failure, let draft = correctionTarget {
            VStack(alignment: .leading, spacing: 8) {
                Text(failure).font(.subheadline).accessibilityIdentifier("correction.error")
                Button("Review correction") { correcting = draft }.frame(minHeight: 44)
                diagnosticsButton.frame(minHeight: 44)
            }.frame(maxWidth: .infinity, alignment: .leading).panel()
        }
        if let barcode {
            CardPair {
                Label(barcode, systemImage: "barcode").font(.footnote.monospacedDigit())
            } trailing: {
                if cachedBarcode { Text("Saved product").font(.caption) }
            }.foregroundStyle(theme.muted)
        }
        if orderReview {
            orderHeader
        }
        if let change = work.previous, let index = session.drafts.firstIndex(of: change.after) {
            CardPair {
                VStack(alignment: .leading, spacing: 6) {
                    Text(correctionDelta(change.before, change.after)).font(.subheadline.bold())
                        .accessibilityIdentifier("food.correctionDelta")
                    let ingredients = change.after.ingredientChanges(from: change.before)
                    if !ingredients.isEmpty {
                        Text(ingredients.joined(separator: " · ")).font(.subheadline)
                            .accessibilityIdentifier("food.ingredientChanges")
                    }
                }
            } trailing: {
                Button("Undo") {
                    session.drafts[index] = change.before
                    session.summary = change.summary
                    work.previous = nil
                    checkpoint()
                }.frame(minHeight: 44).accessibilityIdentifier("food.undoCorrection")
            }.panel().id("correctionDelta")
        }
        if session.summary == Analyzer.interruptedMealNotice {
            Label(session.summary, systemImage: "exclamationmark.triangle")
                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("food.partialAnalysis")
            diagnosticsButton.frame(minHeight: 44)
        } else if !session.summary.isEmpty {
            DisclosureGroup("Analysis notes") {
                Text(session.summary).font(.subheadline).foregroundStyle(theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
            }.font(.subheadline).accessibilityIdentifier("food.summary")
        }
        if orderReview {
            VStack(spacing: 0) {
                ForEach(session.drafts) { draft in
                    if draft.id != session.drafts.first?.id { Divider().padding(.horizontal, 16) }
                    reviewRow($work.session.drafts.editor(for: draft)).id(draft.id)
                }
                Divider().padding(.horizontal, 16)
                addAnother.padding(.horizontal, 18).padding(.vertical, 6)
            }
            .background(theme.panel, in: Theme.panelShape)
        } else {
            ForEach(session.drafts) { draft in
                reviewRow($work.session.drafts.editor(for: draft)).id(draft.id)
            }
            if editing == nil && barcode == nil && !newManual && !shared { addAnother }
        }
        if let editing, loggingDay == day {
            Button("Delete entry", role: .destructive) { confirmingDelete = true }
                .accessibilityIdentifier("food.delete")
                .confirmationDialog("Delete this food?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) {
                        guard validateEntry() else { return }
                        store.delete(editing, day: day)
                        finishWrite()
                    }.accessibilityIdentifier("food.confirmDelete")
                }
        } else if barcode != nil {
            if !readingLabel && !hasSheetChanges {
                Button("Use a photo of the label") { beginLabel() }
                    .accessibilityIdentifier("barcode.label")
            }
            if cachedBarcode && !hasSheetChanges {
                Button("Refresh from Open Food Facts") {
                    qualityRequest = nil
                    session.drafts = []
                    initialDrafts = []
                    barcodeProblem = nil
                    barcodeAttempt += 1
                }.accessibilityIdentifier("barcode.refresh")
            }
        }
    }

    private var addAnother: some View {
        Button {
            hideKeyboard()
            let draft = FoodDraft(Food())
            session.drafts.append(draft)
            if compactReview { expandedFood = draft.id }
        } label: {
            Label("Add another item", systemImage: "plus.circle")
                .font(.body.weight(.medium)).foregroundStyle(theme.positive)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("food.addAnother")
    }

    private var orderHeader: some View {
        let selected = session.drafts.selectedDrafts
        let allSelected = selected.count == session.drafts.count
        let foods = selected.map { $0.correctionInput ?? Food(name: $0.name) }
        let meal = DayNutrition(date: Day.date(loggingDay), foods: foods)
        let estimated = foods.contains(where: \.hasEstimatedNutrition)
        return VStack(alignment: .leading, spacing: 12) {
            CardPair(alignment: .center) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(selected.isEmpty ? "0" : meal.amount(\.kcal).formatted())
                        .font(.largeTitle.bold().monospacedDigit())
                    Text("kcal").font(.headline).foregroundStyle(theme.muted)
                }.accessibilityElement(children: .combine)
            } trailing: {
                Button(allSelected ? "Deselect all" : "Select all") {
                    for index in session.drafts.indices { session.drafts[index].isExcluded = allSelected }
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(theme.positive)
                .frame(minHeight: 44).accessibilityIdentifier("food.selectAll")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: macroWidth), spacing: 7)], spacing: 7) {
                ForEach(NutritionMetric.macros) { metric in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 4) {
                            Circle().fill(theme[keyPath: metric.color]).frame(width: 6, height: 6)
                            Text(metric.name).font(.caption.weight(.medium))
                        }
                        Text(selected.isEmpty ? "0 g" : meal.amount(metric.field).formatted(unit: "g", fractionDigits: metric.fractionDigits))
                            .font(.headline.monospacedDigit()).minimumScaleFactor(0.75).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 10).padding(.horizontal, 8)
                    .background(theme.macroFill(for: metric.color), in: RoundedRectangle(cornerRadius: 13))
                    .accessibilityElement(children: .combine)
                }
            }
            if estimated {
                Label("Includes estimates", systemImage: "sparkles").font(.footnote).foregroundStyle(theme.muted)
            }
        }.panel()
    }

    private var compactReview: Bool { !newManual && barcode == nil && !shared }

    private func reviewRow(_ binding: Binding<FoodDraft>) -> some View {
        let draft = binding.wrappedValue
        let expanded = expandedFood == draft.id
        let canCorrect = editing != nil || (embedded && hasInput &&
            (draft.correctionComments != nil || draft.original.sourceType != "manual"))
        return VStack(spacing: 0) {
            if compactReview {
                CompactFoodSummary(draft: draft, targets: store.targets(on: loggingDay)?.macros,
                                   expanded: expanded, onToggle: {
                    hideKeyboard()
                    withAnimation(reviewAnimation) { expandedFood = expanded ? nil : draft.id }
                }, onCorrect: canCorrect ? {
                    hideKeyboard()
                    correcting = draft
                } : nil, onInclude: orderReview ? {
                    binding.wrappedValue.isExcluded = draft.isExcluded != true
                    UISelectionFeedbackGenerator().selectionChanged()
                } : nil)
            }
            if !compactReview || expanded {
                FoodEditorSection {
                    editorContents(binding)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(newManual || orderReview ? Color.clear : theme.panel, in: Theme.panelShape)
    }

    private func editorContents(_ binding: Binding<FoodDraft>) -> some View {
        let draft = binding.wrappedValue
        return VStack(spacing: 12) {
            FoodEditor(draft: binding, isManual: newManual, compact: compactReview, shared: shared,
                       inlineShare: embedded || session.drafts.count > 1 ? $sharedFood : nil) {
                qualityAction(draft)
            }
            if orderReview && draft.isExcluded == true {
                Button("Include this food") {
                    binding.wrappedValue.isExcluded = false
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                .ainsiActionStyle()
                .accessibilityIdentifier("food.includeExpanded")
            }
            if session.drafts.count > 1 {
                Button("Remove food", role: .destructive) {
                    hideKeyboard()
                    expandedFood = nil
                    session.drafts.removeAll { $0.id == draft.id }
                }.font(.subheadline)
                    .accessibilityLabel(draft.name.isEmpty ? "Remove food" : "Remove " + draft.name)
                    .accessibilityIdentifier("food.remove")
            }
        }
        .padding(.horizontal, newManual ? 0 : 18)
        .padding(.top, newManual || compactReview ? 0 : 18)
        .padding(.bottom, newManual ? 0 : compactReview ? 8 : 18)
    }

    private func stopButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: "stop.circle")
                .font(.headline).frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }
        .ainsiActionStyle()
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if draftWriteFailed {
                Text("Your latest changes may be lost if the app closes. Check your available storage.")
                    .font(.footnote).foregroundStyle(theme.ink)
            }
            if work.updating {
                stopButton("Stop update") {
                    work.cancel()
                    correcting = correctionTarget
                }.accessibilityIdentifier("correction.stop")
            } else if reviewing, let qualityRequest {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(theme.accent)
                    Text(session.drafts.count == 1 ? "Analyzing nutrients…" : "Analyzing \(qualityRequest.name)…")
                        .font(.subheadline).lineLimit(2)
                        .accessibilityIdentifier("food.qualityProgress")
                }
                stopButton("Skip analysis") { self.qualityRequest = nil }
                    .accessibilityHint("Keep editing with the existing nutrition values.")
                    .accessibilityIdentifier("food.skipQuality")
            } else if reviewing {
                let selected = session.drafts.selectedDrafts
                let foods = selected.compactMap(\.food)
                let ready = !selected.isEmpty && foods.count == selected.count
                let total = foods.reduce(0.0) { $0 + ($1.kcal ?? 0) * $1.multiplier }
                if let invalid = selected.first(where: { $0.problem != nil }), let problem = invalid.problem {
                    if compactReview && expandedFood != invalid.id {
                        Button {
                            withAnimation(reviewAnimation) { expandedFood = invalid.id }
                        } label: {
                            VStack(spacing: 2) {
                                Text(problem).font(.footnote.bold())
                                if !invalid.name.isEmpty {
                                    Text(invalid.name).font(.caption).lineLimit(1)
                                }
                            }
                        }.accessibilityIdentifier("food.fixSelected")
                    } else {
                        Text(problem).foregroundStyle(theme.muted).font(.footnote)
                    }
                } else if ready && onAddToSelection == nil {
                    MealBudgetPreview(day: loggingDay, foods: foods)
                }
                let moving = editing != nil && loggingDay != day
                let count = "\(selected.count) of \(session.drafts.count)"
                let action = onAddToSelection != nil ? "Add to selection" : orderReview ? (selected.isEmpty ? "Select foods · " : "Add ") + count :
                    moving ? "Move to " + Day.date(loggingDay).formatted(.dateTime.day().month(.abbreviated).locale(journalLocale)) :
                    editing == nil ? "Add to diary" : "Save"
                let historical = loggingDay != Day.key(.now) && editing == nil && onAddToSelection == nil
                let datedAction = historical && ready ? "Add to " + shortCaptureDate(loggingDay) : action
                PrimaryActionButton(title: ready ? "\(datedAction) · \(Int(total.rounded())) kcal" : action) {
                    saveReview()
                }
                .disabled(!ready)
                .accessibilityIdentifier("food.save")
            } else if barcode != nil && !readingLabel {
                EmptyView()
            } else if task != nil {
                stopButton("Stop analysis", action: stopAnalysis)
                    .accessibilityIdentifier("scan.stop")
            } else if hasInput || barcode != nil {
                let needsLogin = !auth.connected
                Button(action: startAnalysis) {
                    Label(needsLogin ? "Sign in to analyze" : "Analyze meal", systemImage: "sparkles")
                        .font(.headline).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(needsLogin ? theme.positive : theme.bg)
                        .background(needsLogin ? theme.panel : theme.positive, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain).disabled(!hasInput || loadingPhotos)
                .accessibilityIdentifier("scan.analyze").accessibilityFocused($analyzeFocused)
                if barcode == nil {
                    Text(needsLogin ? "Manual entry works without signing in" : "Uses ChatGPT to estimate nutrition")
                        .font(.caption).foregroundStyle(theme.muted)
                }
            }
        }
        .padding(.vertical, 10)
    }

    private func openManualEntry() {
        hideKeyboard()
        checkpoint()
        manualEntry = ManualEntry(store: mealStore, draft: snapshot)
    }

    private func finishManualEntry(_ entry: ManualEntry, saved: [Food]) {
        guard let source = entry.store, source == mealStore, entry.draft == snapshot else { return }
        do {
            if try source.consumeManualDraft(matching: entry.draft, saved: saved) {
                invalidateRemovedMeal(at: source.directory)
            }
        } catch {
            self.error = "The food was saved, but the original draft couldn’t be removed."
        }
    }

    private func saveReview(confirmed: FoodSaveWarning? = nil) {
        guard qualityRequest == nil else { return }
        hideKeyboard()
        checkpoint()
        guard validateEntry() else { return }
        let selected = session.drafts.selectedDrafts
        let foods = selected.compactMap(\.food)
        guard !selected.isEmpty, selected.count == foods.count else { return }
        if let onAddToSelection {
            onAddToSelection(foods)
            return
        }
        let destination = loggingDay
        if let warning = store.foodSaveWarning(for: foods, day: destination), warning != confirmed {
            saveWarning = warning
            return
        }
        let moving = editing != nil && destination != day
        guard store.save(foods, day: destination, movingFrom: moving ? day : nil) else {
            error = store.error ?? "Changes couldn’t be saved."
            store.error = nil
            return
        }
        if let barcode, let food = foods.first {
            try? store.barcodeStore.save(food, code: barcode)
        }
        onManualSave?(foods)
        if !embedded { onLoggedDay?(destination) }
        finishWrite()
    }

    private func startCorrection(_ request: FoodCorrection) {
        checkpoint()
        let target = mealStore
        work.start(request, saved: editing != nil, country: country) { [work] in
            guard let target else { return }
            if self.work === work {
                checkpoint()
            } else if let parked = parkedUpdates[target.directory], parked.work === work {
                // A removed or cloud-replaced sidecar cannot be recreated by a late response.
                do {
                    guard try target.load() == parked.original else { return }
                    let result = work.session.snapshot(for: parked.original.day, country: parked.original.country, analysing: false)
                    try target.save(result, photos: work.session.photos)
                    parkedUpdates[target.directory] = nil
                } catch {
                    self.error = "Couldn’t save the correction. Reopen the draft after unlocking your iPhone."
                }
            }
        }
    }

    private var correctionTarget: FoodDraft? {
        session.drafts.first { $0.id == work.request?.current.id }
    }

    private func validateEntry() -> Bool {
        guard let editing, !store.foods(day).contains(editing) else { return true }
        error = "This entry changed or was deleted. Close the editor and check your diary."
        return false
    }

    private func pendingReview(_ analysisProgress: String, names previewNames: [String]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ProgressView().tint(theme.accent)
                Text(analysisProgress).font(.headline)
                    .accessibilityIdentifier("scan.stage")
                Spacer(minLength: 0)
            }.padding(.horizontal, 4)
            ForEach(0..<max(1, previewNames.count), id: \.self) { index in
                let name = previewNames.indices.contains(index) ? previewNames[index] : ""
                HStack(spacing: 14) {
                    Circle().stroke(theme.muted.opacity(0.2), lineWidth: 2)
                        .frame(width: 21, height: 21)
                    VStack(alignment: .leading, spacing: 10) {
                        if name.isEmpty {
                            Capsule().fill(theme.muted.opacity(0.18)).frame(maxWidth: 205, minHeight: 16, maxHeight: 16)
                        } else {
                            Text(verbatim: name).font(.subheadline.bold()).lineLimit(2).truncationMode(.tail)
                                .fixedSize(horizontal: false, vertical: true)
                                .contentTransition(.opacity)
                        }
                        Capsule().fill(theme.muted.opacity(0.12)).frame(maxWidth: 122, minHeight: 11, maxHeight: 11)
                    }
                }
                .panel()
                .overlay {
                    if !reduceMotion && scenePhase == .active {
                        AnalysisShimmer()
                    }
                }
                .transition(.opacity)
                .accessibilityHidden(name.isEmpty)
            }
        }
        .animation(reviewAnimation, value: previewNames)
    }

    private func report(_ stage: String, names: [String]? = nil, nutritionProgress: Int = 0, id: UUID) {
        guard analysisID == id else { return }
        analysisProgress = stage
        if let names { previewNames = names }
        let count = previewNames.count
        reportAnalysisProgress(stage, count: count, nutritionProgress: nutritionProgress, id: id)
    }

    private func finishProgress(_ id: UUID, success: Bool) {
        AnalysisLive.end(id: id, success: success)
        AnalysisBackground.shared.finish(id: id, success: success)
    }

    private func startAnalysis() {
        guard hasInput, task == nil, !loadingPhotos else { return }
        hideKeyboard()
        var testing = false
        #if DEBUG && targetEnvironment(simulator)
        testing = isTestDiary && (UserDefaults.standard.bool(forKey: "ainsiTestStop") || UserDefaults.standard.bool(forKey: "ainsiStreamFixture"))
        #endif
        guard auth.connected || testing else {
            checkpoint()
            showingLogin = true
            return
        }
        guard AnalysisConsent.shared.allowed || (testing && !UserDefaults.standard.bool(forKey: "testMealConsent")) else {
            checkpoint()
            pendingConsent = .meal(ObjectIdentifier(work))
            return
        }
        previewNames = []
        analysisIssue = nil
        let id = UUID()
        analysisID = id
        analysisProgress = session.photos.isEmpty ? "Reading your description…" : "Preparing photos…"
        let pause = AnalysisPause()
        analysisPause = pause
        task = Task {
            await AnalysisPause.$current.withValue(pause) { await analyze(id: id) }
        }
        AnalysisBackground.shared.begin(id: id, message: analysisProgress, total: 100, onExpiration: {
            expireAnalysis(id)
        }, onFallback: {
            if analysisID == id { AnalysisLive.start(id: id) }
        })
        checkpoint()
    }

    private func finishWrite() {
        if let problem = store.error {
            // Surface the diary error on the active sheet and keep unsaved edits.
            store.error = nil
            error = problem
        } else {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            if embedded {
                onLoggedDay?(loggingDay)
                resetDraft()
            } else {
                if barcode != nil {
                    recovery = .unchecked
                    pendingWrite?.cancel()
                    try? draftStore?.clear()
                }
                dismiss()
            }
            onSaved?()
        }
    }

    private func expireAnalysis(_ id: UUID) {
        guard analysisID == id, task != nil else { return }
        Self.analysisLog.notice("Background grant ended. Preserving the current request")
        if UIApplication.shared.applicationState != .active { analysisPause.pause() }
        checkpoint()
    }

    private func stopAnalysis() {
        qualityRequest = nil
        finishProgress(analysisID, success: false)
        analysisID = UUID()
        task?.cancel()
        analysisPause.resume()
        task = nil
        previewNames = []
    }

    private func clearEditor(keepingUpdate: Bool = false) {
        stopAnalysis()
        pendingWrite?.cancel()
        pendingWrite = nil
        photoLoadID = UUID()
        loadingPhotos = false
        selected = []
        removedPhoto = nil
        if !keepingUpdate { work.cancel() }
        work = CaptureWork(CaptureSession())
        expandedFood = nil
        correcting = nil
        showingRestaurant = false
        analysisIssue = nil
        switchAfterAnalysis = nil
    }

    private func invalidateRemovedMeal(at directory: URL) {
        guard embedded else { return }
        parkedUpdates.removeValue(forKey: directory)?.work.cancel()
        if queuedMeal?.store.directory == directory { queuedMeal = nil }
        if switchAfterAnalysis?.store.directory == directory { switchAfterAnalysis = nil }
        guard mealStore?.directory == directory else { return }
        clearEditor()
        mealStore = store.captureDraftStore.newMeal()
        lastStored = nil
        recovery = .ready
        draftWriteFailed = false
        onDatePinned?(false)
    }

    private func resetDraft() {
        do {
            let source = draftStore
            if embedded {
                try source?.discardMeal()
                // The removal notification may already have reset this editor.
                if let source, mealStore == source { invalidateRemovedMeal(at: source.directory) }
            } else {
                try source?.clear()
                clearEditor()
            }
            lastStored = nil
            recovery = .ready
            draftWriteFailed = false
            if barcode != nil, !readingLabel { barcodeAttempt += 1 }
        } catch {
            recovery = .unreadable
            self.error = "The local draft couldn't be removed. Try again."
        }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func loadPhotos() async {
        let selection = selected
        guard !selection.isEmpty else { return }
        let id = UUID()
        photoLoadID = id
        loadingPhotos = true
        defer {
            if photoLoadID == id {
                loadingPhotos = false
                if !Task.isCancelled { selected = [] }
            }
        }
        var loaded = [CapturePhoto]()
        var failed = false
        for selection in selection.prefix(Analyzer.maximumImages - session.photos.count) {
            let data = try? await selection.loadTransferable(type: Data.self)
            guard !Task.isCancelled, photoLoadID == id else { return }
            guard let data else { failed = true; continue }
            let photo = await CapturePhoto.imported(data)
            guard !Task.isCancelled, photoLoadID == id else { return }
            if let photo { loaded.append(photo) } else { failed = true }
        }
        session.photos.append(contentsOf: loaded.prefix(max(0, Analyzer.maximumImages - session.photos.count)))
        if failed { error = "Some photos could not be opened. The others are ready. Try adding the missing photos again." }
    }

    private func correctionDelta(_ before: FoodDraft, _ after: FoodDraft) -> String {
        func amount(_ item: FoodDraft) -> String {
            guard let food = item.food, let kcal = food.kcal else { return "Unknown" }
            return Int((kcal * food.multiplier).rounded()).formatted()
        }
        let changes = [("protein", "Protein"), ("fat", "Fat"), ("carbs", "Carbs")].compactMap { key, label -> String? in
            let old = before.macroDisplay(key, multiplier: before.consumedMultiplier ?? 1)
            let new = after.macroDisplay(key, multiplier: after.consumedMultiplier ?? 1)
            guard old != new, let new else { return nil }
            return label + " " + (old ?? "Unknown") + " → " + new + " g"
        }
        return ([amount(before) + " → " + amount(after) + " kcal"] + changes).joined(separator: " · ")
    }

    private func analyze(id: UUID) async {
        guard !Task.isCancelled, analysisID == id else { return }
        defer {
            if analysisID == id {
                task = nil
                previewNames = []
                checkpoint()
                finishProgress(id, success: reviewing)
                if reviewing, !Task.isCancelled, session.summary != Analyzer.interruptedMealNotice,
                   UIApplication.shared.applicationState == .active {
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7)
                }
            }
        }
        let images = session.photos.map(\.jpeg)
        do {
            let progress: Analyzer.Progress = { message, percent in report(message, nutritionProgress: percent, id: id) }
            let preview: Analyzer.Preview = { names in report(analysisProgress, names: names, id: id) }
            #if DEBUG && targetEnvironment(simulator)
            if isTestDiary && UserDefaults.standard.bool(forKey: "ainsiTestStop") {
                if UserDefaults.standard.bool(forKey: "testMealConsent") {
                    try await AnalysisConsent.shared.perform(.food) { try await Task.sleep(for: .seconds(120)) }
                } else {
                    try await Task.sleep(for: .seconds(120))
                }
                return
            }
            if isTestDiary && UserDefaults.standard.bool(forKey: "ainsiStreamFixture") {
                report("Identifying the food…", names: ["", "", ""], id: id)
                try await Task.sleep(for: .seconds(1))
                report("Calculating nutrition…", names: ["Toast", "Coffee", "Fruit"], id: id)
                if UserDefaults.standard.bool(forKey: "ainsiPartialResult") {
                    session.summary = Analyzer.interruptedMealNotice
                    session.drafts = FoodDraft.recognized([Food(name: "Sourdough toast", kcal: 300)])
                    return
                }
                try await Task.sleep(for: .seconds(7))
                try await AnalysisPause.checkpoint()
                guard analysisID == id else { return }
                session.drafts = FoodDraft.recognized([Food(name: "Sourdough toast", kcal: 300), Food(name: "Coffee", kcal: 120), Food(name: "Fruit", kcal: 120)])
                return
            }
            #endif
            let result: Analysis
            if barcode != nil {
                result = try await Analyzer.readProductLabel(images: images, note: session.note, country: country, preview: preview, progress: progress)
            } else {
                result = try await Analyzer.analyze(images: images, note: session.note, restaurant: session.restaurant,
                                                    country: country, city: session.city, website: session.website, preview: preview, progress: progress)
            }
            try await AnalysisPause.checkpoint()
            guard !Task.isCancelled, analysisID == id else { return }
            guard !result.items.isEmpty else {
                analysisIssue = AnalysisIssue(message: result.summary.isEmpty
                    ? "No food found. Add more detail or choose different photos." : result.summary)
                return
            }
            session.summary = result.summary
            session.drafts = FoodDraft.recognized(result.items, restaurant: session.restaurant)
        } catch {
            guard !Task.isCancelled, analysisID == id else { return }
            Self.analysisLog.error("Analysis failed, error code \((error as NSError).code, privacy: .public)")
            if error is InterruptedResponse {
                analysisIssue = AnalysisIssue(message: error.localizedDescription, interrupted: true)
            } else if let connection = error as? URLError,
               [.timedOut, .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost,
                .cannotFindHost, .dnsLookupFailed].contains(connection.code) {
                let message = connection.code == .timedOut
                    ? "The request timed out. Your meal is still here."
                    : "The connection was interrupted. Your meal is still here."
                analysisIssue = AnalysisIssue(message: message, interrupted: true)
            } else {
                analysisIssue = AnalysisIssue(message: error.localizedDescription)
            }
        }
    }
}

private struct AnalysisShimmer: View {
    @Environment(\.ainsiTheme) private var theme
    var body: some View {
        // A shared clock keeps rows in sync as streamed names animate into place.
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.1) / 2.1
            GeometryReader { geometry in
                LinearGradient(colors: [.clear, theme.accent.opacity(0.16), .clear],
                               startPoint: UnitPoint(x: 0.18, y: 0),
                               endPoint: UnitPoint(x: 0.82, y: 1))
                    .offset(x: geometry.size.width * (2 * phase - 1))
            }
        }
        .clipShape(Theme.panelShape)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private func shortCaptureDate(_ key: String) -> String {
    let date = Day.date(key)
    let format = Date.FormatStyle.dateTime.day().month(.abbreviated)
    let includeYear = !Day.calendar.isDate(date, equalTo: Date(), toGranularity: .year)
    return date.formatted((includeYear ? format.year() : format).locale(journalLocale))
}

private extension Capture {
    func discardAndClose() {
        do {
            if readingLabel {
                pendingWrite?.cancel()
                try draftStore?.clear()
                recovery = .unchecked
            }
            stopAnalysis()
            dismiss()
        } catch {
            self.error = "The draft couldn’t be removed. Try again."
        }
    }

    func openCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return }
        let source = mealStore
        Task {
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard source == mealStore else { return }
            if allowed { showingCamera = true }
            else { cameraDenied = true }
        }
    }

    func openScanner() {
        hideKeyboard()
        checkpoint()
        showingBarcodeScanner = true
    }

    func openRequestedMeal(_ request: CaptureMealRequest?) {
        guard embedded else { return }
        if let request { switchMeal(to: request) }
        else if mealStore == nil { startNew() }
    }

    func startNew() {
        switchMeal(to: CaptureMealRequest(store: store.captureDraftStore.newMeal(), restoresDraft: false))
    }

    func switchMeal(to request: CaptureMealRequest, allowStopping: Bool = false) {
        if mealStore == request.store {
            queuedMeal = nil
            return
        }
        if loadingPhotos || !selected.isEmpty {
            queuedMeal = request
            return
        }
        if task != nil && !allowStopping {
            switchAfterAnalysis = request
            return
        }
        if task != nil { stopAnalysis() }
        checkpoint()
        guard !draftWriteFailed else {
            error = "Couldn’t save your current draft. Try again after unlocking your iPhone."
            return
        }
        hideKeyboard()
        if work.updating, let mealStore, let lastStored {
            parkedUpdates[mealStore.directory] = (work, lastStored)
            clearEditor(keepingUpdate: true)
        } else {
            clearEditor()
        }
        mealStore = request.store
        lastStored = nil
        recovery = .ready
        onDatePinned?(false)
        if request.restoresDraft {
            checkForDraft()
            if recovery == .offered, let lastStored {
                if let parked = parkedUpdates.removeValue(forKey: request.store.directory), parked.original == lastStored {
                    work = parked.work
                    recovery = .ready
                    onLoggedDay?(lastStored.day)
                    checkpoint()
                } else {
                    resume(lastStored)
                }
            } else if recovery == .ready {
                mealStore = store.captureDraftStore.newMeal()
                error = "This draft is no longer available."
            }
        } else if let input = request.input {
            // Only present after a successful checkpoint or an explicit switch
            // away from a running analysis, never over the previous meal.
            session.select(day)
            switch input {
            case .camera: openCamera()
            case .barcode: openScanner()
            }
        }
    }

    var snapshot: CaptureDraft {
        session.snapshot(for: day, country: country, analysing: task != nil || analysisIssue?.interrupted == true)
    }

    @ViewBuilder var recoveryPanel: some View {
        if recovery == .unchecked {
            ProgressView()
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Label("Unfinished meal", systemImage: "square.and.pencil").font(.headline)
                if recovery == .offered, let draft = lastStored {
                    if draft.analysing {
                        Text("Analysis was interrupted. Resume to check your draft before sending it again.")
                    } else if !draft.foods.isEmpty {
                        Text("This meal hasn’t been added to your diary.")
                    } else {
                        Text("Resuming won’t send or log your meal.")
                    }
                    PrimaryActionButton(title: "Resume " + shortCaptureDate(draft.day)) { resume(draft) }
                        .accessibilityIdentifier("scan.resume")
                } else {
                    Text("This draft couldn’t be opened. Try again or keep it for later.")
                    PrimaryActionButton(title: "Try again", action: checkForDraft)
                }
                if embedded {
                    Button("New for " + shortCaptureDate(day), action: startNew)
                        .ainsiActionStyle().accessibilityIdentifier("scan.new")
                }
                Button(role: .destructive) { confirmingDiscard = true } label: {
                    Text("Discard draft").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("scan.discard")
                .confirmationDialog("Delete this draft and its local photos?", isPresented: $confirmingDiscard,
                                    titleVisibility: .visible) {
                    Button("Discard draft", role: .destructive, action: resetDraft)
                        .accessibilityIdentifier("scan.confirmDiscard")
                }
            }.font(.subheadline).panel()
        }
    }

    func refreshCloudDraft() {
        guard draftStore != nil, !work.updating, task == nil, !loadingPhotos, !draftWriteFailed, pendingWrite == nil,
              snapshot.isEmpty, !showingCamera, !showingLibrary, !showingManual, !readingLabel else { return }
        checkForDraft()
        if embedded, recovery == .offered, let lastStored { resume(lastStored) }
    }

    func checkForDraft() {
        do {
            lastStored = try draftStore?.load()
            if let draft = lastStored {
                if draft.alreadyLogged(store.foods(draft.day)) {
                    resetDraft()
                } else {
                    recovery = .offered
                }
            } else {
                recovery = .ready
            }
        } catch {
            recovery = .unreadable
        }
    }

    func resume(_ draft: CaptureDraft) {
        do {
            removedPhoto = nil
            session.photos = try draftStore?.photos(for: draft) ?? []
        } catch {
            self.error = "The photos couldn't be opened. Your draft is still here. Try again."
            return
        }
        session.select(draft.day)
        if embedded { onLoggedDay?(draft.day) }
        else if barcode != nil { readingLabel = true }
        session.note = draft.note
        session.restaurant = draft.restaurant
        session.city = draft.city
        session.website = draft.website
        session.draftCountry = draft.country
        session.summary = draft.summary
        session.drafts = draft.foods
        recovery = .ready
        if embedded, draft.analysing {
            analysisIssue = AnalysisIssue(message: "Your analysis was interrupted. Check your draft before trying again.",
                                          interrupted: true)
        }
        if session.photos.count != draft.photoIDs.count {
            error = "Some photos are missing. Check your meal and add them again if needed."
        }
        checkpoint()
    }

    func scheduleWrite(_ draft: CaptureDraft) {
        guard (embedded || readingLabel), recovery == .ready, draft == snapshot else { return }
        pendingWrite?.cancel()
        session.record(draft)
        guard !draft.isEmpty || lastStored != nil || draftWriteFailed else { return }
        guard draft != lastStored || draftWriteFailed else { return }
        if draft.isEmpty || lastStored == nil || draft.photoIDs != lastStored?.photoIDs ||
            draft.day != lastStored?.day || scenePhase != .active {
            checkpoint()
        } else {
            pendingWrite = Task {
                do { try await Task.sleep(for: .milliseconds(350)) }
                catch { return }
                guard !Task.isCancelled else { return }
                checkpoint()
            }
        }
    }

    func checkpoint() {
        guard (embedded || readingLabel), recovery == .ready else { return }
        pendingWrite?.cancel()
        pendingWrite = nil
        let draft = snapshot
        guard draft != lastStored || draftWriteFailed else { return }
        do {
            // The editor may be offscreen when the diary removes its draft.
            if embedded, lastStored != nil, let mealStore, try !mealStore.hasDraftManifest() {
                invalidateRemovedMeal(at: mealStore.directory)
                return
            }
            if draft.isEmpty {
                if lastStored != nil || draftWriteFailed { try draftStore?.clear() }
                lastStored = nil
                session.record(draft)
            } else {
                session.record(draft)
                try draftStore?.save(draft, photos: session.photos)
                lastStored = draft
            }
            draftWriteFailed = false
        } catch {
            draftWriteFailed = true
        }
    }
}

private struct ScanLabelStyle: LabelStyle {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) { configuration.icon; configuration.title }.fixedSize(horizontal: true, vertical: false)
            VStack(spacing: 3) { configuration.icon; configuration.title.font(.caption.weight(.medium)) }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(enabled ? theme.ink : theme.muted)
        .padding(.horizontal, 3).padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 48)
        .background(theme.ink.opacity(0.055), in: RoundedRectangle(cornerRadius: 15))
        .contentShape(Rectangle())
    }
}

private struct CorrectionError: LocalizedError {
    var errorDescription: String? { "Couldn’t update this food. Your changes weren’t applied." }
}

private struct CorrectionSheet: View {
    @Environment(\.ainsiTheme) private var theme
    let draft: FoodDraft
    let summary: String
    let savedEntry: Bool
    @State var comment: String
    let update: @MainActor (FoodCorrection) -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var auth = Auth.shared
    @State private var showingLogin = false
    @FocusState private var focused: Bool
    @State private var needsPermission = false
    @State private var approved = false

    private var canAnalyse: Bool {
        #if DEBUG
        if CorrectionFixture.enabled { return true }
        #endif
        return auth.connected
    }

    private func submit() {
        focused = false
        guard canAnalyse else { showingLogin = true; return }
        guard let request = draft.correction(comment, summary: summary) else { return }
        #if DEBUG
        if CorrectionFixture.enabled && !UserDefaults.standard.bool(forKey: "testMealConsent") {
            update(request)
            return
        }
        #endif
        guard AnalysisConsent.shared.allowed else { needsPermission = true; return }
        update(request)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: MainTabLayout.gap) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(draft.name).font(.headline).fixedSize(horizontal: false, vertical: true)
                        TextField("What should change?", text: $comment, axis: .vertical)
                            .lineLimit(3...7).focused($focused)
                            .accessibilityIdentifier("correction.comment")
                    }.panel()
                    Button(action: submit) {
                        Text(canAnalyse ? "Update food" : "Sign in with ChatGPT")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .ainsiActionStyle(prominent: true).controlSize(.large)
                    .disabled(comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("correction.submit")
                    Text(savedEntry ? "OpenAI receives this saved food, its available ingredients and your comments. Original photos are not stored with diary entries." : "OpenAI receives this food, your comments, the original description, restaurant details and any photos available on this device. This uses your ChatGPT plan.")
                        .font(.footnote).foregroundStyle(theme.muted)
                }.padding(.vertical, MainTabLayout.top)
            }
            .mainTabPage()
            .navigationTitle("Correct food").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(isPresented: $showingLogin) { LoginScreen() }
            .sheet(isPresented: $needsPermission, onDismiss: {
                if approved {
                    approved = false
                    submit()
                }
            }) {
                AnalysisConsentSheet { approved = true }
            }
            .onAppear { focused = true }
        }.tint(theme.accent)
    }
}

struct FoodSource: View {
    @Environment(\.ainsiTheme) private var theme
    let item: Food

    private var source: (title: String, icon: String)? {
        switch item.sourceType {
        case "openfoodfacts": return ("Open Food Facts", "barcode.viewfinder")
        case "verified", "official": return ("Website", "link.circle.fill")
        case "merchant": return ("Delivery menu", "doc.text")
        case "label": return ("Photo", "text.viewfinder")
        case "menu": return ("Menu", "doc.text")
        case "estimate", "manual": return nil
        default: return ("Nutrition needed", "questionmark.circle")
        }
    }

    private var linkTitle: String {
        switch item.sourceType {
        case "manual": return "Original source"
        case "label": return "Photo · Web reference"
        case "estimate": return "Web reference"
        case "official", "verified": return "Nutrition source"
        default: return source?.title ?? "Source"
        }
    }

    var body: some View {
        if let url = item.sourceLink, let host = url.host {
            Link(destination: url) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(linkTitle).font(.caption).foregroundStyle(theme.muted)
                        Text(verbatim: host).font(.subheadline.bold())
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right.square").accessibilityHidden(true)
                }
                .foregroundStyle(theme.accent)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("\(linkTitle), \(host)")
            .accessibilityIdentifier("food.citation")
            .contextMenu {
                Button("Copy link", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = url.absoluteString
                }
                ShareLink(item: url)
            } preview: {
                Text(verbatim: url.absoluteString).font(.footnote).padding()
            }
        } else if let source {
            Label(source.title, systemImage: source.icon)
                .font(.caption.bold()).foregroundStyle(theme.accent)
                .accessibilityIdentifier("food.source")
        }
    }
}

// Let SwiftUI build this section after the parent has returned. Building the
// entire nutrient grid inline in each layout can exhaust the iPhone main stack.
private struct FoodEditorSection<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

private struct FoodEditor<QualityAction: View>: View {
    @Environment(\.ainsiTheme) private var theme
    @Binding var draft: FoodDraft
    var isManual = false
    let compact: Bool
    let shared: Bool
    let inlineShare: Binding<ShareAttachment?>?
    @ViewBuilder let qualityAction: () -> QualityAction
    @FocusState private var editingName: Bool
    @FocusState private var editingQuantity: Bool
    @FocusState private var editingNutrient: String?
    @State private var showingPortionOptions = false
    @State private var showingNutrition = false
    @State private var renaming = false
    @State private var chosenUnit: PortionUnit?
    // Preserve the selected number of servings while the first weight or volume is incomplete.
    @State private var measuringServings: Double?
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var unitWidth: CGFloat = 26
    @ScaledMetric(relativeTo: .title) private var calorieWidth: CGFloat = 128

    private var fieldLayout: AnyLayout {
        typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 8))
    }

    private var item: Food { draft.food ?? draft.original }

    var body: some View {
        if isManual {
            manualEntry
        } else if compact {
            FoodEditorSection { compactDetails }
        } else {
            details
        }
    }

    private var foodName: some View {
        HStack(alignment: .center, spacing: 8) {
            TextField("Food name", text: $draft.name, axis: .vertical)
                .focused($editingName)
                .lineLimit(1...(editingName ? 5 : 2))
                .font(.title3.bold()).frame(minHeight: 44)
                .accessibilityLabel("Food name").accessibilityIdentifier("food.name")
            foodActions
        }
    }

    @ViewBuilder private var foodActions: some View {
        if let food = draft.food, food.sourceType != "apple_health" {
            if let inlineShare {
                FoodShareButton(food: food, attachment: inlineShare)
                    .labelStyle(.iconOnly).buttonStyle(.plain).font(.title3)
                    .foregroundStyle(theme.accent).frame(minWidth: 44, minHeight: 44)
            }
            FavouriteButton(food: food, compact: true, identifier: "editor.favorite")
                .buttonStyle(.plain).font(.title3)
        } else if isManual {
            Button {
                editingName = true
            } label: {
                Image(systemName: "pencil").foregroundStyle(theme.muted)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Edit food name")
        }
    }

    private var servingDescription: some View {
        TextField("Serving description", text: $draft.portion, axis: .vertical)
            .lineLimit(1...3).font(.subheadline).frame(minHeight: 44).accessibilityIdentifier("food.portion")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !shared { FoodSource(item: item) }
            foodName
            if shared {
                quantityField
                consumedNutrition
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 12) {
                        servingDescription
                        portionOptions
                    }
                } label: {
                    Text("Portion options").font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("food.portionOptions")
                }
                FoodSource(item: item)
            } else {
                if draft.original.kcal == nil { consumedNutrition }
                servingDescription
            }
            if !item.restaurant.isEmpty {
                Label(item.restaurant, systemImage: "mappin").font(.caption).foregroundStyle(theme.muted)
            }
            if !shared {
                Divider()
                portionControls
                if draft.original.kcal != nil { consumedNutrition }
            }
            ingredientList
            qualityAction()
            if !item.note.isEmpty {
                Divider()
                foodNotes
            }
        }
    }

    @ViewBuilder private var ingredientList: some View {
        if let ingredients = draft.original.ingredients, !ingredients.isEmpty, let multiplier = draft.consumedMultiplier {
            if draft.recipeNutritionChanged {
                Text("Nutrition changes remove the old ingredient breakdown.")
                    .font(.footnote).foregroundStyle(theme.muted)
            } else if !draft.removeIngredients {
                IngredientBreakdown(ingredients: ingredients, multiplier: multiplier)
                    .frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder private var foodNotes: some View {
        if item.kcal == nil || item.sourceType == "openfoodfacts" || item.sourceType == "label" {
            Text(verbatim: item.note).font(.footnote).foregroundStyle(theme.muted)
        } else {
            DisclosureGroup("Food notes") {
                Text(verbatim: item.note).font(.footnote).foregroundStyle(theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            }.font(.subheadline).frame(minHeight: 44)
        }
    }

    private var compactDetails: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            if draft.original.name.isEmpty { foodName }
            CompactFoodQuantity(draft: $draft, chosenUnit: $chosenUnit)
                .padding(.top, 14).padding(.bottom, 8)
            DisclosureGroup(isExpanded: $showingPortionOptions) {
                VStack(alignment: .leading, spacing: 10) {
                    servingDescription
                    portionOptions
                }.padding(.bottom, 10)
            } label: {
                Text("Portion options").font(.subheadline.weight(.medium)).frame(minHeight: 44)
                    .accessibilityIdentifier("food.portionOptions")
            }
            Divider()
            DisclosureGroup(isExpanded: $showingNutrition) {
                consumedNutrition
                qualityAction()
            } label: {
                Text("Nutrition").font(.subheadline.weight(.medium)).frame(minHeight: 44)
                    .accessibilityIdentifier("food.nutritionDetails")
            }
            if draft.original.ingredients?.isEmpty == false, draft.consumedMultiplier != nil,
               draft.recipeNutritionChanged || !draft.removeIngredients {
                Divider()
                ingredientList
            }
            if !item.note.isEmpty {
                Divider()
                foodNotes
            }
            FoodSource(item: item)
            if !item.restaurant.isEmpty {
                Label(item.restaurant, systemImage: "mappin").font(.caption).foregroundStyle(theme.muted)
                    .padding(.vertical, 8)
            }
            if !draft.original.name.isEmpty {
                Divider()
                if renaming {
                    foodName.onAppear { editingName = true }
                } else {
                    HStack {
                        Button { renaming = true } label: {
                            Label("Rename", systemImage: "pencil")
                                .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                        }.accessibilityIdentifier("food.rename")
                        Spacer()
                        foodActions
                    }.foregroundStyle(theme.accent)
                }
            }
        }
        .onAppear {
            if draft.portionNutritionText(for: .kcal, editing: false).isEmpty || draft.nutrientConflict != nil {
                showingNutrition = true
            }
        }
    }

    private var manualEntry: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Food name").font(.subheadline).foregroundStyle(theme.muted).accessibilityHidden(true)
                foodName
                Divider()
                if !showingPortionOptions {
                    manualAmount
                    if draft.canUseServingVolumeForDrink {
                        Divider()
                        drinkToggle
                    }
                    Divider()
                }
                DisclosureGroup(isExpanded: $showingPortionOptions) {
                    VStack(alignment: .leading, spacing: 8) {
                        servingDescription
                        portionControls
                    }
                } label: {
                    Text("Portion options").font(.subheadline.weight(.medium))
                        .frame(minHeight: 36)
                        .accessibilityIdentifier("food.portionOptions")
                }
                .onChange(of: showingPortionOptions) { _, open in
                    if open {
                        if measuringServings != nil && draft.consumedMultiplier == nil {
                            chooseAmountUnit(.serving)
                        }
                        measuringServings = nil
                    }
                }
            }
            .panel()
            Text(nutritionHeading)
                .font(.title3.bold()).padding(.horizontal, 8)
                .accessibilityAddTraits(.isHeader)
            fieldLayout {
                Text("Calories").font(.body.weight(.medium))
                Spacer(minLength: 0)
                manualNutrient("Calories, kilocalories", .kcal, suffix: "kcal")
                    .frame(maxWidth: calorieWidth)
            }
            .panel()
            HStack(alignment: .firstTextBaseline) {
                Text("Macros").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Optional").font(.subheadline).foregroundStyle(theme.muted)
            }.padding(.horizontal, 8)
            VStack(alignment: .leading, spacing: 12) {
                let layout = typeSize >= .xLarge
                    ? AnyLayout(VStackLayout(spacing: 12))
                    : AnyLayout(HStackLayout(spacing: 16))
                layout {
                    manualMacro("Protein", .protein, theme.protein)
                    manualMacro("Fat", .fat, theme.fat)
                }
                layout {
                    manualMacro("Carbs", .carbs, theme.carbs)
                    manualMacro("Fibre", .fiber, theme.fibre)
                }
                if let warning = nutrientWarning {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.footnote.weight(.medium)).accessibilityIdentifier("food.nutrientWarning")
                }
                Divider()
                additionalNutrients
            }.panel()
        }
    }

    private var nutritionHeading: String {
        guard draft.consumedMultiplier != nil else { return "Nutrition" }
        return "Nutrition for " + draft.quantity + " " + (draft.unit.isHundredUnit
            ? draft.unit.quantitySuffix : draft.unit.title(for: draft.quantity))
    }

    private var amountUnits: [PortionUnit] {
        if draft.canDefineManualServing && (measuringServings != nil ||
           (draft.unit == .serving && draft.gramsPerServing.isEmpty && draft.millilitresPerServing.isEmpty)) {
            return [.serving, .grams, .millilitres]
        }
        return draft.availableUnits
    }

    private func chooseAmountUnit(_ next: PortionUnit) {
        guard next != draft.unit else { return }
        editingQuantity = false
        if next == .serving, let servings = measuringServings, draft.consumedMultiplier == nil {
            draft.defineManualServing("", in: draft.unit)
            draft.percent = FoodDraft.format(servings * 100)
        }
        if draft.selectUnit(next) {
            measuringServings = nil
        } else if draft.canDefineManualServing, next == .grams || next == .millilitres {
            let servings = measuringServings ?? draft.consumedMultiplier ?? 1
            let input = draft.unit == .serving && draft.quantity == "1" ? "" : draft.quantity
            draft.defineManualServing(input, in: next, servings: servings)
            measuringServings = servings
            editingQuantity = true
        }
    }

    private var manualAmount: some View {
        let input = Binding(
            get: { draft.quantity },
            set: { value in
                if let servings = measuringServings, draft.canDefineManualServing {
                    draft.defineManualServing(value, in: draft.unit, servings: servings)
                } else {
                    draft.quantity = value
                }
            }
        )
        return fieldLayout {
            Text("Amount").font(.body.weight(.medium))
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                TextField("—", text: input)
                    .focused($editingQuantity)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .font(.headline).monospacedDigit()
                    .padding(.horizontal, 10)
                    .frame(minWidth: 60, maxWidth: 110, minHeight: 44)
                    .background(theme.bg, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("Food quantity")
                    .accessibilityIdentifier("food.quantity")
                Menu {
                    ForEach(amountUnits) { unit in
                        Button {
                            chooseAmountUnit(unit)
                        } label: {
                            if draft.unit == unit { Label(unit.title, systemImage: "checkmark") }
                            else { Text(unit.title) }
                        }
                        .accessibilityIdentifier("food.unit." + unit.rawValue)
                    }
                } label: {
                    HStack(spacing: 7) {
                        Text(draft.unit.isHundredUnit ? draft.unit.quantitySuffix : draft.unit.title(for: draft.quantity))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold)).foregroundStyle(theme.muted)
                    }
                    .padding(.horizontal, 10)
                    .frame(minWidth: 68, minHeight: 44)
                    .font(.subheadline.weight(.medium)).foregroundStyle(theme.ink)
                    .background(theme.bg, in: RoundedRectangle(cornerRadius: 12))
                }
                .accessibilityLabel("Amount unit")
                .accessibilityValue(draft.unit.title)
                .accessibilityIdentifier("food.amountUnit")
            }
        }
    }

    private func manualMacro(_ label: String, _ nutrient: FoodDraft.PrimaryNutrient, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(label).font(.subheadline)
            Spacer(minLength: 0)
            manualNutrient(label + ", grams", nutrient, suffix: "g")
                .frame(minWidth: 55, maxWidth: typeSize >= .xLarge ? 128 : 80)
        }
        .frame(maxWidth: .infinity)
    }

    private func manualNutrient(_ name: String, _ nutrient: FoodDraft.PrimaryNutrient, suffix: String) -> some View {
        HStack(spacing: 5) {
            nutritionInput(name, nutrient)
                .font(.headline).multilineTextAlignment(.trailing)
                .frame(minHeight: 44)
            Text(suffix).font(.footnote).foregroundStyle(theme.muted).fixedSize()
        }
        .padding(.horizontal, 9)
        .background(theme.bg, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            if editingNutrient == nutrient.rawValue {
                RoundedRectangle(cornerRadius: 12).strokeBorder(theme.accent, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    private var portionControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            quantityField
            portionOptions
        }
    }

    private var quantityField: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                fieldLayout {
                    Text("Quantity").font(.headline)
                    HStack(spacing: 6) {
                        TextField("—", text: $draft.quantity)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            .focused($editingQuantity)
                            .font(.system(.title2, design: .rounded, weight: .bold)).monospacedDigit()
                            .frame(minWidth: 60, maxWidth: .infinity, minHeight: 52)
                            .accessibilityLabel("Food quantity").accessibilityIdentifier("food.quantity")
                        Text(draft.unit.isHundredUnit ? draft.unit.quantitySuffix : draft.unit.title(for: draft.quantity))
                            .font(.subheadline).foregroundStyle(theme.muted)
                            .accessibilityHidden(draft.unit.isHundredUnit)
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, editingQuantity ? 0 : 12)
                .frame(maxWidth: .infinity, minHeight: 52)
                .contentShape(Rectangle())
                .onTapGesture { editingQuantity = true }
                if editingQuantity {
                    Button { draft.quantity = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(theme.muted)
                            .frame(width: 44, height: 52).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(draft.quantity.isEmpty)
                    .accessibilityLabel("Clear quantity")
                    .accessibilityIdentifier("food.quantity.clear")
                }
            }
            .background(theme.bg, in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(editingQuantity ? theme.accent : theme.muted.opacity(0.3), lineWidth: editingQuantity ? 2 : 1)
                    .allowsHitTesting(false)
            }
            .background { if editingQuantity { QuantityEditingArea() } }
            .onChange(of: editingQuantity) { _, focused in
                guard focused else { return }
                // Wait for the initial tap to place the caret. Later taps can edit one digit.
                DispatchQueue.main.async {
                    guard editingQuantity else { return }
                    UIApplication.shared.sendAction(#selector(UIResponderStandardEditActions.selectAll(_:)),
                                                    to: nil, from: nil, for: nil)
                }
            }
            if let equation = draft.unit.equation(draft.quantity) {
                Text(equation).font(.subheadline.bold()).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(draft.unit.equation(draft.quantity, spoken: true) ?? equation)
                    .accessibilityIdentifier("food.quantityEquation")
            }
        }
    }

    private var portionOptions: some View {
        let selected = compact ? draft.compactUnit(choosing: chosenUnit) : draft.unit
        let count = compact ? draft.compactCountInfo : nil
        return VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 205 : 108), spacing: 8)], spacing: 8) {
                ForEach(draft.availableUnits) { unit in
                    Button {
                        if draft.selectUnit(unit), compact { chosenUnit = unit }
                    } label: {
                        Text(unit == count?.basis ? count?.label.plural ?? unit.title : unit.title).font(.subheadline.bold())
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 30)
                    }.ainsiActionStyle(prominent: selected == unit)
                        .disabled(draft.consumedMultiplier == nil)
                        .accessibilityIdentifier("food.unit." + unit.rawValue)
                        .accessibilityAddTraits(selected == unit ? .isSelected : [])
                }
            }
            if !compact {
                fieldLayout {
                    Button {
                        if draft.selectUnit(.serving) { draft.quantity = "0.5" }
                    } label: { Text("½ serving").font(.caption.bold()).frame(minHeight: 28) }
                        .disabled(draft.consumedMultiplier == nil)
                        .accessibilityIdentifier("food.half")
                    Button { draft.percent = "100" } label: {
                        Text("Full amount").font(.caption.bold()).frame(minHeight: 28)
                    }.accessibilityIdentifier("food.full")
                }.ainsiActionStyle()
            }
            fieldLayout {
                let reference = count?.basis == .serving ? count?.label.singular ?? "serving" : "serving"
                Text("1 \(reference) =").fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("food.referenceSize")
                if let pieces = draft.original.resolvedPiecesPerServing {
                    Text(count?.label.display(Double(pieces)) ?? PortionUnit.piece.display(Double(pieces)))
                        .fixedSize(horizontal: false, vertical: true)
                }
                servingMeasurement("Weight per serving in grams", "servingGrams", $draft.gramsPerServing, unit: "g")
                servingMeasurement("Volume per serving in millilitres", "servingMillilitres", $draft.millilitresPerServing, unit: "mL")
            }
            .font(.footnote).foregroundStyle(theme.muted)
            if draft.canUseServingVolumeForDrink { drinkToggle }
        }
    }

    private var drinkToggle: some View {
        Toggle(isOn: $draft.countAsDrink) {
            Label {
                Text("Count towards fluids").font(.subheadline)
            } icon: {
                Image(systemName: "drop.fill")
                    .foregroundStyle(theme.heroAppearance == .dark ? Color.cyan : Color.blue)
            }
            let amount = draft.additionalNutritionText(for: .quality(.fluidsMl))
            if draft.countAsDrink && !amount.isEmpty {
                Text(amount + " mL towards fluids")
                    .font(.caption).foregroundStyle(theme.muted)
            }
        }
        .tint(theme.positive)
        .frame(minHeight: 44)
        .accessibilityIdentifier("food.countAsDrink")
    }

    private var consumedNutrition: some View {
        FoodEditorSection { nutritionPanel }
    }

    private var nutritionPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if compact {
                    Text("Calories").font(.subheadline.weight(.medium))
                    Spacer(minLength: 0)
                }
                portionNutrient("Calories, kilocalories", .kcal)
                    .font(compact ? .title3.weight(.semibold) : .system(.title, design: .rounded, weight: .bold))
                    .multilineTextAlignment(compact ? .trailing : .leading)
                    .frame(maxWidth: compact ? 96 : calorieWidth)
                Text("kcal").font(.subheadline).foregroundStyle(theme.muted)
            }
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                if typeSize >= .xxLarge {
                    GridRow(alignment: .top) {
                        macroField("Protein", .protein)
                        macroField("Fat", .fat)
                    }
                    GridRow(alignment: .top) {
                        macroField("Carbs", .carbs)
                        macroField("Fibre", .fiber)
                    }
                } else {
                    GridRow(alignment: .top) {
                        macroField("Protein", .protein)
                        macroField("Fat", .fat)
                        macroField("Carbs", .carbs)
                        macroField("Fibre", .fiber)
                    }
                }
            }
            if let warning = nutrientWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.footnote.weight(.medium))
                    .accessibilityIdentifier("food.nutrientWarning")
            }
            additionalNutrients
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.bg, in: RoundedRectangle(cornerRadius: 18))
    }

    private func servingMeasurement(_ name: String, _ id: String, _ value: Binding<String>, unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            numberField(name, id, value)
                .foregroundStyle(theme.ink)
                .padding(.horizontal, 6).frame(minWidth: 44, maxWidth: 120, minHeight: 44)
                .background(theme.bg, in: RoundedRectangle(cornerRadius: 8))
            Text(unit).fixedSize()
        }
    }

    private func macroField(_ label: String, _ field: FoodDraft.PrimaryNutrient) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label + ", g").font(.caption2).foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            portionNutrient(label + ", grams", field)
                .font(compact ? .subheadline.weight(.semibold) : .caption.bold())
                .multilineTextAlignment(compact ? .center : .leading)
        }
    }

    private func nutritionInput(_ name: String, _ field: FoodDraft.PrimaryNutrient) -> some View {
        let id = field.rawValue
        let input = Binding(
            get: { draft.portionNutritionText(for: field, editing: editingNutrient == id, roundMacros: !compact) },
            set: { draft.setPortionNutrition($0, for: field) }
        )
        return numberField(name, id, input)
            .disabled(draft.consumedMultiplier == nil)
    }

    private func portionNutrient(_ name: String, _ field: FoodDraft.PrimaryNutrient) -> some View {
        nutritionInput(name, field)
            .padding(.horizontal, 6).frame(minWidth: 44, minHeight: 44)
            .background(theme.panel, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                if editingNutrient == field.rawValue {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(theme.accent, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
    }

    private var additionalNutrients: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                if isManual { qualityAction() }
                Text("For the selected quantity")
                    .font(.footnote).foregroundStyle(theme.muted)
                let food = draft.food
                labelField("Saturated fat", .saturatedFat)
                if let food, let percent = QualityReport.sum(.saturated, [food]).value {
                    Text(percent.formatted(.number.precision(.fractionLength(0...1)).locale(journalLocale)) + "% of energy")
                        .font(.caption).foregroundStyle(theme.muted)
                }
                labelField("Total sugars", .sugars)
                labelField("Free sugars", .quality(.freeSugarsG))
                Text("Include added sugars, honey, syrups and sugars from juice or purée.")
                    .font(.footnote).foregroundStyle(theme.muted)
                Divider()
                labelField("Salt", .salt)
                labelField("Sodium", .sodium, unit: "mg")
                Divider()
                labelField("Fluids", .quality(.fluidsMl), unit: "mL")
                labelField("Water", .quality(.waterMl), unit: "mL")
                Text("Count all drinks in Fluids, including plain water. For tea or coffee, enter only Fluids.")
                    .font(.footnote).foregroundStyle(theme.muted)
                Divider()
                labelField("Fruit & veg", .quality(.fruitVegG))
                labelField("Cooked pulses", .quality(.legumesG))
                labelField("Juice & smoothies", .quality(.juiceMl), unit: "mL")
                Text("Exclude potatoes, pulses and juice from Fruit & veg. Enter 0 for none or leave unknown amounts blank.")
                    .font(.footnote).foregroundStyle(theme.muted)
                if let food {
                    let produce = QualityReport.sum(.produce, [food])
                    if produce.value != nil {
                        Text("Including eligible pulses and juice · " + produce.amount)
                            .font(.caption).foregroundStyle(theme.muted)
                    }
                    Divider()
                    QualityFoodDetails(food: food)
                }
            }.padding(.top, 12)
        } label: {
            Text("More nutrients").font(.subheadline.weight(.medium))
                .frame(minHeight: 44)
                .accessibilityIdentifier("food.moreEditor")
        }
    }

    private var nutrientWarning: String? {
        if let conflict = draft.nutrientConflict { return conflict }
        guard let food = draft.food, food.sourceType == "manual" else { return nil }
        if let sugars = food.sugars, let carbs = food.carbs, sugars > carbs {
            return "Total sugars exceed carbs. Check both amounts."
        }
        return nil
    }

    private func numberField(_ name: String, _ id: String, _ value: Binding<String>, prompt: String? = nil) -> some View {
        TextField("—", text: value, prompt: prompt.map { Text($0).foregroundColor(theme.ink) })
            .focused($editingNutrient, equals: id)
            .keyboardType(.decimalPad).monospacedDigit()
            .accessibilityLabel(name)
            .accessibilityIdentifier("food." + id)
    }

    private func labelField(_ name: String, _ field: FoodDraft.AdditionalNutrient, unit: String = "g") -> some View {
        let reading = field == .sugars ? item.nutrients[\.sugars] : nil
        let prompt = reading.flatMap { value -> String? in
            guard value.isLowerBound, let multiplier = draft.consumedMultiplier else { return nil }
            return "≥ " + FoodDraft.format(value.value * multiplier)
        }
        let input = Binding<String>(
            get: { draft.additionalNutritionText(for: field) },
            set: { draft.setAdditionalNutrition($0, for: field) }
        )
        return fieldLayout {
            Text(name).font(.subheadline)
            HStack {
                Spacer(minLength: 0)
                numberField(name + ", " + unit, field.id, input, prompt: prompt)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 130, minHeight: 44)
                    .disabled(draft.consumedMultiplier == nil)
                Text(unit).font(.subheadline).foregroundStyle(theme.muted)
                    .fixedSize().frame(minWidth: unitWidth, alignment: .trailing)
            }
        }
    }
}

struct RegionPicker: View {
    @Environment(\.ainsiTheme) private var theme
    var title = "Preferred country"
    var preferredCountry: String?
    var select: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    static func name(_ code: String) -> String {
        Locale(identifier: "en_GB").localizedString(forRegionCode: code) ?? code
    }

    private static let countries = Locale.Region.isoRegions.map(\.identifier).filter { $0.count == 2 }
        .sorted { name($0).localizedCompare(name($1)) == .orderedAscending }

    private func matches(_ code: String) -> Bool {
        if query.isEmpty || code.localizedCaseInsensitiveContains(query) { return true }
        let russian = Locale(identifier: "ru").localizedString(forRegionCode: code) ?? ""
        return Self.name(code).localizedCaseInsensitiveContains(query) || russian.localizedCaseInsensitiveContains(query)
    }

    var body: some View {
        if preferredCountry != nil {
            choices
        } else {
            NavigationStack {
                choices.toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            }
        }
    }

    private var choices: some View {
        List {
            if let preferredCountry, query.isEmpty {
                Section {
                    row(preferredCountry)
                } header: {
                    Text("For new meals")
                } footer: {
                    Text("Helps identify local products and portions. Existing drafts keep their original country.")
                }
            }
            Section {
                ForEach(Self.countries.filter { ($0 != preferredCountry || !query.isEmpty) && matches($0) }, id: \.self) { code in
                    row(code)
                }
            } header: {
                if preferredCountry != nil && query.isEmpty { Text("Other countries") }
            }
        }
        .settingsPage(title, theme: theme)
        .searchable(text: $query, prompt: "Country or code")
    }

    private func row(_ code: String) -> some View {
        Button {
            select(code)
            dismiss()
        } label: {
            HStack {
                Text(Self.name(code)).foregroundStyle(theme.ink)
                Spacer()
                if code == preferredCountry {
                    Image(systemName: "checkmark").foregroundStyle(theme.accent)
                        .accessibilityHidden(true)
                }
                Text(code).foregroundStyle(theme.muted)
            }
        }
        .accessibilityAddTraits(code == preferredCountry ? .isSelected : [])
        .listRowBackground(theme.panel)
    }
}

private struct CameraView: UIViewControllerRepresentable {
    @Binding var image: UIImage?
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ camera: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let view: CameraView
        init(_ view: CameraView) { self.view = view }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            view.image = info[.originalImage] as? UIImage
            view.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { view.dismiss() }
    }
}

private struct AnalysisPhotoPreview: View {
    @Environment(\.ainsiTheme) private var theme
    let photo: CapturePhoto
    @Environment(\.dismiss) private var dismiss
    @State private var preview: Data?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if let preview, let image = UIImage(data: preview) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .accessibilityLabel("Photo for analysis")
                        .accessibilityIdentifier("scan.preview")
                    Text(preview == photo.jpeg
                         ? "The whole photo will be sent. Check for private details."
                         : "The order header and footer were trimmed. Check that all your food is visible.")
                        .font(.subheadline).multilineTextAlignment(.center)
                } else { ProgressView() }
            }
            .padding().frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.bg).foregroundStyle(theme.ink)
            .navigationTitle("Photo for analysis").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }.accessibilityIdentifier("scan.previewClose")
            } }
            .task { preview = await ReceiptPrivacy.prepare(photo.jpeg) }
        }
    }
}
