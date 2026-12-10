import BackgroundTasks
import SwiftUI

enum MainTabLayout {
    static let margin: CGFloat = 16
    static let top: CGFloat = 12
    static let gap: CGFloat = 16
}

// Match the period picker to the date strip at every text size.
private struct MainTabHeader: ViewModifier {
    @Environment(\.ainsiTheme) private var theme
    @ScaledMetric private var dayHeight: CGFloat = 60

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity)
            .frame(height: max(56, dayHeight) + 8)
            .background(theme.panel, in: RoundedRectangle(cornerRadius: 24))
    }
}

private struct MainTabPage: ViewModifier {
    @Environment(\.ainsiTheme) private var theme

    func body(content: Content) -> some View {
        content.padding(.horizontal, MainTabLayout.margin)
            .background(theme.bg)
            .foregroundStyle(theme.ink)
    }
}

private struct PanelStyle: ViewModifier {
    @Environment(\.ainsiTheme) private var theme

    func body(content: Content) -> some View {
        content.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.panel, in: Theme.panelShape)
    }
}

private struct ProminentAction: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.ainsiTheme) private var theme

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.buttonStyle(.glassProminent).tint(theme.hero).foregroundStyle(enabled ? theme.heroInk : theme.muted)
        } else {
            content.buttonStyle(.borderedProminent).tint(theme.hero).foregroundStyle(enabled ? theme.heroInk : theme.muted)
        }
    }
}

extension View {
    func mainTabHeader() -> some View {
        modifier(MainTabHeader())
    }

    // Keep the scroll container itself inside the safe area. List can merge
    // scroll-content margins with a side rail, losing the trailing gutter.
    func mainTabPage() -> some View {
        modifier(MainTabPage())
    }

    func panel() -> some View {
        modifier(PanelStyle())
    }

    @ViewBuilder
    func ainsiActionStyle(prominent: Bool = false) -> some View {
        if prominent {
            modifier(ProminentAction())
        } else if #available(iOS 26.0, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered)
        }
    }
}

// A single non-cancelling recognizer follows the editor across sheets.
// Only the field that was active when the touch began can lose focus.
private final class KeyboardTap: NSObject, UIGestureRecognizerDelegate {
    private weak var editor: UIView?
    private lazy var tap: UITapGestureRecognizer = {
        let gesture = UITapGestureRecognizer(target: self, action: #selector(endEditing))
        gesture.cancelsTouchesInView = false
        gesture.delaysTouchesEnded = false
        gesture.delegate = self
        return gesture
    }()

    func editingBegan(_ notification: Notification) {
        guard let field = notification.object as? UIView, let window = field.window else { return }
        editor = field
        if tap.view !== window { window.addGestureRecognizer(tap) }
    }

    func editingEnded(_ notification: Notification) {
        guard let field = notification.object as? UIView, editor === field else { return }
        tap.view?.removeGestureRecognizer(tap)
        editor = nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let field = editor, field.isFirstResponder else { return false }
        var view = touch.view
        while let current = view {
            if current is UITextInput || current is UISearchBar { return false }
            view = current.superview
        }
        if let area = QuantityEditingArea.active, area.window === field.window,
           area.bounds.contains(touch.location(in: area)) { return false }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    @objc private func endEditing() { editor?.resignFirstResponder() }
}

// Quantity includes a tappable label, unit and clear button outside the UITextField.
struct QuantityEditingArea: UIViewRepresentable {
    static weak var active: UIView?
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        Self.active = view
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

// Capture owns the only network operation. The scheduler just extends its lifetime
// and presents progress, even when its launch handler arrives after streaming starts.
@MainActor final class AnalysisBackground {
    static let shared = AnalysisBackground()
    private let title = "Analyzing food"
    private let prefix = (Bundle.main.bundleIdentifier ?? "local.ration.Ritm") + ".analysis."
    private var registeredID: String?
    private var active: Run?
    private var concurrent: [UUID: Run] = [:]

    private final class Run {
        let id: UUID
        let onExpiration: () -> Void
        var message: String
        var step = 1
        var total: Int
        var assertion = UIBackgroundTaskIdentifier.invalid
        var requestID: String?
        var task: BGTask?

        init(id: UUID, message: String, total: Int, onExpiration: @escaping () -> Void) {
            self.id = id
            self.message = message
            self.total = max(2, total)
            self.onExpiration = onExpiration
        }
    }

    private init() {
        if #available(iOS 26, *) { register(prefix + "meal") }
    }

    @available(iOS 26, *)
    private func register(_ identifier: String) {
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated { self.attach(task) }
        }
        registeredID = registered ? identifier : nil
    }

    func begin(id: UUID, message: String, total: Int = 5,
               onExpiration: @escaping () -> Void, onFallback: @escaping () -> Void) {
        let run = Run(id: id, message: message, total: total, onExpiration: onExpiration)
        run.assertion = UIApplication.shared.beginBackgroundTask(withName: title) {
            // Release the grant without cancelling the user's request.
            self.releaseAssertion(run)
        }
        // One continued-processing slot and Live Activity. Keep the first request's
        // grant intact while a simultaneous edit uses its own short assertion.
        guard active == nil else {
            concurrent[id] = run
            return
        }
        active = run
        guard #available(iOS 26, *), let identifier = registeredID else {
            onFallback()
            return
        }
        let title = self.title
        Task {
            guard self.active === run else { return }
            run.requestID = identifier
            do {
                try await Task.detached(priority: .userInitiated) {
                    let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: message)
                    request.strategy = .fail
                    #if compiler(>=6.4)
                    if #available(iOS 27, *) {
                        return try await BGTaskScheduler.shared.submitTaskRequest(request)
                    }
                    #endif
                    try BGTaskScheduler.shared.submit(request)
                }.value
                if self.active !== run, run.task == nil {
                    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
                }
            } catch {
                guard self.active === run, run.task == nil else { return }
                run.requestID = nil
                onFallback()
            }
        }
    }

    @available(iOS 26, *)
    private func attach(_ task: BGTask) {
        guard let run = active, run.requestID == task.identifier, run.task == nil,
              let continued = task as? BGContinuedProcessingTask else {
            task.setTaskCompleted(success: false)
            return
        }
        run.task = continued
        let id = run.id
        continued.expirationHandler = { @Sendable in
            Task { @MainActor in self.expire(id: id) }
        }
        update(id: id, message: run.message, step: run.step, total: run.total)
        releaseAssertion(run)
    }

    func expire(id: UUID) {
        guard let run = active, run.id == id else { return }
        run.onExpiration()
        finish(id: id, success: false)
    }

    func update(id: UUID, message: String, step: Int, total: Int) {
        guard let run = active, run.id == id else { return }
        run.message = message
        run.total = max(2, total)
        run.step = min(run.total - 1, max(run.step, step))
        if #available(iOS 26, *), let task = run.task as? BGContinuedProcessingTask {
            task.progress.totalUnitCount = Int64(run.total)
            task.progress.completedUnitCount = Int64(run.step)
            task.updateTitle(title, subtitle: message)
        }
    }

    func finish(id: UUID, success: Bool) {
        if let run = concurrent.removeValue(forKey: id) {
            releaseAssertion(run)
            return
        }
        guard let run = active, run.id == id else { return }
        active = nil
        if #available(iOS 26, *), let task = run.task as? BGContinuedProcessingTask {
            if success { task.progress.completedUnitCount = task.progress.totalUnitCount }
            task.setTaskCompleted(success: success)
        } else if #available(iOS 26, *), let identifier = run.requestID {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            // A late delivery for the canceled request must never attach to a retry.
            register(prefix + UUID().uuidString)
        }
        releaseAssertion(run)
    }

    private func releaseAssertion(_ run: Run) {
        guard run.assertion != .invalid else { return }
        UIApplication.shared.endBackgroundTask(run.assertion)
        run.assertion = .invalid
    }
}

@main struct Ainsi: App {
    init() {
        _ = AnalysisBackground.shared
        AnalysisLive.cleanup()
    }

    @State private var keyboardTap = KeyboardTap()
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var health = HealthService()
    @StateObject private var cloud = CloudSync(transport: AppleCloudTransport())
    @AppStorage("foodRegion") private var foodRegion = "GB"
    @State private var themeSelection = ThemeSelection(defaults: Ainsi.themeDefaults, icon: .current)
    @AppStorage("initialSetup", store: Ainsi.testSetupDefaults) private var initialSetup = InitialSetupState.undetermined

    private enum InitialSetupState: String {
        case undetermined, theme, completed
        // Installations that started the original setup resume at connections.
        case connections = "inProgress"
    }

    private static var isTestRun: Bool {
        #if DEBUG
        UserDefaults.standard.string(forKey: "testDiary") != nil ||
            ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        #else
        false
        #endif
    }

    private static let testSetupDefaults: UserDefaults? = {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "testOnboarding"),
           let id = UserDefaults.standard.string(forKey: "testDiary"),
           let uuid = UUID(uuidString: id) {
            return UserDefaults(suiteName: "AinsiSetupTests.\(uuid.uuidString)")
        }
        #endif
        return nil
    }()

    private static var offersInitialSetup: Bool { !isTestRun || testSetupDefaults != nil }

    private var showsInitialSetup: Bool {
        guard Self.offersInitialSetup, !store.readFailed else { return false }
        switch initialSetup {
        case .undetermined: return !store.loadedExistingDiary
        case .theme, .connections: return true
        case .completed: return false
        }
    }

    private static var themeDefaults: UserDefaults {
        #if DEBUG
        if let id = UserDefaults.standard.string(forKey: "testThemeDefaults"),
           let uuid = UUID(uuidString: id),
           let defaults = UserDefaults(suiteName: "AinsiThemeTests.\(uuid)") {
            return defaults
        }
        #endif
        return .standard
    }

    @StateObject private var store: Diary = {
        #if DEBUG
        if let id = UserDefaults.standard.string(forKey:"testDiary"), UUID(uuidString:id) != nil {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(id)
            let diary = Diary(url: url)
            if CorrectionFixture.enabled, !FileManager.default.fileExists(atPath: url.path),
               !FileManager.default.fileExists(atPath: diary.captureDraftStore.directory.path) {
                let draft = CaptureDraft(day: Day.key(.now), note: "A ham and cheese wrap",
                                         foods: FoodDraft.recognized([CorrectionFixture.wrap(corrected: false)]))
                try? diary.captureDraftStore.save(draft, photos: [])
            }
            if UserDefaults.standard.bool(forKey: "testQuality"), !FileManager.default.fileExists(atPath: url.path) {
                for offset in 0..<14 {
                    let date = Day.calendar.date(byAdding: .day, value: -offset, to: Date())!
                    let amount = Double([450, 220, 340, 110, 400, 280, 350][offset % 7])
                    let food = Food(name: "Test meals", kcal: 2000, fiber: amount / 12, quality: [
                        "fruitVegG": amount, "legumesG": 30, "juiceMl": 0, "freeSugarsG": 48,
                        "sodiumMg": 2800, "saturatedFatG": 24, "fishG": 50, "oilyFishG": 15,
                        "calciumMg": 820, "ironMg": 12, "vitaminB12Ug": 2
                    ])
                    diary.save([food], day: Day.key(date))
                }
            }
            if UserDefaults.standard.bool(forKey: "testLongMeal"), !FileManager.default.fileExists(atPath: url.path) {
                let meal = Food(name: "Wholegrain chicken, avocado and sun-dried tomato wrap with roasted vegetables",
                                portion: "2 large wraps with garlic and coriander dressing",
                                kcal: 12345, protein: 123, fat: 456, carbs: 789, fiber: 30,
                                restaurant: "Ginger and Mint – Stratford International")
                diary.save([meal], day: Day.key(.now))
            }
            if UserDefaults.standard.bool(forKey: "testSummary"), !FileManager.default.fileExists(atPath: url.path) {
                let today = Day.key(.now)
                let macros = MacroTargets(protein: 160, fat: 80, carbs: 260, fiber: 30)
                _ = diary.setSettings(CoachSettings(goal: .maintain, rate: 0.2, baseline: 2400, goalWeight: nil, macroTargets: macros), today: today)
                diary.save([Food(name: "Lunch", kcal: 1300, protein: 40, fat: 90, carbs: 40, fiber: 5)], day: today)
                if UserDefaults.standard.bool(forKey: "testSwipe") {
                    diary.save([Food(name: "Snack", kcal: 150)], day: today)
                }
            }
            if UserDefaults.standard.bool(forKey: "testRecordedYesterday"), !FileManager.default.fileExists(atPath: url.path),
               let yesterday = Day.calendar.date(byAdding: .day, value: -1, to: Date()) {
                diary.save([Food(name: "Yesterday’s meals", kcal: 3338, protein: 128, fat: 175, carbs: 322, fiber: 26.4)],
                           day: Day.key(yesterday))
            }
            if let fixture = UserDefaults.standard.string(forKey: "testDayLogReview"),
               !FileManager.default.fileExists(atPath: url.path) {
                let calendar = Day.calendar
                let today = calendar.startOfDay(for: .now)
                for offset in -8 ... -2 {
                    if let date = calendar.date(byAdding: .day, value: offset, to: today) {
                        diary.save([Food(name: "Daily meals", kcal: 2_000)], day: Day.key(date))
                    }
                }
                if fixture != "empty", let yesterday = calendar.date(byAdding: .day, value: -1, to: today) {
                    let day = Day.key(yesterday)
                    let calories: Double = fixture == "threshold" ? 1_000 : 400
                    diary.save([Food(name: "Yesterday’s meal", kcal: calories)], day: day)
                }
            }
            if UserDefaults.standard.bool(forKey: "testForecast"), !FileManager.default.fileExists(atPath: url.path) {
                let today = Day.key(.now)
                diary.setWeight(80, day: today)
                _ = diary.setSettings(CoachSettings(goal: .lose, rate: 0.2, baseline: 2500, goalWeight: 75, macroTargets: nil), today: today)
            }
            if UserDefaults.standard.bool(forKey: "testOrder"),
               !FileManager.default.fileExists(atPath: url.path),
               !FileManager.default.fileExists(atPath: diary.captureDraftStore.directory.path) {
                let foods = FoodDraft.recognized(UserDefaults.standard.bool(forKey: "testBox") ? [
                    Food(name: "Dumpling platter", kcal: 869, sourceType: "label",
                         servingCount: 1, piecesPerServing: 20),
                    Food(name: "BBQ Dip", kcal: 60),
                    Food(name: "Hot Honey Dip", kcal: 60, sourceType: "estimate")
                ] : [
                    Food(name: "Burger", kcal: 960, sodium: 1200, servingCount: 2),
                    Food(name: "Fries", kcal: 320, sourceType: "estimate"),
                    Food(name: "Dip")
                ])
                let order = CaptureDraft(day: Day.key(.now), foods: foods)
                try? diary.captureDraftStore.save(order, photos: [])
            }
            if UserDefaults.standard.bool(forKey: "testReviewDue") {
                diary.makeReviewDueForTesting(today: Day.key(.now))
            }
            return diary
        }
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return Diary() }
        #endif
        return Diary(widgetPublisher: { AinsiWidgetStore.publish($0) })
    }()

    private var savedTheme: Binding<ThemeSelection> {
        Binding(get: { themeSelection }, set: { selection in
            selection.save(to: Self.themeDefaults)
            themeSelection = selection
        })
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                if showsInitialSetup {
                    if initialSetup == .connections {
                        InitialSetupScreen(onBack: { initialSetup = .theme },
                                           onFinish: { initialSetup = .completed })
                    } else {
                        ThemeGallery(appliedTheme: savedTheme) { initialSetup = .connections }
                            .disabled(initialSetup == .undetermined)
                    }
                } else {
                    Home(themeSelection: savedTheme)
                }
            }
                .environmentObject(store).environmentObject(health)
                .modifier(ThemePresentation(selection: themeSelection))
                .preferredColorScheme(showsInitialSetup && initialSetup == .theme ? nil : themeSelection.mode.override)
                .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification), perform: keyboardTap.editingBegan)
                .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification), perform: keyboardTap.editingBegan)
                .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidEndEditingNotification), perform: keyboardTap.editingEnded)
                .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidEndEditingNotification), perform: keyboardTap.editingEnded)
                .environment(\.locale, journalLocale)
                .alert("Diary", isPresented: Binding(get:{!store.readFailed && store.error != nil}, set:{if !$0 {store.error = nil}})) {
                    Button("OK") { store.error = nil }
                } message: { Text(store.error ?? "") }
                .task(id: store.readFailed) {
                    guard !store.readFailed else { return }
                    if Self.offersInitialSetup, initialSetup == .undetermined {
                        // Setup can write a diary before the user chooses to open it.
                        initialSetup = store.loadedExistingDiary ? .completed : .theme
                    }
                    guard !Self.isTestRun else { return }
                    await health.startAutomatically(store)
                }
                .task(id: scenePhase == .active && !store.readFailed) {
                    guard scenePhase == .active, !store.readFailed else { return }
                    while !Task.isCancelled {
                        await cloud.refresh(store)
                        do { try await Task.sleep(for: .seconds(45)) } catch { return }
                    }
                }
                .onChange(of: store.cloudRevision) { _, _ in cloud.schedule(store) }
                .onChange(of: foodRegion) { _, _ in cloud.schedule(store, files: true) }
                .onReceive(NotificationCenter.default.publisher(for: Notification.Name("AinsiSidecarChanged"))) { _ in
                    cloud.schedule(store, files: true)
                }
                .task(id: store.healthSettings) { await health.observeChanges(store) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        themeSelection.icon = .current
                        Task { await health.synchronize(store) }
                    }
                    if phase == .background { Task { await cloud.refresh(store) } }
                }
                .onChange(of: store.localRevision) { _, _ in
                    Task { await health.synchronize(store) }
                }
                .onChange(of: store.healthSettings) { _, _ in
                    Task { await health.synchronize(store) }
                }
        }
    }
}

private struct ThemePresentation: ViewModifier {
    let selection: ThemeSelection
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let palette = selection.palette(system: scheme)
        content.environment(\.ainsiTheme, palette)
            .tint(palette.accent)
    }
}

struct Home: View {
    @EnvironmentObject private var store: Diary
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var health: HealthService
    @Binding var themeSelection: ThemeSelection
    @State private var addPinned = false
    @State private var mealRequest: CaptureMealRequest?
    @State private var tab = HomeTab.overview
    @State private var today = Day.calendar.startOfDay(for: Date())
    @State private var date = Day.calendar.startOfDay(for: Date())
    @State private var screen: Sheet?
    @State private var showingAdd = false
    @State private var dayLogReview: DayLogReview?
    @State private var minimized: [SavedEdit] = []

    private struct SavedEdit: Identifiable {
        let food: Food
        let day: String
        let work: CaptureWork
        var id: UUID { food.id }
    }

    private func resumeEdit(_ edit: SavedEdit) {
        minimized.removeAll { $0.id == edit.id }
        screen = .edit(edit.food, day: edit.day, work: edit.work)
    }

    private func editFood(_ food: Food) {
        if let edit = minimized.first(where: { $0.id == food.id }) {
            resumeEdit(edit)
        } else {
            screen = .edit(food, day: Day.key(date))
        }
    }

    private func correctionBanner(_ edit: SavedEdit) -> some View {
        let work = edit.work
        let status = work.updating ? "Updating food" : (work.failure == nil ? "Review changes" : "Update failed")
        return Button { resumeEdit(edit) } label: {
            HStack(spacing: 12) {
                if work.updating { ProgressView() }
                else { Image(systemName: work.failure == nil ? "checkmark.circle" : "exclamationmark.circle") }
                VStack(alignment: .leading, spacing: 2) {
                    Text(status).font(.subheadline.bold())
                    Text(verbatim: edit.food.name).font(.caption).foregroundStyle(theme.muted).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.up")
            }
            .padding(.horizontal).padding(.vertical, 6).frame(minHeight: 44)
            .background(.regularMaterial).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("correction.resume")
    }

    private enum HomeTab: Hashable {
        case overview, diary, quality, add
    }

    private enum Sheet: Identifiable {
        case water(String), settings, copy(Food), edit(Food, day: String, work: CaptureWork? = nil), repeatFood(Food, day: String)

        var id: String {
            switch self {
            case .copy(let food): return "copy-" + food.id.uuidString
            case .water(let day): return "water-" + day
            case .settings: return "settings"
            case .edit(let food, _, _): return food.id.uuidString
            case .repeatFood(let food, _): return "repeat-" + food.id.uuidString
            }
        }
    }

    var body: some View {
        Group {
            if store.readFailed {
                ContentUnavailableView {
                    Label("Diary unavailable", systemImage: "lock.doc")
                } description: {
                    Text("Unlock your phone and try again. Your diary is still on this device.")
                } actions: {
                    Button("Retry") { store.retryRead() }.ainsiActionStyle(prominent: true)
                }
            } else {
                tabs.safeAreaInset(edge: .top, spacing: 0) {
                    if minimized.count == 1, let edit = minimized.first {
                        correctionBanner(edit)
                    } else if !minimized.isEmpty {
                        Menu {
                            ForEach(minimized) { edit in
                                Button(edit.food.name, systemImage: edit.work.updating ? "clock" :
                                        (edit.work.failure == nil ? "checkmark.circle" : "exclamationmark.circle")) {
                                    resumeEdit(edit)
                                }
                            }
                        } label: {
                            Label("Food updates (\(minimized.count))", systemImage: "chevron.up")
                                .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 44)
                                .background(.regularMaterial)
                        }
                    }
                }.safeAreaInset(edge: .top, spacing: 0) {
                    if let removed = store.deletionNotice {
                        HStack {
                            Text(removed.title).font(.subheadline.weight(.semibold))
                            Spacer()
                            Button("Undo") { store.undoDeletion() }
                                .accessibilityIdentifier("diary.undo")
                                .frame(minHeight: 44)
                            Button { store.forgetDeletion() } label: {
                                Image(systemName: "xmark").frame(width: 44, height: 44)
                            }.accessibilityLabel("Dismiss")
                        }
                        .padding(.horizontal).background(.regularMaterial)
                        .task(id: removed.id) {
                            UIAccessibility.post(notification: .announcement, argument: removed.title + ". Undo available.")
                            do { try await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 30 : 10)) }
                            catch { return }
                            if store.deletionNotice?.id == removed.id { store.forgetDeletion() }
                        }
                    }
                }
            }
        }
        .onChange(of: tab) { _, _ in showingAdd = false }
        .onChange(of: screen?.id) { _, _ in showingAdd = false }
        .task(id: store.readFailed ? nil : Day.key(today)) {
            guard !store.readFailed else { return }
            store.preparePlan(today: Day.key(today))
            store.publishWidget()
        }
        .task(id: store.readFailed) { store.discardInterruptedDraftRemovals() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            store.discardInterruptedDraftRemovals()
        }
        .background {
            DayLogReviewPresentation(review: dayLogReview, onResponse: resolveDayLogReview)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .sheet(item: $screen) { sheet in
            switch sheet {
            case .water(let day):
                WaterSheet(day: day)
            case .copy(let food):
                CopyEntry(food: food, today: today) { date = Day.date($0) }
            case .edit(let food, let day, let work):
                Capture(day: day, manual: true, editing: food, resumedWork: work, onMinimize: { editor in
                    minimized.append(SavedEdit(food: food, day: day, work: editor))
                    screen = nil
                }, onLoggedDay: { date = Day.date($0); tab = .diary })
            case .repeatFood(let food, let day):
                Capture(day: day, manual: false, reusing: food, onLoggedDay: { date = Day.date($0) })
            case .settings:
                NavigationStack {
                    SettingsScreen(selection: $themeSelection)
                }
                .preferredColorScheme(themeSelection.mode.override)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in updateToday() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in updateToday() }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                updateToday()
                checkDayLogReview()
                for edit in minimized { edit.work.resume() }
            }
        }
        .onChange(of: store.readFailed) { _, unavailable in
            if !unavailable && scenePhase == .active { checkDayLogReview() }
        }
    }

    private var dayLogReviewDate: Date {
        let now = Date()
        #if DEBUG
        if let hour = UserDefaults.standard.string(forKey: "testDayLogReviewHour").flatMap(Int.init),
           (0...23).contains(hour),
           let time = Day.calendar.date(bySettingHour: hour, minute: 0, second: 0, of: now) {
            return time
        }
        #endif
        return now
    }

    private func checkDayLogReview() {
        #if DEBUG
        let defaults = UserDefaults.standard
        if defaults.string(forKey: "testDayLogReview") == nil,
           defaults.string(forKey: "testDiary") != nil ||
            ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return
        }
        #endif
        dayLogReview = store.previousDayLogReview(at: dayLogReviewDate)
    }

    private func resolveDayLogReview(_ review: DayLogReview, _ response: DayLogReview.Response) {
        store.resolveDayLogReview(review, with: response, at: dayLogReviewDate)
        dayLogReview = nil
    }

    // The tab owns both states. The menu belongs to the selected page, so it
    // cannot cover the tab bar or create another hit target for the toggle.
    private var addTitle: String { showingAdd ? "Close" : "Add" }
    private var addSymbol: String { showingAdd ? "xmark.circle" : "plus.circle" }

    private func page(_ content: some View, for id: HomeTab) -> some View {
        let expanded = showingAdd && tab == id
        return content
            .accessibilityHidden(expanded)
            .overlay {
                AddFan(expanded: expanded, onFood: {
                    if id == .quality { date = today }
                    startMeal()
                }, onWater: {
                    showingAdd = false
                    screen = .water(Day.key(id == .quality ? today : date))
                }, onCancel: { showingAdd = false })
            }
    }

    @ViewBuilder
    private var tabs: some View {
        if #available(iOS 26.0, *) {
            modernTabs.tabBarMinimizeBehavior(.never)
        } else if #available(iOS 18.0, *) {
            modernTabs
        } else {
            TabView(selection: tabSelection) {
                page(overviewPage, for: .overview)
                    .tabItem { Label("Overview", systemImage: "chart.bar.xaxis").accessibilityIdentifier("tab.overview") }
                    .tag(HomeTab.overview)
                page(diaryPage, for: .diary)
                    .tabItem { Label("Diary", systemImage: "book").accessibilityIdentifier("tab.diary") }
                    .tag(HomeTab.diary)
                page(qualityPage, for: .quality)
                    .tabItem { Label("Quality", systemImage: "leaf").accessibilityIdentifier("tab.quality") }
                    .tag(HomeTab.quality)
                page(addPage, for: .add)
                    .tabItem { Label(addTitle, systemImage: addSymbol).accessibilityIdentifier("tab.add") }
                    .tag(HomeTab.add)
            }
        }
    }

    @available(iOS 18.0, *)
    private var modernTabs: some View {
        TabView(selection: tabSelection) {
            Tab("Overview", systemImage: "chart.bar.xaxis", value: HomeTab.overview) { page(overviewPage, for: .overview) }
                .accessibilityIdentifier("tab.overview")
            Tab("Diary", systemImage: "book", value: HomeTab.diary) { page(diaryPage, for: .diary) }
                .accessibilityIdentifier("tab.diary")
            Tab("Quality", systemImage: "leaf", value: HomeTab.quality) { page(qualityPage, for: .quality) }
                .accessibilityIdentifier("tab.quality")
            Tab(addTitle, systemImage: addSymbol, value: HomeTab.add, role: addTabRole) { page(addPage, for: .add) }
                .accessibilityIdentifier("tab.add")
        }
    }

    @available(iOS 18.0, *)
    private var addTabRole: TabRole? {
        if #available(iOS 27.0, *) { return .prominent }
        return nil
    }

    private var overviewPage: some View {
        NavigationStack {
            OverviewScreen(today: today, selectedDate: $date,
                           onAdd: startMeal)
                .navigationTitle("Overview")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(theme.bg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar { settingsButton }
        }
    }

    private var diaryPage: some View {
        NavigationStack {
            DiaryScreen(date: $date, today: today,
                        onEdit: editFood,
                        onRepeat: { screen = .repeatFood($0, day: Day.key(today)) }, onCopy: { screen = .copy($0) },
                        onOpenDraft: openMeal)
                .navigationTitle("Diary")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(theme.bg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar { settingsButton }
        }
    }

    private var qualityPage: some View {
        NavigationStack {
            QualityScreen(today: today, onAdd: {
                date = today
                startMeal()
            })
            .toolbarBackground(theme.bg, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar { settingsButton }
        }
    }

    private var addPage: some View {
        Capture(day: Day.key(date), manual: false, embedded: true, mealRequest: mealRequest,
                onMinimize: { _ in tab = .diary }, onDatePinned: { addPinned = $0 },
                onLoggedDay: { date = Day.date($0) }, onSaved: { tab = .diary })
    }

    private var tabSelection: Binding<HomeTab> {
        Binding(get: { tab }, set: { selection in
            if selection == .add {
                showingAdd.toggle()
            } else {
                showingAdd = false
                tab = selection
            }
        })
    }

    private func startMeal() {
        showingAdd = false
        mealRequest = CaptureMealRequest(store: store.captureDraftStore.newMeal(), restoresDraft: false)
        tab = .add
    }

    private func openMeal(_ draftStore: CaptureDraftStore) {
        mealRequest = CaptureMealRequest(store: draftStore, restoresDraft: true)
        tab = .add
    }

    private var settingsButton: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            let checkHealth = store.healthSettings.enabled && health.needsWriteAccess
            Button { screen = .settings } label: {
                Image(systemName: "gearshape")
                    .overlay(alignment: .topTrailing) {
                        if checkHealth {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.caption2).foregroundStyle(.orange).offset(x: 5, y: -4)
                        }
                    }
            }
            .accessibilityLabel("Settings")
            .accessibilityHint(checkHealth ? "Check Apple Health access in Settings" : "")
            .accessibilityIdentifier("settings.open")
        }
    }

    private func updateToday() {
        let current = Day.calendar.startOfDay(for: Date())
        if current != today { dayLogReview = nil }
        if !(tab == .add && addPinned), Day.calendar.isDate(date, inSameDayAs: today) {
            date = current
        }
        today = current
        store.publishWidget()
    }
}

private struct DayLogReviewPresentation: UIViewRepresentable {
    let review: DayLogReview?
    let onResponse: (DayLogReview, DayLogReview.Response) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.ainsiTheme) private var theme

    func makeUIView(context: Context) -> Presenter { Presenter() }

    func updateUIView(_ view: Presenter, context: Context) {
        view.review = review
        view.onResponse = onResponse
        view.appearance = colorScheme == .dark ? .dark : .light
        view.accent = UIColor(theme.accent)
        view.schedulePresentation()
    }

    // Present above the current sheet so a foreground review never closes an editor.
    final class Presenter: UIView {
        var review: DayLogReview?
        var onResponse: ((DayLogReview, DayLogReview.Response) -> Void)?
        var appearance: UIUserInterfaceStyle = .unspecified
        var accent: UIColor?
        private weak var visibleAlert: UIAlertController?
        private var visibleDay: String?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            schedulePresentation()
        }

        func schedulePresentation() {
            guard review != nil || visibleAlert != nil else { return }
            DispatchQueue.main.async { [weak self] in self?.presentReview() }
        }

        private func presentReview() {
            if let visibleAlert {
                if visibleDay != review?.day, !visibleAlert.isBeingDismissed {
                    visibleAlert.dismiss(animated: false) { [weak self] in
                        self?.visibleAlert = nil
                        self?.schedulePresentation()
                    }
                }
                return
            }
            guard let review, var presenter = window?.rootViewController else { return }
            while let presented = presenter.presentedViewController { presenter = presented }
            if let transition = presenter.transitionCoordinator,
               transition.animate(alongsideTransition: nil, completion: { [weak self] _ in
                   self?.schedulePresentation()
               }) { return }
            guard presenter.viewIfLoaded?.window != nil else { return }

            let calories = NutrientAmount.complete(review.calories).formatted(unit: "kcal")
            let average = NutrientAmount.complete(review.averageCalories).formatted(unit: "kcal")
            let message = "You logged \(calories) yesterday. Your daily average over the seven days before it was \(average).\n\nFasting counts as 0 kcal. Any saved entries stay in your diary."
            let alert = UIAlertController(title: "Review yesterday’s diary", message: message, preferredStyle: .alert)
            alert.overrideUserInterfaceStyle = appearance
            alert.view.tintColor = accent
            for (title, response) in [("Everything is logged", DayLogReview.Response.complete),
                                      ("Mark as incomplete", .incomplete), ("Mark as fasting", .fasting)] {
                alert.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                    self?.visibleAlert = nil
                    self?.onResponse?(review, response)
                })
            }
            visibleAlert = alert
            visibleDay = review.day
            presenter.present(alert, animated: true)
        }
    }
}

struct JournalCalendarPicker: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var date: Date
    let today: Date
    let identifier: String
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Button("Close", action: onClose)
                Spacer(minLength: 8)
                Button("Today") {
                    date = today
                    onClose()
                }
                .accessibilityIdentifier("\(identifier).today")
            }
            .font(.subheadline.weight(.semibold))
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(minHeight: 44)
            DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .accessibilityIdentifier(identifier)
                .onChange(of: Day.key(date)) { onClose() }
        }
        .padding()
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(460), .large])
    }
}

struct DayStatusActions: View {
    @Environment(\.ainsiTheme) private var theme
    let status: DayLogStatus
    let prefix: String
    var daySuffix = ""
    var prompt = "Mark day as"
    var hasFood = false
    var isOnHero = false
    let onSelect: (DayLogStatus) -> Void
    @State private var askFasting = false
    @State private var previous: DayLogStatus?

    private var captionColor: Color { isOnHero ? theme.heroInk.opacity(0.88) : theme.muted }
    private var actionTint: Color { isOnHero ? theme.lime : theme.accent }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CardPair(alignment: .center, spacing: 8) {
                Text(prompt).font(.subheadline).foregroundStyle(captionColor)
            } trailing: {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { choices }.fixedSize()
                    VStack(alignment: .leading, spacing: 8) { choices }
                }
                .font(.subheadline.weight(.semibold))
            }
            if let previous, status == .incomplete || status == .notLogged {
                HStack {
                    Text("Marked incomplete").font(.footnote).foregroundStyle(captionColor)
                    Spacer(minLength: 4)
                    Button {
                        self.previous = nil
                        onSelect(previous)
                    } label: {
                        Text("Undo").font(.subheadline.bold()).frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .tint(actionTint)
                    .accessibilityLabel("Undo marking day incomplete")
                    .accessibilityIdentifier("day.undo")
                }
                .task {
                    UIAccessibility.post(notification: .announcement, argument: "Marked incomplete. Undo available.")
                    do { try await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 30 : 10)) }
                    catch { return }
                    self.previous = nil
                }
            }
        }
        .alert("Count this day as 0 kcal?", isPresented: $askFasting) {
            Button("Cancel", role: .cancel) {}
            Button("Count as fasting") { previous = nil; onSelect(.fasting) }
        } message: { Text("Your entries will stay in the diary.") }
        .onChange(of: status) { _, new in
            if new != .incomplete && new != .notLogged { previous = nil }
        }
    }

    @ViewBuilder private var choices: some View {
        choice("Incomplete", hasFood ? .incomplete : .notLogged)
        choice("Fasting", .fasting)
    }

    private func choice(_ name: String, _ value: DayLogStatus) -> some View {
        let active = status == value
        return Button(name) {
            if value == .fasting && !active && hasFood {
                askFasting = true
                return
            }
            previous = !active && value != .fasting ? status : nil
            onSelect(active ? (hasFood ? .recorded : .unresolved) : value)
        }
            .controlSize(.large)
            .ainsiActionStyle(prominent: active)
            .tint(actionTint)
            .accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityHint(active ? "Tap again to clear this status" : "Mark this day as " + name.lowercased())
            .accessibilityIdentifier(prefix + "." + value.rawValue + daySuffix)
    }
}

private struct CopyEntry: View {
    let food: Food
    let today: Date
    let onLogged: (String) -> Void
    @State private var destination = Day.calendar.startOfDay(for: Date())
    @State private var reviewing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Text(food.name).font(.headline)
                DatePicker("Copy to", selection: $destination, in: ...today, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                Button("Today") { destination = today }
            }
            .navigationTitle("Copy to…").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Next") { reviewing = true }.accessibilityIdentifier("copy.next")
                }
            }
            .sheet(isPresented: $reviewing) {
                Capture(day: Day.key(destination), manual: false, reusing: food.copySource,
                        onLoggedDay: onLogged, onSaved: { dismiss() })
            }
        }
    }
}

private extension Food {
    var canRepeat: Bool {
        sourceType != "apple_health" || (fromRitmDevice == true && !portion.isEmpty && kcal != nil)
    }

    var copySource: Food {
        var copy = self
        if copy.fromRitmDevice == true {
            copy.sourceType = "manual"
            copy.fromRitmDevice = nil
            copy.note = ""
        }
        return copy
    }
}

struct DiaryFoodRow: View {
    @Environment(\.ainsiTheme) private var theme
    let food: Food
    let showsChevron: Bool
    @ScaledMetric(relativeTo: .subheadline) private var columnWidth: CGFloat = 86

    var body: some View {
        let imported = food.sourceType == "apple_health"
        let subtitle = imported ? food.note : food.restaurant
        let portion = food.portionDisplay
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                if imported {
                    Label(food.name, systemImage: "heart.text.square").font(.headline)
                } else {
                    Text(food.name).font(.headline)
                }
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(theme.muted)
                }
            }
            .foregroundStyle(theme.ink)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                if let kcal = food.kcal {
                    let amount = NutrientAmount.complete(kcal * food.multiplier).formatted()
                    ViewThatFits(in: .horizontal) {
                        Text("\(amount) kcal").fixedSize()
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(amount).lineLimit(1).minimumScaleFactor(0.45)
                            Text("kcal").font(.caption)
                        }
                    }
                    .font(.subheadline.bold()).foregroundStyle(theme.accent)
                    .accessibilityElement(children: .ignore).accessibilityLabel("\(amount) kcal")
                } else {
                    Text(imported ? "No calories imported" : "—").font(.subheadline)
                }
                if !portion.isEmpty {
                    Text(portion).font(.caption).foregroundStyle(theme.muted)
                }
            }
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .frame(width: min(116, columnWidth), alignment: .trailing)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(theme.muted)
                .opacity(showsChevron ? 1 : 0).accessibilityHidden(true)
        }
        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: 44).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct DiaryDraftRow: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Draft").font(.caption.bold()).foregroundStyle(theme.muted)
                Text(verbatim: title).font(.headline).foregroundStyle(theme.ink)
                    .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(theme.muted)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(minHeight: 44)
        .background(Theme.panelShape.fill(theme.panel))
        .overlay {
            Theme.panelShape.strokeBorder(theme.muted, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .allowsHitTesting(false)
        }
        .contentShape(Theme.panelShape)
    }
}

struct DiaryScreen: View {
    @EnvironmentObject private var store: Diary
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Binding var date: Date
    let today: Date
    let onEdit: (Food) -> Void
    let onRepeat: (Food) -> Void
    let onCopy: (Food) -> Void
    var onOpenDraft: (CaptureDraftStore) -> Void = { _ in }

    private struct WaterSelection: Identifiable {
        let day: String
        let entry: WaterEntry
        var id: UUID { entry.id }
    }

    @State private var editingWater: WaterSelection?
    @State private var deletingWater: WaterSelection?
    @State private var inspected: UUID?
    @State private var drafts: [CaptureDraftSummary] = []
    private var day: String { Day.key(date) }

    var body: some View {
        let nutrition = DayNutrition(date: date, foods: store.effectiveFoods(day), status: store.logStatus(day))
        GeometryReader { geometry in
            let wide = horizontalSizeClass == .regular && geometry.size.width >= 700 - 2 * MainTabLayout.margin && !typeSize.isAccessibilitySize
            VStack(spacing: MainTabLayout.gap) {
                if wide {
                    // The calendar spans both columns even when the detail pane appears.
                    JournalDateStrip(date: $date, today: today)
                        .padding(.top, MainTabLayout.top)
                }
                HStack(spacing: MainTabLayout.gap) {
                    entries(nutrition, wide: wide)
                    if wide, let food = nutrition.foods.first(where: { $0.id == inspected }) ?? nutrition.foods.first {
                        detail(food)
                            .frame(width: geometry.size.width * 0.46)
                    }
                }
            }
        }
        .scrollIndicators(.hidden, axes: .vertical)
        .mainTabPage()
        .sheet(item: $editingWater) { selection in
            WaterSheet(day: selection.day, entry: selection.entry)
        }
        .alert("Delete water entry?", isPresented: Binding(
            get: { deletingWater != nil },
            set: { if !$0 { deletingWater = nil } }
        ), presenting: deletingWater) { selection in
            Button("Delete", role: .destructive) {
                store.deleteWater(id: selection.id, day: selection.day)
            }.accessibilityIdentifier("diary.water.confirmDelete")
            Button("Cancel", role: .cancel) {}
        } message: { selection in
            Text("Remove \(String(selection.entry.ml)) mL of water from this day?")
        }
        .onChange(of: day) { inspected = nil }
        .onAppear(perform: refreshDrafts)
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("AinsiSidecarChanged"))) { notification in
            guard let directory = notification.object as? URL,
                  store.captureDraftStore.ownsMealDirectory(directory) else { return }
            refreshDrafts()
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("AinsiDraftsImported"))) { notification in
            guard notification.object as? URL == store.captureDraftStore.directory else { return }
            refreshDrafts()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            refreshDrafts()
        }
    }

    private func refreshDrafts() {
        if let summaries = try? store.captureDraftStore.mealSummaries() {
            drafts = summaries
        }
    }

    private func detail(_ food: Food) -> some View {
        let facts = DayNutrition(date: date, foods: [food])
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(food.name).font(.title2.bold())
                FoodSource(item: food)
                if !food.portionDisplay.isEmpty { Text(food.portionDisplay).foregroundStyle(theme.muted) }
                Text(facts.energyDescription).font(.title.bold()).monospacedDigit()
                ForEach(NutritionMetric.macros) { metric in
                    LabeledContent(metric.name, value: facts.amount(metric.field).formatted(unit: "g", fractionDigits: metric.fractionDigits))
                }
                QualityFoodDetails(food: food)
                if food.sourceType != "apple_health" {
                    Button("Edit entry", systemImage: "pencil") { onEdit(food) }
                        .controlSize(.large).ainsiActionStyle(prominent: true)
                } else {
                    Text(food.note).font(.subheadline).foregroundStyle(theme.muted)
                }
                if food.canRepeat {
                    Button("Copy to…", systemImage: "doc.on.doc") { onCopy(food) }
                        .controlSize(.large).ainsiActionStyle()
                }
            }.panel()
                .padding(.bottom, MainTabLayout.gap)
        }.id(food.id).accessibilityIdentifier("diary.detail")
    }

    private func entries(_ nutrition: DayNutrition, wide: Bool) -> some View {
        let unfinished = drafts.filter { $0.day == nutrition.id && !$0.alreadyLogged(nutrition.foods) }
        return List {
            Section {
                VStack(alignment: .leading, spacing: MainTabLayout.gap) {
                    if !wide { JournalDateStrip(date: $date, today: today) }
                    logHeader(nutrition)
                        .id(day)
                        .padding(typeSize.isAccessibilitySize ? 10 : 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.diaryPanel, in: Theme.panelShape)
                    HydrationRow(day: day)
                }
                .buttonStyle(.borderless)
                .lineLimit(nil)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            if !unfinished.isEmpty {
                Section {
                    ForEach(unfinished) { draft in
                        Button { onOpenDraft(draft.store) } label: {
                            DiaryDraftRow(title: draft.title)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Draft, " + draft.title)
                        .accessibilityIdentifier("diary.draft")
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                store.deleteDraft(draft.store)
                            }.tint(.red)
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                }
                .listSectionSeparator(.hidden)
            }
            if !nutrition.foods.isEmpty {
                Section {
                    ForEach(nutrition.foods) { food in
                        let selected = wide && (inspected ?? nutrition.foods.first?.id) == food.id
                        let first = food.id == nutrition.foods.first?.id
                        let last = food.id == nutrition.foods.last?.id
                        foodRow(food, wide: wide, day: nutrition.id)
                            .listRowInsets(EdgeInsets(top: 10, leading: food.canRepeat ? 6 : 16, bottom: 10, trailing: 16))
                            .listRowBackground(
                                UnevenRoundedRectangle(topLeadingRadius: first ? 26 : 0,
                                                       bottomLeadingRadius: last ? 26 : 0,
                                                       bottomTrailingRadius: last ? 26 : 0,
                                                       topTrailingRadius: first ? 26 : 0)
                                    .fill(selected ? theme.accent.opacity(0.12) : theme.panel)
                            )
                    }
                }
                .listSectionSeparator(.hidden)
            }
            waterEntries(for: nutrition.id)
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(MainTabLayout.gap)
        .contentMargins(.horizontal, 0, for: .scrollContent)
        .contentMargins(.top, wide ? 0 : MainTabLayout.top, for: .scrollContent)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private func waterEntries(for day: String) -> some View {
        let entries = store.waterEntries(day: day)
        if !entries.isEmpty {
            Section {
                ForEach(entries) { entry in
                    let selection = WaterSelection(day: day, entry: entry)
                    let first = entry.id == entries.first?.id
                    let last = entry.id == entries.last?.id
                    Button { editingWater = selection } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "drop.fill").foregroundStyle(theme.accent)
                            Text("Water").fontWeight(.medium)
                            if let time = entry.loggedAt {
                                Text(time, style: .time).font(.footnote).foregroundStyle(theme.muted)
                            }
                            Spacer(minLength: 0)
                            Text("\(String(entry.ml)) mL").fontWeight(.semibold)
                            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(theme.muted)
                        }
                        .font(.subheadline).monospacedDigit().foregroundStyle(theme.ink)
                        .frame(minHeight: 46).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Water, \(String(entry.ml)) mL" +
                        (entry.loggedAt.map { ", " + $0.formatted(date: .omitted, time: .shortened) } ?? ""))
                    .accessibilityIdentifier("diary.water.entry")
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash") {
                            deletingWater = selection
                        }.tint(.red).accessibilityIdentifier("diary.water.delete")
                    }
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    .listRowBackground(
                        UnevenRoundedRectangle(topLeadingRadius: first ? 22 : 0,
                                               bottomLeadingRadius: last ? 22 : 0,
                                               bottomTrailingRadius: last ? 22 : 0,
                                               topTrailingRadius: first ? 22 : 0)
                            .fill(theme.panel)
                    )
                }
            }
            .listSectionSeparator(.hidden)
        }
    }

    private func logHeader(_ nutrition: DayNutrition) -> some View {
        let energy = nutrition.amount(\.kcal)
        return VStack(alignment: .leading, spacing: 12) {
            if typeSize.isAccessibilitySize {
                if nutrition.foods.isEmpty {
                    Text(emptyDayTitle(nutrition.status)).font(.headline)
                } else {
                    Text(nutrition.energyDescription).font(.headline).monospacedDigit().foregroundStyle(theme.accent)
                }
            } else {
                CardPair {
                    Text("Food log").font(.title2.bold())
                } trailing: {
                    if energy.value != nil {
                        Text(nutrition.energyDescription).font(.subheadline.bold()).foregroundStyle(theme.accent)
                    }
                }
            }
            if nutrition.foods.isEmpty && !typeSize.isAccessibilitySize {
                Text(emptyDayTitle(nutrition.status)).font(.headline)
            } else if !nutrition.foods.isEmpty && (nutrition.status == .fasting || nutrition.status == .incomplete) {
                Text(nutrition.status == .fasting
                     ? "Fasting · Saved entries count as zero."
                     : "Incomplete · Excluded from trends.")
                    .font(.footnote.weight(.medium)).foregroundStyle(theme.ink)
                    .accessibilityIdentifier("diary.status.summary")
            }
        }
    }

    private func emptyDayTitle(_ status: DayLogStatus) -> String {
        switch status {
        case .fasting: return "Fasting"
        case .incomplete, .notLogged: return "Incomplete"
        default: return drafts.contains { $0.day == day } ? "No saved entries yet" : "No entries yet"
        }
    }

    @ViewBuilder private func foodRow(_ food: Food, wide: Bool, day: String) -> some View {
        if food.sourceType == "apple_health" {
            if wide {
                rowWithFavourite(food) {
                    Button { inspected = food.id } label: {
                        DiaryFoodRow(food: food, showsChevron: true)
                    }.buttonStyle(.plain)
                }
            } else { importedFood(food) }
        } else {
            editableFood(food, wide: wide)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        store.delete(food, day: day)
                    }.tint(.red)
                }
        }
    }

    private func importedFood(_ food: Food) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            rowWithFavourite(food) {
                DiaryFoodRow(food: food, showsChevron: false)
            }
            if food.fromRitmDevice == true {
                QualityFoodDetails(food: food)
                if food.canRepeat {
                    Button("Copy to…", systemImage: "doc.on.doc") { onCopy(food) }
                        .buttonStyle(.borderless)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("diary.copyImported")
                }
            }
            Text(food.fromRitmDevice == true ? "Edit on the original device, then sync with Apple Health." : "Daily total. Changes in the source app appear after syncing.")
                .font(.caption).foregroundStyle(theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("diary.healthFood")
    }

    private func rowWithFavourite<Content: View>(_ food: Food, @ViewBuilder content: () -> Content) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            if food.canRepeat {
                FavouriteButton(food: food.copySource, compact: true, identifier: "diary.favourite")
                    .buttonStyle(.plain)
            }
            content()
        }
    }

    private func editableFood(_ food: Food, wide: Bool) -> some View {
        rowWithFavourite(food) {
            Button { if wide { inspected = food.id } else { onEdit(food) } } label: {
                DiaryFoodRow(food: food, showsChevron: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("diary.food")
            .accessibilityAction(named: "Copy to another day") { onCopy(food) }
            .accessibilityAction(named: "Delete entry") { store.delete(food, day: day) }
            .contextMenu {
                Button("Edit entry", systemImage: "pencil") { onEdit(food) }
                Button("Repeat today", systemImage: "plus.square.on.square") { onRepeat(food) }
                Button("Copy to…", systemImage: "calendar.badge.plus") { onCopy(food) }
                FavouriteButton(food: food)
            }
        }
    }
}

#if DEBUG
enum CorrectionFixture {
    static var enabled: Bool {
        UserDefaults.standard.bool(forKey: "testCorrection") &&
            UUID(uuidString: UserDefaults.standard.string(forKey: "testDiary") ?? "") != nil
    }

    static func wrap(corrected: Bool) -> Food {
        let tortilla = FoodIngredient(name: corrected ? "High-protein tortilla" : "Flour tortilla",
                                      grams: 120, kcal: corrected ? 320 : 360, protein: corrected ? 28 : 10,
                                      fat: 8, carbs: corrected ? 34 : 62, fiber: corrected ? 8 : 4)
        return Food(name: "Ham and cheese wrap", portion: "1 wrap", kcal: tortilla.kcal + 370,
                    protein: tortilla.protein + 34, fat: 32, carbs: tortilla.carbs + 2, fiber: tortilla.fiber,
                    sourceType: "estimate", servingCount: 1, gramsPerServing: 280, portionWeightEstimated: true,
                    ingredients: [tortilla,
                                  FoodIngredient(name: "Ham", grams: 100, kcal: 130, protein: 19, fat: 5, carbs: 1, fiber: 0),
                                  FoodIngredient(name: "Cheese", grams: 60, kcal: 240, protein: 15, fat: 19, carbs: 1, fiber: 0)])
    }
}
#endif
