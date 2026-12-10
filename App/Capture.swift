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
    let id = UUID()
    let store: CaptureDraftStore
    let restoresDraft: Bool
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
                let result = try await AnalysisPause.$current.withValue(pause) {
                    let result = try await analyze(correction, saved: saved, country: country, id: id)
                    try await AnalysisPause.checkpoint()
                    return result
                }
                guard runID == id else { return }
                try apply(result, to: correction)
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
    @ScaledMetric(relativeTo: .caption) private var actionWidth: CGFloat = 94
    let day: String
    let manual: Bool
    let editing: Food?
    let reusing: Food?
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
    @State private var qualityRequest: FoodDraft?
    @State private var failedQualityID: UUID?
    let onAddToSelection: (([Food]) -> Void)?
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
    @State private var showingManual = false
    private enum FoodList: String, Identifiable {
        case recent, favorites
        var id: String { rawValue }
    }
    @State private var foodList: FoodList?
    @State private var showingPrivacy = false
    @State private var showingRestaurant = false
    @State private var confirmingDelete = false
    @State private var error: String?
    @State private var analysisInterruption: String?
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

    init(day: String, manual: Bool, editing: Food? = nil, reusing: Food? = nil, repeating: [Food] = [], embedded: Bool = false, barcode: String? = nil,
         mealRequest: CaptureMealRequest? = nil,
         resumedWork: CaptureWork? = nil, onMinimize: ((CaptureWork) -> Void)? = nil,
         initialName: String = "", onAddToSelection: (([Food]) -> Void)? = nil,
         onDatePinned: ((Bool) -> Void)? = nil, onLoggedDay: ((String) -> Void)? = nil, onSaved: (() -> Void)? = nil) {
        self.day = day
        self.manual = manual
        self.editing = editing
        self.reusing = reusing ?? repeating.first
        self.onAddToSelection = onAddToSelection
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
    private var orderReview: Bool { (embedded || reusing != nil) && session.drafts.usesOrderReview }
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
        if task != nil { return barcode == nil ? "Review foods" : "Review product" }
        if barcode != nil { return reviewing ? "Review product" : readingLabel ? "Nutrition label" : "Barcode" }
        if editing != nil { return "Edit food" }
        if session.drafts.count > 1 { return "Review foods" }
        if reusing != nil { return "Review food" }
        if manual { return "New food" }
        return reviewing ? "Review foods" : "Add food"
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
                      foodList == nil, correcting == nil, !pickingPlace, !pickingRegion,
                      !showingLogin, !pickingDay else { return }
                keyboardVisible = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardVisible = false
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if work.updating, let onMinimize {
                        Button {
                            onMinimize(work)
                        } label: {
                            Image(systemName: "chevron.down").frame(minWidth: 44, minHeight: 44)
                        }.accessibilityLabel("Minimize").accessibilityIdentifier("correction.minimize")
                    } else if embedded {
                        if !needsRecovery && !snapshot.isEmpty {
                            Button("New meal", systemImage: "plus", action: startNew)
                                .accessibilityIdentifier("scan.new")
                        }
                    } else {
                        Button("Close") {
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
                        Button("Done") { hideKeyboard(); checkpoint() }
                    } else if !work.updating && task == nil && embedded && !needsRecovery && !snapshot.isEmpty {
                        Button("Clear") { confirmingDiscard = true }
                            .accessibilityIdentifier("scan.clear")
                            .confirmationDialog("Discard the entire draft?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                                Button("Discard draft", role: .destructive, action: resetDraft)
                            }
                    }
                }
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
                    if !place.country.isEmpty { selectCountry(place.country.uppercased()) }
                }
            }
            .sheet(isPresented: $pickingRegion) {
                RegionPicker { code in
                    if country != code {
                        session.city = ""
                        session.website = ""
                    }
                    selectCountry(code)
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
            .sheet(isPresented: $showingManual) {
                Capture(day: loggingDay, manual: true, onLoggedDay: onLoggedDay, onSaved: {
                    showingManual = false
                    onSaved?()
                })
            }
            .sheet(item: $foodList) { list in
                RecentFoodsSheet(day: loggingDay, onLoggedDay: onLoggedDay, onSaved: {
                    foodList = nil
                    onSaved?()
                }, favoritesOnly: list == .favorites)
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
                    autoFill = true
                    qualityRequest = session.drafts.first
                }
                Button("Keep manual", role: .cancel) { autoFill = false }
            } message: {
                Text("After each scan, Ainsi can send the product name, ingredients, serving and nutrition to OpenAI. Change this in Settings or Barcode.")
            }
            .alert("Analysis interrupted", isPresented: Binding(
                get: { scenePhase == .active && analysisInterruption != nil },
                set: { if !$0 && scenePhase == .active { analysisInterruption = nil } }
            )) {
                Button("Try again", action: startAnalysis)
                Button("Keep editing", role: .cancel) {}
            } message: { Text(analysisInterruption ?? "") }
            .alert("Unable to continue", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) {
                Button("Close", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
        .tint(theme.accent)
        .interactiveDismissDisabled(hasSheetChanges)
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
        .onChange(of: session.pinned || loadingPhotos || showingManual || foodList != nil || scannedBarcode != nil || showingBarcodeScanner) { _, pinned in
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

    private var content: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: MainTabLayout.gap) {
                    if !work.updating && (!needsRecovery || recovery == .offered) { dateField }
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

    @ViewBuilder private var dateField: some View {
        let key = recovery == .offered ? lastStored?.day ?? day : loggingDay
        let date = Day.date(key).formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "en_GB")))
        let shortDate = Day.date(key).formatted(.dateTime.day().month(.abbreviated).year().locale(journalLocale))
        let label = Label(typeSize.isAccessibilitySize ? shortDate : "Logging for " + date, systemImage: "calendar")
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
        Button { pickingDay = true } label: {
            HStack {
                label
                if !needsRecovery && onAddToSelection == nil { Image(systemName: "chevron.down").font(.caption.bold()).accessibilityHidden(true) }
            }.frame(minHeight: 44)
        }
        .disabled(needsRecovery || onAddToSelection != nil)
        .accessibilityLabel("Logging for " + date)
        .accessibilityIdentifier(embedded || editing != nil ? "scan.day" : "food.day")
    }

    @ViewBuilder private var choosePhoto: some View {
        if barcode == nil {
            VStack(alignment: .leading, spacing: 8) {
                Label("What did you eat?", systemImage: "text.bubble").font(.headline)
                TextField(typeSize.isAccessibilitySize ? "Eggs and toast" : "Two eggs, toast and coffee with milk", text: $work.session.note, axis: .vertical)
                    .lineLimit(2...7).accessibilityIdentifier("scan.note")
            }.panel()
        }
        else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Include the nutrition table and product name.")
                    .font(.subheadline)
                TextField("Product name or portion (optional)", text: $work.session.note, axis: .vertical)
                    .accessibilityIdentifier("scan.note")
            }.panel()
        }
        foodOptions
        if barcode == nil {
            restaurantOptions
        }
        else {
            Button("Enter manually", action: enterBarcodeManually)
                .ainsiActionStyle().accessibilityIdentifier("barcode.manual")
        }
        if task == nil {
            DisclosureGroup(isExpanded: $showingPrivacy) {
                Text(barcode != nil ? "Analyze sends your photos and description to OpenAI. Ainsi keeps photos on this device until you log or discard the draft. Only product details sync through iCloud." : "Draft text and results sync through iCloud. Ainsi keeps photos on this device until you log or discard the draft. Analyze sends your description, photos and restaurant details to OpenAI. Ainsi tries to trim order numbers, payment and delivery details on recognised English Deliveroo receipts. Other images may be sent in full. Crop private details before adding photos. Apple Maps uses your location for nearby search.")
                    .font(.caption).foregroundStyle(theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Label("How analysis uses your data", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(theme.muted)
            }.accessibilityIdentifier("scan.privacy")
        }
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
            let columns: [GridItem] = if typeSize.isAccessibilitySize {
                [GridItem(.flexible())]
            } else if barcode != nil {
                [GridItem(.flexible(), spacing: 8), GridItem(.flexible())]
            } else {
                [GridItem(.adaptive(minimum: actionWidth), spacing: 8)]
            }
            LazyVGrid(columns: columns, spacing: 10) {
                let cameraAvailable = UIImagePickerController.isSourceTypeAvailable(.camera)
                Group {
                    Button {
                        Task {
                            if await AVCaptureDevice.requestAccess(for: .video) { showingCamera = true }
                            else { cameraDenied = true }
                        }
                    } label: {
                        Label("Camera", systemImage: "camera.fill").frame(maxWidth: .infinity)
                    }.accessibilityIdentifier("scan.camera")
                        .disabled(!cameraAvailable || session.photos.count >= Analyzer.maximumImages)
                }
                PhotosPicker(selection: $selected, maxSelectionCount: max(1, Analyzer.maximumImages - session.photos.count), matching: .images) {
                    Label("Library", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                }.accessibilityIdentifier("scan.photos")
                    .disabled(session.photos.count >= Analyzer.maximumImages)
                if barcode == nil {
                    Button {
                        hideKeyboard()
                        checkpoint()
                        showingBarcodeScanner = true
                    } label: {
                        Label("Barcode", systemImage: "barcode.viewfinder").frame(maxWidth: .infinity)
                    }.accessibilityIdentifier("scan.barcode")
                    Button { showingManual = true } label: {
                        Label("Manual", systemImage: "square.and.pencil").frame(maxWidth: .infinity)
                    }.accessibilityIdentifier("scan.manual")
                    Button { foodList = .recent } label: {
                        Label("Recent", systemImage: "clock.arrow.circlepath").frame(maxWidth: .infinity)
                    }.accessibilityIdentifier("scan.recent")
                    Button { foodList = .favorites } label: {
                        Label("Favorites", systemImage: "heart").frame(maxWidth: .infinity)
                    }.accessibilityIdentifier("scan.favorites")
                }
            }
            .labelStyle(ScanLabelStyle())
            .font(.subheadline.bold()).ainsiActionStyle().controlSize(.regular)
            .disabled(loadingPhotos)
            if loadingPhotos { ProgressView("Loading photos…").font(.subheadline) }
            #if DEBUG && targetEnvironment(simulator)
            if UserDefaults.standard.string(forKey: "testDiary") != nil {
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
        }.panel()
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
                        Text("Preferred country").foregroundStyle(theme.muted)
                        Spacer()
                        Text(RegionPicker.name(country)).multilineTextAlignment(.trailing)
                        Image(systemName: "chevron.down").font(.caption.bold())
                    }.font(.subheadline)
                }.accessibilityIdentifier("scan.country")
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
        if draft.needsQualityEstimate, auth.connected, !isTestDiary {
            if autoFill == true { qualityRequest = draft }
            else if autoFill == nil { chooseAutoFill = true }
        }
    }

    @MainActor private func estimateQuality(_ request: FoodDraft) async {
        guard let food = request.food, !isTestDiary else { qualityRequest = nil; return }
        defer {
            if !Task.isCancelled, qualityRequest == request { qualityRequest = nil }
        }
        do {
            let result = try await Analyzer.enrichQuality(food)
            guard !Task.isCancelled, qualityRequest == request,
                  let index = session.drafts.firstIndex(where: { $0.id == request.id }) else { return }
            guard let updated = session.drafts[index].enriched(with: result, requestedFor: request) else {
                failedQualityID = request.id
                return
            }
            session.drafts[index] = updated
            if let barcode, initialDrafts == [request] {
                initialDrafts = [FoodDraft(result)]
                if barcodeAttempt == 0 { try? store.barcodeStore.save(result, code: barcode) }
            }
        } catch {
            if !Task.isCancelled, qualityRequest == request { failedQualityID = request.id }
        }
    }

    @ViewBuilder private func qualityAction(_ draft: FoodDraft) -> some View {
        if draft.canFillMissingNutrients, qualityRequest?.id != draft.id {
            VStack(alignment: .leading, spacing: 4) {
                if failedQualityID == draft.id {
                    Text("Couldn’t fill in missing nutrients. You can still save this food.")
                        .font(.footnote).foregroundStyle(theme.muted)
                }
                Button {
                    hideKeyboard()
                    guard auth.connected else { showingLogin = true; return }
                    failedQualityID = nil
                    qualityRequest = draft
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
        } else if !session.summary.isEmpty {
            DisclosureGroup("Analysis notes") {
                Text(session.summary).font(.subheadline).foregroundStyle(theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
            }.font(.subheadline).accessibilityIdentifier("food.summary")
        }
        ForEach(session.drafts) { draft in
            reviewRow($work.session.drafts.editor(for: draft)).id(draft.id)
        }
        if editing == nil && barcode == nil {
            Button {
                hideKeyboard()
                let draft = FoodDraft(Food())
                session.drafts.append(draft)
                if orderReview { expandedFood = draft.id }
            } label: {
                Label("Add another food", systemImage: "plus")
                    .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 28)
            }.ainsiActionStyle().accessibilityIdentifier("food.addAnother")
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
        } else if !manual && reusing == nil {
            Button("Back to description and photos") { confirmingBack = true }
                .font(.subheadline)
                .confirmationDialog("Discard these results and edits? Your description and photos will stay.",
                                    isPresented: $confirmingBack, titleVisibility: .visible) {
                    Button("Discard results", role: .destructive) {
                        session.drafts.removeAll()
                        expandedFood = nil
                        session.summary = ""
                        checkpoint()
                    }
                }
        }
    }

    private var orderHeader: some View {
        let allSelected = session.drafts.allSatisfy { $0.isExcluded != true }
        return CardPair(alignment: .center) {
            Text("What did you eat?").font(.headline)
        } trailing: {
            Button(allSelected ? "Deselect all" : "Select all") {
                for index in session.drafts.indices { session.drafts[index].isExcluded = allSelected }
                UISelectionFeedbackGenerator().selectionChanged()
            }
            .font(.subheadline.bold())
            .frame(minHeight: 44)
            .accessibilityIdentifier("food.selectAll")
        }
    }

    private func reviewRow(_ binding: Binding<FoodDraft>) -> some View {
        let draft = binding.wrappedValue
        let expanded = expandedFood == draft.id
        return VStack(spacing: 12) {
            if orderReview {
                OrderFoodRow(draft: binding, expanded: expanded) {
                    hideKeyboard()
                    withAnimation(reviewAnimation) { expandedFood = expanded ? nil : draft.id }
                }
            }
            if !orderReview || expanded {
                if orderReview { Divider() }
                let canCorrect = editing != nil || (embedded && (draft.correctionComments != nil || draft.original.sourceType != "manual")
                    && (!session.photos.isEmpty || !session.note.isEmpty))
                FoodEditor(draft: binding, onCorrect: canCorrect ? {
                    hideKeyboard()
                    correcting = draft
                } : nil) { qualityAction(draft) }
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
        }
        .padding(orderReview && !expanded ? 10 : 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.panel, in: RoundedRectangle(cornerRadius: orderReview ? 20 : 26))
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if draftWriteFailed {
                Text("Your latest changes may be lost if the app closes. Check your available storage.")
                    .font(.footnote).foregroundStyle(theme.ink)
            }
            if work.updating {
                Button {
                    work.cancel()
                    correcting = correctionTarget
                } label: {
                    Label("Stop update", systemImage: "stop.circle")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                }.ainsiActionStyle().accessibilityIdentifier("correction.stop")
            } else if reviewing {
                let selected = session.drafts.selectedDrafts
                let foods = selected.compactMap(\.food)
                if let qualityRequest {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Analyzing \(qualityRequest.name)…").lineLimit(2)
                        Spacer()
                        Button("Skip") { self.qualityRequest = nil }.fontWeight(.semibold).frame(minHeight: 44)
                            .accessibilityIdentifier("food.skipQuality")
                    }.font(.subheadline)
                }
                let ready = !selected.isEmpty && foods.count == selected.count
                let total = foods.reduce(0.0) { $0 + ($1.kcal ?? 0) * $1.multiplier }
                if let invalid = selected.first(where: { $0.problem != nil }), let problem = invalid.problem {
                    if orderReview {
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
                let saveTitle = qualityRequest == nil ? datedAction :
                    (onAddToSelection == nil ? "Save without analysis" : "Add to selection without analysis") + (historical || moving ? " · " + shortCaptureDate(loggingDay) : "")
                primaryButton(ready ? "\(saveTitle) · \(Int(total.rounded())) kcal" : action,
                              enabled: ready) {
                    hideKeyboard()
                    qualityRequest = nil
                    if let onAddToSelection {
                        onAddToSelection(foods)
                        return
                    }
                    checkpoint()
                    guard validateEntry() else { return }
                    store.save(foods, day: loggingDay, movingFrom: moving ? day : nil)
                    if store.error == nil, let barcode, let food = foods.first {
                        try? store.barcodeStore.save(food, code: barcode)
                    }
                    if !embedded && store.error == nil { onLoggedDay?(loggingDay) }
                    finishWrite()
                }.accessibilityIdentifier("food.save")
            } else if barcode != nil && !readingLabel {
                EmptyView()
            } else if task != nil {
                Button(action: stopAnalysis) {
                    Label("Stop analysis", systemImage: "stop.circle")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                }
                .ainsiActionStyle().accessibilityIdentifier("scan.stop")
            } else {
                primaryButton(hasInput && !auth.connected ? "Sign in to analyze" : "Analyze",
                              enabled: hasInput && !loadingPhotos, action: startAnalysis)
                    .accessibilityIdentifier("scan.analyze").accessibilityFocused($analyzeFocused)
            }
        }
        .padding(.vertical, 10)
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
                            Text(verbatim: name).font(.subheadline.bold())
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
        previewNames = []
        analysisInterruption = nil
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

    private func primaryButton(_ title: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, minHeight: 28)
        }.ainsiActionStyle(prominent: true).controlSize(.large).disabled(!enabled)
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
        analysisInterruption = nil
    }

    private func invalidateRemovedMeal(at directory: URL) {
        guard embedded else { return }
        parkedUpdates.removeValue(forKey: directory)?.work.cancel()
        if queuedMeal?.store.directory == directory { queuedMeal = nil }
        guard mealStore?.directory == directory else { return }
        clearEditor()
        mealStore = store.captureDraftStore.newMeal()
        lastStored = nil
        recovery = .ready
        draftWriteFailed = false
        onDatePinned?(false)
    }

    private func resetDraft() {
        clearEditor()
        do {
            try draftStore?.clear()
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
                try await Task.sleep(for: .seconds(120))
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
                error = result.summary.isEmpty ? "No food found. Add more detail or choose different photos." : result.summary
                return
            }
            session.summary = result.summary
            session.drafts = FoodDraft.recognized(result.items, restaurant: session.restaurant)
        } catch {
            guard !Task.isCancelled, analysisID == id else { return }
            Self.analysisLog.error("Analysis failed, error code \((error as NSError).code, privacy: .public)")
            if error is InterruptedResponse {
                analysisInterruption = error.localizedDescription
            } else if let connection = error as? URLError,
               [.timedOut, .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost,
                .cannotFindHost, .dnsLookupFailed].contains(connection.code) {
                analysisInterruption = connection.code == .timedOut
                    ? "The request timed out. Your meal is still here."
                    : "The connection was interrupted. Your meal is still here."
            } else {
                self.error = error.localizedDescription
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
    func selectCountry(_ code: String) {
        session.draftCountry = snapshot.isEmpty ? nil : code
        preferredCountry = code
    }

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

    func openRequestedMeal(_ request: CaptureMealRequest?) {
        guard embedded else { return }
        if let request { switchMeal(to: request) }
        else if mealStore == nil { startNew() }
    }

    func startNew() {
        switchMeal(to: CaptureMealRequest(store: store.captureDraftStore.newMeal(), restoresDraft: false))
    }

    func switchMeal(to request: CaptureMealRequest) {
        if mealStore == request.store {
            queuedMeal = nil
            return
        }
        if loadingPhotos || !selected.isEmpty {
            queuedMeal = request
            return
        }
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
        }
    }


    var snapshot: CaptureDraft {
        session.snapshot(for: day, country: country, analysing: task != nil || analysisInterruption != nil)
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
                    primaryButton("Resume " + shortCaptureDate(draft.day)) { resume(draft) }
                        .accessibilityIdentifier("scan.resume")
                } else {
                    Text("This draft couldn’t be opened. Try again or keep it for later.")
                    primaryButton("Try again", action: checkForDraft)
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
            analysisInterruption = "Your analysis was interrupted. Check your draft before trying again."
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
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 5) {
            configuration.icon.font(.title3)
            configuration.title.font(.caption.bold()).lineLimit(2).minimumScaleFactor(0.85)
        }.frame(maxWidth: .infinity, minHeight: 48)
    }
}

private struct OrderFoodRow: View {
    @Environment(\.ainsiTheme) private var theme
    @Binding var draft: FoodDraft
    let expanded: Bool
    let showDetails: () -> Void

    private var quantity: String {
        guard let food = draft.food, let calories = food.kcal else { return "Check nutrition or quantity" }
        let size = food.portionDisplay
        let energy = Int((calories * food.multiplier).rounded()).formatted(.number.locale(journalLocale))
        return (size.isEmpty ? "1 serving" : size) + " · " + energy + " kcal"
    }

    var body: some View {
        let included = draft.isExcluded != true
        let name = draft.name.isEmpty ? "New food" : draft.name
        HStack(spacing: 6) {
            Button {
                draft.isExcluded = included
                UISelectionFeedbackGenerator().selectionChanged()
            } label: {
                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(included ? theme.accent : theme.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel((included ? "Exclude " : "Include ") + name)
            .accessibilityAddTraits(included ? .isSelected : [])
            .accessibilityIdentifier("food.include")

            Button(action: showDetails) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(name).font(.subheadline.bold()).foregroundStyle(theme.ink)
                        Text(quantity).font(.footnote).foregroundStyle(theme.muted).monospacedDigit()
                    }.fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(theme.muted)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityHint(expanded ? "Collapse food details" : "Show portion, nutrition and source")
            .accessibilityIdentifier("food.details")
        }.buttonStyle(.plain)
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

    private var canAnalyse: Bool {
        #if DEBUG
        if CorrectionFixture.enabled { return true }
        #endif
        return auth.connected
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
                    Button {
                        focused = false
                        guard canAnalyse else { showingLogin = true; return }
                        guard let request = draft.correction(comment, summary: summary) else { return }
                        update(request)
                    } label: {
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

private struct FoodEditor<QualityAction: View>: View {
    @Environment(\.ainsiTheme) private var theme
    @Binding var draft: FoodDraft
    let onCorrect: (() -> Void)?
    @ViewBuilder let qualityAction: () -> QualityAction
    @FocusState private var editingName: Bool
    @FocusState private var editingQuantity: Bool
    @FocusState private var editingNutrient: String?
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
        VStack(alignment: .leading, spacing: 14) {
            FoodSource(item: item)
            HStack(alignment: .top, spacing: 8) {
                TextField("Food name", text: $draft.name, axis: .vertical)
                    .focused($editingName)
                    .lineLimit(1...(editingName && typeSize.isAccessibilitySize ? 3 : 6))
                    .font(.title3.bold()).frame(minHeight: 44).accessibilityIdentifier("food.name")
                if let food = draft.food, food.sourceType != "apple_health" {
                    FavouriteButton(food: food, compact: true, identifier: "editor.favorite")
                        .buttonStyle(.plain).font(.title3)
                }
            }
            if draft.original.kcal == nil { consumedNutrition }
            TextField("Serving description", text: $draft.portion, axis: .vertical)
                .lineLimit(1...4).font(.subheadline).frame(minHeight: 44).accessibilityIdentifier("food.portion")
            if !item.restaurant.isEmpty {
                Label(item.restaurant, systemImage: "mappin").font(.caption).foregroundStyle(theme.muted)
            }
            Divider()
            portionControls
            if draft.original.kcal != nil { consumedNutrition }
            if let ingredients = draft.original.ingredients, let multiplier = draft.consumedMultiplier {
                if draft.recipeNutritionChanged {
                    Text("Nutrition changes remove the old ingredient breakdown.")
                        .font(.footnote).foregroundStyle(theme.muted)
                } else if !draft.removeIngredients {
                    IngredientBreakdown(ingredients: ingredients, multiplier: multiplier)
                }
            }
            if let onCorrect {
                Divider()
                Button(action: onCorrect) {
                    Label("Correct food", systemImage: "sparkles")
                        .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .disabled(draft.correctionInput == nil)
                .accessibilityIdentifier("food.correct")
            }
            qualityAction()
            if !item.note.isEmpty {
                Divider()
                if item.kcal == nil || item.sourceType == "openfoodfacts" || item.sourceType == "label" {
                    Text(verbatim: item.note).font(.footnote).foregroundStyle(theme.muted)
                } else {
                    DisclosureGroup("Food notes") {
                        Text(verbatim: item.note).font(.footnote).foregroundStyle(theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                    }.font(.subheadline)
                }
            }
        }
    }

    private var portionControls: some View {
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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 205 : 108), spacing: 8)], spacing: 8) {
                ForEach(draft.availableUnits) { unit in
                    Button { _ = draft.selectUnit(unit) } label: {
                        Text(unit.title).font(.subheadline.bold())
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 30)
                    }.ainsiActionStyle(prominent: draft.unit == unit)
                        .disabled(draft.consumedMultiplier == nil)
                        .accessibilityIdentifier("food.unit." + unit.rawValue)
                        .accessibilityAddTraits(draft.unit == unit ? .isSelected : [])
                }
            }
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
            fieldLayout {
                Text("1 serving =").fixedSize()
                    .accessibilityIdentifier("food.referenceSize")
                if let pieces = draft.original.resolvedPiecesPerServing {
                    Text(PortionUnit.piece.display(Double(pieces))).fixedSize(horizontal: false, vertical: true)
                }
                servingMeasurement("Weight per serving in grams", "servingGrams", $draft.gramsPerServing, unit: "g")
                servingMeasurement("Volume per serving in millilitres", "servingMillilitres", $draft.millilitresPerServing, unit: "mL")
            }
            .font(.footnote).foregroundStyle(theme.muted)
        }
    }

    private var consumedNutrition: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                portionNutrient("Calories, kilocalories", .kcal)
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .frame(maxWidth: calorieWidth)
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
            portionNutrient(label + ", grams", field).font(.caption.bold())
        }
    }

    private func portionNutrient(_ name: String, _ field: FoodDraft.PrimaryNutrient) -> some View {
        let id = field.rawValue
        let input = Binding(
            get: { draft.portionNutritionText(for: field, editing: editingNutrient == id) },
            set: { draft.setPortionNutrition($0, for: field) }
        )
        return numberField(name, id, input)
            .padding(.horizontal, 6).frame(minWidth: 44, minHeight: 44)
            .background(theme.panel, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                if editingNutrient == id {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(theme.accent, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .disabled(draft.consumedMultiplier == nil)
    }

    private var additionalNutrients: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                Text("Values for " + PortionUnit.serving.display(draft.original.servingCount ?? 1))
                    .font(.footnote).foregroundStyle(theme.muted)
                let food = draft.food
                labelField("Saturated fat", "saturatedFat", $draft.saturatedFat, key: .saturatedFatG)
                if let food, let percent = QualityReport.sum(.saturated, [food]).value {
                    Text(percent.formatted(.number.precision(.fractionLength(0...1)).locale(journalLocale)) + "% of energy")
                        .font(.caption).foregroundStyle(theme.muted)
                }
                labelField("Total sugars", "sugars", $draft.sugars)
                labelField("Free sugars", "freeSugarsG", qualityBinding(.freeSugarsG), key: .freeSugarsG)
                Text("Include added sugars, honey, syrups and sugars from juice or purée.")
                    .font(.footnote).foregroundStyle(theme.muted)
                Divider()
                labelField("Salt", "salt", $draft.salt, key: .sodiumMg)
                labelField("Sodium", "sodium", $draft.sodium, unit: "mg", key: .sodiumMg)
                Divider()
                labelField("Fluids", "fluidsMl", qualityBinding(.fluidsMl), unit: "mL", key: .fluidsMl)
                labelField("Water", "waterMl", qualityBinding(.waterMl), unit: "mL", key: .waterMl)
                Text("Count all drinks in Fluids, including plain water. For tea or coffee, enter only Fluids.")
                    .font(.footnote).foregroundStyle(theme.muted)
                Divider()
                labelField("Fruit & veg", "fruitVegG", qualityBinding(.fruitVegG), key: .fruitVegG)
                labelField("Cooked pulses", "legumesG", qualityBinding(.legumesG), key: .legumesG)
                labelField("Juice & smoothies", "juiceMl", qualityBinding(.juiceMl), unit: "mL", key: .juiceMl)
                Text("Exclude potatoes, pulses and juice from Fruit & veg. Enter 0 for none or leave unknown amounts blank.")
                    .font(.footnote).foregroundStyle(theme.muted)
                if let food {
                    let produce = QualityReport.sum(.produce, [food])
                    if produce.value != nil {
                        Text("Including eligible pulses and juice · " + produce.amount)
                            .font(.caption).foregroundStyle(theme.muted)
                    }
                    Divider()
                    if food.multiplier != 1 {
                        Text("For the selected quantity").font(.footnote.bold())
                    }
                    QualityFoodDetails(food: food)
                }
            }.padding(.top, 12)
        } label: {
            Text("More nutrients").font(.subheadline)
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

    private func qualityBinding(_ key: MealSchema.QualityKey) -> Binding<String> {
        Binding(get: { draft[quality: key] }, set: { draft[quality: key] = $0 })
    }

    private func labelField(_ name: String, _ id: String, _ value: Binding<String>, unit: String = "g",
                            key: MealSchema.QualityKey? = nil) -> some View {
        let reading = id == "sugars" ? item.nutrients[\.sugars] : key.flatMap { item.nutrients[$0] }
        let prompt = reading?.isLowerBound == true ? "≥ " + FoodDraft.format(reading?.value) : nil
        let displayValue = reading.map { id == "salt" ? $0.value / SaltEquivalent.sodiumMgPerGram : $0.value }
        // Display estimates without writing them into the manual override on save.
        let input = Binding<String>(
            get: {
                if value.wrappedValue.isEmpty && reading?.isLowerBound != true { return FoodDraft.format(displayValue) }
                return value.wrappedValue
            },
            set: { value.wrappedValue = $0 }
        )
        return fieldLayout {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.subheadline)
                if let food = draft.food, food.multiplier != 1, let displayValue {
                    let amount = displayValue * food.multiplier
                    let total = reading?.isLowerBound == true ? NutrientAmount.partial(amount) : .complete(amount)
                    Text("Selected · " + total.formatted(unit: unit, fractionDigits: 2))
                        .font(.caption).foregroundStyle(theme.muted)
                        .accessibilityIdentifier("food.consumed." + id)
                }
            }
            HStack {
                Spacer(minLength: 0)
                numberField(name + ", " + unit, id, input, prompt: prompt)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 130, minHeight: 44)
                Text(unit).font(.subheadline).foregroundStyle(theme.muted)
                    .fixedSize().frame(minWidth: unitWidth, alignment: .trailing)
            }
        }
    }
}

struct RegionPicker: View {
    @Environment(\.ainsiTheme) private var theme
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
        NavigationStack {
            List(Self.countries.filter(matches), id: \.self) { code in
                Button {
                    select(code)
                    dismiss()
                } label: {
                    HStack {
                        Text(Self.name(code)).foregroundStyle(theme.ink)
                        Spacer()
                        Text(code).foregroundStyle(theme.muted)
                    }
                }
            }.navigationTitle("Preferred country")
                .searchable(text: $query, prompt: "Country or code")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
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
