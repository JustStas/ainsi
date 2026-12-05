import BackgroundTasks
import SwiftUI

enum Theme {
    static let bg = Color("Background")
    static let ink = Color("Ink")
    static let accent = Color("RitmAccent")
    static let muted = Color("Muted")
    static let panel = Color("Panel")
    static let hero = Color("Hero")
    static let heroEnd = Color("HeroEnd")
    static let lime = Color("Lime")
    static let fibre = Color("Fibre")
    static let fat = Color("Fat")
    static let carbs = Color("Carbs")
}

private struct ProminentAction: ViewModifier {
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.buttonStyle(.glassProminent).tint(Theme.hero).foregroundStyle(enabled ? Color.white : Theme.muted)
        } else {
            content.buttonStyle(.borderedProminent).tint(Theme.hero).foregroundStyle(enabled ? Color.white : Theme.muted)
        }
    }
}

extension View {
    func panel() -> some View {
        padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 26))
    }

    @ViewBuilder
    func ritmActionStyle(prominent: Bool = false) -> some View {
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
        if let previous = active { finish(id: previous.id, success: false) }
        let run = Run(id: id, message: message, total: total, onExpiration: onExpiration)
        active = run
        run.assertion = UIApplication.shared.beginBackgroundTask(withName: title) {
            // Release the grant without cancelling the user's request.
            self.releaseAssertion(run)
        }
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

@main struct Ritm: App {
    init() {
        _ = AnalysisBackground.shared
        AnalysisLive.cleanup()
    }

    @State private var keyboardTap = KeyboardTap()
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var health = HealthService()
    @StateObject private var cloud = CloudSync(transport: AppleCloudTransport())
    @AppStorage("foodRegion") private var foodRegion = "GB"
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
        #endif
        return Diary()
    }()
    var body: some Scene {
        WindowGroup {
            Home().environmentObject(store).environmentObject(health)
                .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification), perform: keyboardTap.editingBegan)
                .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification), perform: keyboardTap.editingBegan)
                .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidEndEditingNotification), perform: keyboardTap.editingEnded)
                .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidEndEditingNotification), perform: keyboardTap.editingEnded)
                .environment(\.locale, journalLocale)
                .tint(Theme.accent)
                .alert("Diary", isPresented: Binding(get:{!store.readFailed && store.error != nil}, set:{if !$0 {store.error = nil}})) {
                    Button("OK") { store.error = nil }
                } message: { Text(store.error ?? "") }
                .task(id: store.readFailed) {
                    #if DEBUG
                    if UserDefaults.standard.string(forKey: "testDiary") != nil || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
                    #endif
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
                .onReceive(NotificationCenter.default.publisher(for: Notification.Name("RitmSidecarChanged"))) { _ in
                    cloud.schedule(store, files: true)
                }
                .task(id: store.healthSettings) { await health.observeChanges(store) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { await health.synchronize(store) } }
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

struct Home: View {
    @EnvironmentObject private var store: Diary
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var auth = Auth.shared
    @EnvironmentObject private var health: HealthService
    @State private var addPinned = false
    @State private var qualityAddRequest = 0
    @State private var tab = HomeTab.overview
    @State private var today = Day.calendar.startOfDay(for: Date())
    @State private var date = Day.calendar.startOfDay(for: Date())
    @State private var screen: Sheet?

    private enum HomeTab: Hashable {
        case overview, diary, quality, add
    }

    private enum Sheet: Identifiable {
        case login, calendar, health, copy(Food), edit(Food, day: String), repeatFood(Food, day: String)

        var id: String {
            switch self {
            case .copy(let food): return "copy-" + food.id.uuidString
            case .calendar: return "calendar"
            case .login: return "login"
            case .health: return "health"
            case .edit(let food, _): return food.id.uuidString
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
                    Button("Retry") { store.retryRead() }.ritmActionStyle(prominent: true)
                }
            } else {
                tabs.safeAreaInset(edge: .top, spacing: 0) {
                    if let removed = store.deletedEntry {
                        HStack {
                            Text("Entry deleted").font(.subheadline.weight(.semibold))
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
                            UIAccessibility.post(notification: .announcement, argument: "Entry deleted. Undo available.")
                            do { try await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 30 : 10)) }
                            catch { return }
                            if store.deletedEntry?.id == removed.id { store.forgetDeletion() }
                        }
                    }
                }
            }
        }
        .task(id: store.readFailed ? nil : Day.key(today)) {
            guard !store.readFailed else { return }
            store.preparePlan(today: Day.key(today))
        }
        .sheet(item: $screen) { sheet in
            switch sheet {
            case .copy(let food):
                CopyEntry(food: food, today: today) { date = Day.date($0) }
            case .edit(let food, let day):
                Capture(day: day, manual: true, editing: food, onLoggedDay: { date = Day.date($0) })
            case .repeatFood(let food, let day):
                Capture(day: day, manual: false, reusing: food, onLoggedDay: { date = Day.date($0) })
            case .login: LoginScreen()
            case .health: HealthScreen()
            case .calendar:
                JournalCalendarPicker(date: $date, today: today, identifier: "date.picker", onClose: { screen = nil })
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in updateToday() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { updateToday() }
        }
    }

    @ViewBuilder
    private var tabs: some View {
        if #available(iOS 26.0, *) {
            modernTabs.tabBarMinimizeBehavior(.never)
        } else if #available(iOS 18.0, *) {
            modernTabs
        } else {
            TabView(selection: $tab) {
                overviewPage
                    .tabItem { Label("Overview", systemImage: "chart.bar.xaxis").accessibilityIdentifier("tab.overview") }
                    .tag(HomeTab.overview)
                diaryPage
                    .tabItem { Label("Diary", systemImage: "book").accessibilityIdentifier("tab.diary") }
                    .tag(HomeTab.diary)
                qualityPage
                    .tabItem { Label("Quality", systemImage: "leaf").accessibilityIdentifier("tab.quality") }
                    .tag(HomeTab.quality)
                addPage
                    .tabItem { Label("Add", systemImage: "plus.circle").accessibilityIdentifier("tab.add") }
                    .tag(HomeTab.add)
            }
        }
    }

    @available(iOS 18.0, *)
    private var modernTabs: some View {
        TabView(selection: $tab) {
            Tab("Overview", systemImage: "chart.bar.xaxis", value: HomeTab.overview) { overviewPage }
                .accessibilityIdentifier("tab.overview")
            Tab("Diary", systemImage: "book", value: HomeTab.diary) { diaryPage }
                .accessibilityIdentifier("tab.diary")
            Tab("Quality", systemImage: "leaf", value: HomeTab.quality) { qualityPage }
                .accessibilityIdentifier("tab.quality")
            Tab("Add", systemImage: "plus.circle", value: HomeTab.add, role: addTabRole) { addPage }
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
            OverviewScreen(today: today, selectedDate: $date, onCalendar: { screen = .calendar },
                           onDiary: { tab = .diary }, onAdd: { tab = .add })
                .navigationTitle("Overview")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { integrations }
        }
    }

    private var diaryPage: some View {
        NavigationStack {
            DiaryScreen(date: $date, today: today, onCalendar: { screen = .calendar },
                        onAdd: { tab = .add }, onEdit: { screen = .edit($0, day: Day.key(date)) },
                        onRepeat: { screen = .repeatFood($0, day: Day.key(today)) }, onCopy: { screen = .copy($0) })
                .navigationTitle("Diary")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { integrations }
        }
    }

    private var qualityPage: some View {
        NavigationStack {
            QualityScreen(today: today, onAdd: {
                date = today
                qualityAddRequest += 1
                tab = .add
            })
        }
    }

    private var addPage: some View {
        Capture(day: Day.key(date), manual: false, embedded: true, onDatePinned: { addPinned = $0 },
                onLoggedDay: { date = Day.date($0) }, onSaved: { tab = .diary })
            .qualityRequest(qualityAddRequest)
    }

    @ToolbarContentBuilder
    private var integrations: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            let checkHealth = store.healthSettings.enabled && health.needsWriteAccess
            Button { screen = .health } label: {
                Image(systemName: checkHealth ? "heart.text.clipboard" : "heart")
                    .overlay(alignment: .topTrailing) { if checkHealth { Image(systemName: "exclamationmark.circle.fill").font(.caption2).foregroundStyle(.orange).offset(x: 5, y: -4) } }
            }
            .accessibilityLabel(checkHealth ? "Check Health access" : "Apple Health")
            .accessibilityIdentifier("diary.health")

            Button { screen = .login } label: {
                Image(systemName: auth.connected ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
            }
            .accessibilityLabel("Account")
            .accessibilityValue(auth.connected ? "Connected" : "Signed out")
            .accessibilityIdentifier("diary.login")
        }
    }

    private func updateToday() {
        let current = Day.calendar.startOfDay(for: Date())
        if !(tab == .add && addPinned), Day.calendar.isDate(date, inSameDayAs: today) {
            date = current
        }
        today = current
    }
}

struct JournalDateField: View {
    @Binding var date: Date
    let today: Date
    let prefix: String
    let calendarIdentifier: String
    let onCalendar: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 4) {
            if typeSize.isAccessibilitySize { calendarButton }
            HStack(spacing: 8) {
                dayButton(-1)
                if typeSize.isAccessibilitySize {
                    todayButton.frame(maxWidth: .infinity)
                } else {
                    calendarButton
                }
                dayButton(1)
                if !typeSize.isAccessibilitySize { todayButton }
            }
        }
        .padding(10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24))
    }

    private var calendarButton: some View {
        Button(action: onCalendar) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Image(systemName: "calendar")
                    Text(dateTitle)
                }.fixedSize()
                Text(dateTitle).lineLimit(nil).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.accent)
        .accessibilityLabel(dateTitle)
        .accessibilityHint("Open calendar")
        .accessibilityValue(Day.key(date))
        .accessibilityIdentifier(calendarIdentifier)
    }

    private var todayButton: some View {
        Button { date = today } label: {
            Text("Today").font(.subheadline.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
            .disabled(Day.calendar.isDate(date, inSameDayAs: today))
            .accessibilityIdentifier("\(prefix).today")
    }

    private var dateTitle: String {
        let format = Date.FormatStyle().day().month(.abbreviated).locale(journalLocale)
        let sameYear = Day.calendar.isDate(date, equalTo: today, toGranularity: .year)
        return date.formatted(sameYear ? format : format.year())
    }

    private func dayButton(_ direction: Int) -> some View {
        let candidate = JournalDate.selection(from: date, movingBy: direction, through: today)
        return Button {
            if let candidate { date = candidate }
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.subheadline.bold())
                .frame(minWidth: 20, minHeight: 24)
        }
        .buttonBorderShape(.circle)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .controlSize(.large)
        .ritmActionStyle()
        .disabled(candidate == nil)
        .accessibilityLabel(direction < 0 ? "Previous day" : "Next day")
        .accessibilityIdentifier("\(prefix).\(direction < 0 ? "previous" : "next")")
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
    let status: DayLogStatus
    let prefix: String
    var daySuffix = ""
    var prompt = "Mark day as"
    var hasFood = false
    let onSelect: (DayLogStatus) -> Void
    @State private var askFasting = false
    @State private var previous: DayLogStatus?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CardPair(alignment: .center, spacing: 8) {
                Text(prompt).font(.subheadline).foregroundStyle(Theme.muted)
            } trailing: {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { choices }.fixedSize()
                    VStack(alignment: .leading, spacing: 8) { choices }
                }
                .font(.subheadline.weight(.semibold))
            }
            if let previous, status == .incomplete || status == .notLogged {
                HStack {
                    Text("Marked incomplete").font(.footnote).foregroundStyle(Theme.muted)
                    Spacer(minLength: 4)
                    Button {
                        self.previous = nil
                        onSelect(previous)
                    } label: {
                        Text("Undo").font(.subheadline.bold()).frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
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
            .ritmActionStyle(prominent: active)
            .accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityHint(active ? "Tap again to clear this status" : "Mark this day as " + name.lowercased())
            .accessibilityIdentifier(prefix + "." + value.rawValue + daySuffix)
    }
}

/// A bounded window that recentres before either end. Use calendar days
/// throughout so crossing daylight-saving boundaries cannot shift a cell.
struct DiaryStripDays {
    private let anchor: Date
    private let today: Date
    private let radius = 180

    init(around date: Date, through today: Date) {
        self.today = Day.calendar.startOfDay(for: today)
        anchor = Day.calendar.startOfDay(for: min(date, today))
    }

    func index(of date: Date) -> Int {
        let calendar = Day.calendar
        return radius + (calendar.dateComponents([.day], from: anchor, to: calendar.startOfDay(for: date)).day ?? 0)
    }

    var lastIndex: Int { min(2 * radius, index(of: today)) }

    func day(at index: Int) -> Date {
        Day.calendar.date(byAdding: .day, value: index - radius, to: anchor) ?? anchor
    }

    func includes(_ date: Date, through currentDay: Date) -> Bool {
        Day.calendar.startOfDay(for: currentDay) == today && abs(index(of: date) - radius) < radius / 2
    }

    func nearestIndex(x: CGFloat, width: CGFloat, inset: CGFloat) -> Int {
        min(lastIndex, max(0, Int(((x + inset) / width).rounded())))
    }
}

/// SwiftUI can create and size the strip before UIKit attaches it to the
/// window. Apply the initial position once the scrollable content exists.
private final class DayCollection: UICollectionView {
    var selectedX: CGFloat = 0
    var needsPosition = true
    var reduceMotion = false {
        didSet {
            if reduceMotion != oldValue { setNeedsLayout() }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            needsPosition = true
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if needsPosition, window != nil, bounds.width > 0, contentSize.width > bounds.width {
            needsPosition = false
            if abs(contentOffset.x - selectedX) > 0.5 {
                setContentOffset(CGPoint(x: selectedX, y: 0), animated: false)
                super.layoutSubviews()
            }
        }
        for cell in visibleCells {
            let distance = abs(cell.center.x - bounds.midX)
            let emphasis = max(0, 1 - distance / max(1, cell.bounds.width))
            let scale = reduceMotion ? 1 : 1 + 0.08 * emphasis
            cell.contentView.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
    }
}

/// Keep the shared diary date stable until the released day snaps to center.
private struct ScrollingDays<Content: View>: UIViewRepresentable {
    let date: Date
    let today: Date
    let size: CGSize
    let minWidth: CGFloat
    let reduceMotion: Bool
    let select: (Date) -> Void
    let content: (Date) -> Content

    private var columns: Int {
        [7, 5, 3, 1].first { CGFloat($0) * minWidth <= size.width } ?? 1
    }
    var stride: CGFloat { max(1, floor(size.width / CGFloat(columns))) }
    private var inset: CGFloat { (size.width - stride) / 2 }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> DayCollection {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        let view = DayCollection(frame: CGRect(origin: .zero, size: size), collectionViewLayout: layout)
        view.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "day")
        view.delegate = context.coordinator
        view.dataSource = context.coordinator
        view.backgroundColor = .clear
        view.allowsSelection = false // The hosted day buttons handle taps.
        view.contentInsetAdjustmentBehavior = .never
        view.showsHorizontalScrollIndicator = false
        view.scrollsToTop = false
        view.bounces = false
        view.decelerationRate = .fast
        view.accessibilityIdentifier = "diary.days"
        return view
    }

    func updateUIView(_ view: DayCollection, context: Context) {
        let coordinator = context.coordinator
        let changed = coordinator.row.date != date
        let resized = coordinator.row.columns != columns || coordinator.row.size != size
        let reset = !coordinator.ready || resized || !coordinator.days.includes(date, through: today)
        coordinator.row = self
        view.reduceMotion = reduceMotion
        if reset {
            coordinator.ready = true
            coordinator.days = DiaryStripDays(around: date, through: today)
            let layout = view.collectionViewLayout as! UICollectionViewFlowLayout
            layout.itemSize = CGSize(width: stride, height: max(1, floor(size.height)))
            // Disabled trailing days fill the space to the right of Today.
            view.contentInset = UIEdgeInsets(top: 0, left: inset, bottom: 0, right: inset - CGFloat(columns / 2) * stride)
            view.reloadData()
        } else {
            view.reconfigureItems(at: view.indexPathsForVisibleItems)
        }
        if changed || reset {
            coordinator.releasedDay = nil
            let index = coordinator.days.index(of: min(date, today))
            let x = CGFloat(index) * stride - inset
            view.selectedX = x
            if reset || view.needsPosition || view.window == nil {
                view.needsPosition = true
                view.setNeedsLayout()
                return
            }
            let distance = abs(x - view.contentOffset.x)
            let animate = !reduceMotion && !UIAccessibility.isVoiceOverRunning && distance <= 7 * stride
            if distance > 0.5 { view.setContentOffset(CGPoint(x: x, y: 0), animated: animate) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate {
        var row: ScrollingDays
        var days: DiaryStripDays
        var ready = false
        var releasedDay: Date?

        init(_ row: ScrollingDays) {
            self.row = row
            days = DiaryStripDays(around: row.date, through: row.today)
        }

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            days.lastIndex + 1 + row.columns / 2
        }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "day", for: indexPath)
            let button = row.content(days.day(at: indexPath.item))
            cell.contentConfiguration = UIHostingConfiguration { button }.margins(.all, 0)
            return cell
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { releasedDay = nil }

        func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity _: CGPoint,
                                       targetContentOffset target: UnsafeMutablePointer<CGPoint>) {
            let index = days.nearestIndex(x: scrollView.contentOffset.x, width: row.stride, inset: row.inset)
            releasedDay = days.day(at: index)
            target.pointee.x = CGFloat(index) * row.stride - row.inset
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle(scrollView) }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { settle(scrollView) }
        }

        private func settle(_ scrollView: UIScrollView) {
            let day = releasedDay ?? row.date
            releasedDay = nil
            let index = days.index(of: min(day, row.today))
            let x = CGFloat(index) * row.stride - row.inset
            if abs(x - scrollView.contentOffset.x) > 0.5 {
                scrollView.setContentOffset(CGPoint(x: x, y: 0), animated: !row.reduceMotion)
            }
            if day != row.date { row.select(day) }
        }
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
                    Text(subtitle).font(.caption).foregroundStyle(Theme.muted)
                }
            }
            .foregroundStyle(Theme.ink)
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
                    .font(.subheadline.bold()).foregroundStyle(Theme.accent)
                    .accessibilityElement(children: .ignore).accessibilityLabel("\(amount) kcal")
                } else {
                    Text(imported ? "No calories imported" : "—").font(.subheadline)
                }
                if !portion.isEmpty {
                    Text(portion).font(.caption).foregroundStyle(Theme.muted)
                }
            }
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .frame(width: min(116, columnWidth), alignment: .trailing)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted)
                .opacity(showsChevron ? 1 : 0).accessibilityHidden(true)
        }
        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: 44).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct DiaryScreen: View {
    @EnvironmentObject private var store: Diary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ScaledMetric private var dayHeight: CGFloat = 60
    @ScaledMetric private var dayWidth: CGFloat = 44
    @Binding var date: Date
    let today: Date
    let onCalendar: () -> Void
    let onAdd: () -> Void
    let onEdit: (Food) -> Void
    let onRepeat: (Food) -> Void
    let onCopy: (Food) -> Void

    @State private var inspected: UUID?
    private var day: String { Day.key(date) }

    var body: some View {
        let nutrition = DayNutrition(date: date, foods: store.effectiveFoods(day), status: store.logStatus(day))
        GeometryReader { geometry in
            let wide = horizontalSizeClass == .regular && geometry.size.width >= 700 && !typeSize.isAccessibilitySize && !nutrition.foods.isEmpty
            HStack(spacing: 0) {
                entries(nutrition, wide: wide)
                if wide, let food = nutrition.foods.first(where: { $0.id == inspected }) ?? nutrition.foods.first {
                    Divider()
                    detail(food)
                        .frame(width: geometry.size.width * 0.46)
                }
            }
        }
        .background(Theme.bg)
        .onChange(of: day) { inspected = nil }
    }

    private func detail(_ food: Food) -> some View {
        let facts = DayNutrition(date: date, foods: [food])
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(food.name).font(.title2.bold())
                FoodSource(item: food)
                if !food.portionDisplay.isEmpty { Text(food.portionDisplay).foregroundStyle(Theme.muted) }
                Text(facts.energyDescription).font(.title.bold()).monospacedDigit()
                ForEach(NutritionMetric.macros) { metric in
                    LabeledContent(metric.name, value: facts.amount(metric.field).formatted(unit: "g", fractionDigits: metric.fractionDigits))
                }
                QualityFoodDetails(food: food)
                if food.sourceType != "apple_health" {
                    Button("Edit entry", systemImage: "pencil") { onEdit(food) }
                        .controlSize(.large).ritmActionStyle(prominent: true)
                } else {
                    Text(food.note).font(.subheadline).foregroundStyle(Theme.muted)
                }
                if food.canRepeat {
                    Button("Copy to…", systemImage: "doc.on.doc") { onCopy(food) }
                        .controlSize(.large).ritmActionStyle()
                }
            }.panel().padding(16)
        }.id(food.id).accessibilityIdentifier("diary.detail")
    }

    private func entries(_ nutrition: DayNutrition, wide: Bool) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    JournalDateField(date: $date, today: today, prefix: "diary.date", calendarIdentifier: "diary.calendar",
                                     onCalendar: onCalendar)
                    calendarStrip
                    if !typeSize.isAccessibilitySize || !nutrition.foods.isEmpty || nutrition.status != .unresolved {
                        logHeader(nutrition)
                            .id(day)
                            .padding(typeSize.isAccessibilitySize ? 10 : 16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 26))
                    }
                }
                .buttonStyle(.borderless)
                .lineLimit(nil)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            if typeSize.isAccessibilitySize && nutrition.foods.isEmpty {
                Button(action: onAdd) {
                    Text("Add entry").font(.headline)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .ritmActionStyle(prominent: true)
                .accessibilityIdentifier("diary.add")
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            if !nutrition.foods.isEmpty {
                Section {
                    ForEach(nutrition.foods) { food in
                        if food.sourceType == "apple_health" {
                            Group {
                                if wide {
                                    rowWithFavourite(food) {
                                        Button { inspected = food.id } label: {
                                            DiaryFoodRow(food: food, showsChevron: true)
                                        }.buttonStyle(.plain)
                                    }
                                } else { importedFood(food) }
                            }
                            .listRowInsets(EdgeInsets(top: 10, leading: food.canRepeat ? 6 : 16, bottom: 10, trailing: 16))
                        } else {
                            editableFood(food, wide: wide)
                                .listRowInsets(EdgeInsets(top: 10, leading: 6, bottom: 10, trailing: 16))
                                .listRowBackground(wide && (inspected ?? nutrition.foods.first?.id) == food.id ? Theme.accent.opacity(0.12) : Theme.panel)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button("Delete", systemImage: "trash", role: .destructive) {
                                        store.delete(food, day: nutrition.id)
                                    }.tint(.red)
                                }
                        }
                    }
                }
            }
            if typeSize.isAccessibilitySize {
                Section {
                    dayControls(nutrition).id(day).listRowBackground(Theme.panel)
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(12)
        .contentMargins(.top, 12, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .foregroundStyle(Theme.ink)
    }

    private var calendarStrip: some View {
        HStack(spacing: 0) {
            weekButton(-1)
            GeometryReader { geometry in
                if geometry.size.width > 0 {
                    let minWidth = typeSize.isAccessibilitySize ? max(44, geometry.size.width / 3 - 0.1) : max(44, dayWidth)
                    let days = ScrollingDays(date: date, today: today, size: geometry.size,
                                             minWidth: minWidth, reduceMotion: reduceMotion,
                                             select: { date = $0 }, content: dayButton)
                    days.background {
                        let lens = RoundedRectangle(cornerRadius: 13)
                        lens.fill(.linearGradient(colors: [Theme.accent.opacity(0.16), Theme.accent.opacity(0.07)],
                                                  startPoint: .top, endPoint: .bottom))
                            .overlay { lens.strokeBorder(Theme.accent, lineWidth: 2) }
                            .frame(width: max(0, days.stride - 2))
                            .padding(.vertical, 1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            }
            .frame(height: max(56, dayHeight))
            weekButton(1)
        }
        .padding(.vertical, 4)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("diary.week.strip")
    }

    private func weekButton(_ direction: Int) -> some View {
        let candidate = DiaryWeek.selection(from: date, movingBy: direction, through: today)
        return Button {
            moveWeek(direction)
        } label: {
            Image(systemName: direction < 0 ? "chevron.left.2" : "chevron.right.2")
                .font(.caption.bold()).dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(candidate == nil)
        .accessibilityLabel(direction < 0 ? "Previous week" : "Next week")
        .accessibilityIdentifier(direction < 0 ? "diary.week.previous" : "diary.week.next")
    }

    private func moveWeek(_ direction: Int) {
        if let candidate = DiaryWeek.selection(from: date, movingBy: direction, through: today) {
            date = candidate
        }
    }

    private func dayButton(_ day: Date) -> some View {
        let calendar = Day.calendar
        let selected = calendar.isDate(day, inSameDayAs: date)
        let future = day > today
        let current = calendar.isDate(day, inSameDayAs: today)
        let status = store.logStatus(Day.key(day))
        return Button { date = day } label: {
            VStack(spacing: 5) {
                Text(day.formatted(.dateTime.weekday(typeSize.isAccessibilitySize ? .narrow : .abbreviated).locale(journalLocale)))
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(current ? Theme.accent : Theme.muted)
                Text(day.formatted(.dateTime.day().locale(journalLocale)))
                    .font(.system(.headline, design: .rounded))
                Circle().fill(Theme.accent)
                    .frame(width: 5, height: 5)
                    .opacity(status == .recorded || status == .incomplete ? 1 : 0)
            }
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
            .foregroundStyle(Theme.ink)
            .opacity(future ? 0.38 : 1)
        }
        .buttonStyle(.plain)
        .disabled(future)
        .accessibilityLabel((current ? "Today, " : "") + day.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(journalLocale)))
        .accessibilityValue(status == .recorded ? "Food logged" : (status == .incomplete || status == .notLogged) ? "Incomplete" : status == .fasting ? "Fasting" : "No entries")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("diary.day.\(Day.key(day))")
    }

    private func logHeader(_ nutrition: DayNutrition) -> some View {
        let energy = nutrition.amount(\.kcal)
        return VStack(alignment: .leading, spacing: 12) {
            if typeSize.isAccessibilitySize {
                if nutrition.foods.isEmpty {
                    Text(emptyDayTitle(nutrition.status)).font(.headline)
                } else {
                    Text(nutrition.energyDescription).font(.headline).monospacedDigit()
                }
            } else {
                CardPair {
                    Text("Food log").font(.title2.bold())
                } trailing: {
                    if energy.value != nil {
                        Text(nutrition.energyDescription).font(.subheadline.bold()).foregroundStyle(Theme.muted)
                    }
                }
            }
            if !nutrition.foods.isEmpty && (nutrition.status == .fasting || nutrition.status == .incomplete) {
                Text(nutrition.status == .fasting
                     ? "Fasting · Saved entries count as zero."
                     : "Incomplete · Excluded from trends.")
                    .font(.footnote.weight(.medium)).foregroundStyle(Theme.ink)
                    .accessibilityIdentifier("diary.status.summary")
            }
            if !typeSize.isAccessibilitySize { dayControls(nutrition) }
        }
    }

    private func dayControls(_ nutrition: DayNutrition) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if nutrition.foods.isEmpty {
                emptyDay(nutrition)
            } else {
                DayStatusActions(status: nutrition.status, prefix: "diary.status", hasFood: true) {
                    store.setLogStatus($0, day: day, overridingFood: $0 == .fasting)
                }
            }
        }
    }

    private func emptyDay(_ nutrition: DayNutrition) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CardPair {
                if !typeSize.isAccessibilitySize || nutrition.status == .unresolved {
                    Text(emptyDayTitle(nutrition.status)).font(.headline)
                }
            } trailing: {
                if nutrition.status == .notLogged || nutrition.status == .fasting {
                    Button("Clear status") { store.setLogStatus(nil, day: day) }
                        .font(.subheadline)
                        .accessibilityIdentifier("diary.status.clear")
                }
            }
            DayStatusActions(status: nutrition.status, prefix: "diary.status") {
                store.setLogStatus($0, day: day)
            }
            if !typeSize.isAccessibilitySize {
                Button(action: onAdd) {
                    Label("Add entry", systemImage: "plus").font(.subheadline.bold())
                }
                .controlSize(.large)
                .ritmActionStyle(prominent: true)
                .accessibilityIdentifier("diary.add")
            }
        }
    }

    private func emptyDayTitle(_ status: DayLogStatus) -> String {
        switch status {
        case .fasting: return "Fasting"
        case .notLogged: return "Incomplete"
        default: return "No entries yet"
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
                .font(.caption).foregroundStyle(Theme.muted)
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
