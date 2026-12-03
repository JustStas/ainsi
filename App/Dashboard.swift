import SwiftUI

enum Theme {
    static let bg = Color(red: 0.96, green: 0.96, blue: 0.93)
    static let ink = Color(red: 0.10, green: 0.19, blue: 0.16)
    static let accent = Color(red: 0.10, green: 0.33, blue: 0.27)
    static let lime = Color(red: 0.84, green: 0.95, blue: 0.52)
    static let muted = Color(red: 0.36, green: 0.43, blue: 0.41)
}

extension View {
    func panel() -> some View {
        padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 26))
    }

    @ViewBuilder
    func ritmActionStyle(prominent: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if prominent {
                buttonStyle(.glassProminent).foregroundStyle(.white)
            } else {
                buttonStyle(.glass)
            }
        } else if prominent {
            buttonStyle(.borderedProminent).foregroundStyle(.white)
        } else {
            buttonStyle(.bordered)
        }
    }
}

@main struct Ritm: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var health = HealthService()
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
            if UserDefaults.standard.bool(forKey: "testSummary"), !FileManager.default.fileExists(atPath: url.path) {
                let today = Day.key(.now)
                let macros = MacroTargets(protein: 160, fat: 80, carbs: 260, fiber: 30)
                _ = diary.setSettings(CoachSettings(goal: .maintain, rate: 0.2, baseline: 2400, goalWeight: nil, macroTargets: macros), today: today)
                diary.save([Food(name: "Lunch", kcal: 1300, protein: 40, fat: 90, carbs: 40, fiber: 5)], day: today)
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
                    Food(name: "20 Chicken McNuggets® Sharebox®", kcal: 869,
                         sourceURL: "https://www.mcdonalds.com/gb/en-gb/product/20-chicken-mcnuggets-sharebox.html",
                         sourceType: "verified", restaurant: "McDonald’s UK", servingCount: 1),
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
                .preferredColorScheme(.light)
                .environment(\.locale, journalLocale)
                .tint(Theme.accent)
                .alert("Diary", isPresented: Binding(get:{store.error != nil}, set:{if !$0 {store.error = nil}})) {
                    Button("OK") { store.error = nil }
                } message: { Text(store.error ?? "") }
                .task { await health.synchronize(store) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { await health.synchronize(store) } }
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
    @State private var tab = HomeTab.overview
    @State private var today = Day.calendar.startOfDay(for: Date())
    @State private var date = Day.calendar.startOfDay(for: Date())
    @State private var screen: Sheet?

    private enum HomeTab: Hashable {
        case overview, diary, add
    }

    private enum Sheet: Identifiable {
        case login, calendar, health, edit(Food, day: String), repeatFood(Food, day: String)

        var id: String {
            switch self {
            case .calendar: return "calendar"
            case .login: return "login"
            case .health: return "health"
            case .edit(let food, _): return food.id.uuidString
            case .repeatFood(let food, _): return "repeat-" + food.id.uuidString
            }
        }
    }

    var body: some View {
        tabs
        .task(id: Day.key(today)) { store.preparePlan(today: Day.key(today)) }
        .sheet(item: $screen) { sheet in
            switch sheet {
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
                        onRepeat: { screen = .repeatFood($0, day: Day.key(today)) })
                .navigationTitle("Diary")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { integrations }
        }
    }

    private var addPage: some View {
        Capture(day: Day.key(date), manual: false, embedded: true,
                onLoggedDay: { date = Day.date($0) }, onSaved: { tab = .diary })
    }

    @ToolbarContentBuilder
    private var integrations: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { screen = .health } label: {
                Image(systemName: "heart")
            }
            .accessibilityLabel("Apple Health")
            .accessibilityIdentifier("diary.health")

            Button { screen = .login } label: {
                Image(systemName: auth.connected ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
            }
            .accessibilityLabel("ChatGPT")
            .accessibilityIdentifier("diary.login")
        }
    }

    private func updateToday() {
        let current = Day.calendar.startOfDay(for: Date())
        if tab != .add, screen == nil, Day.calendar.isDate(date, inSameDayAs: today) {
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

    var body: some View {
        HStack(spacing: 8) {
            dayButton(-1)
            Button(action: onCalendar) {
                Label(dateTitle, systemImage: "calendar")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .accessibilityHint("Open calendar")
            .accessibilityValue(Day.key(date))
            .accessibilityIdentifier(calendarIdentifier)
            dayButton(1)

            Button("Today") { date = today }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .disabled(Day.calendar.isDate(date, inSameDayAs: today))
                .accessibilityIdentifier("\(prefix).today")
        }
        .padding(10)
        .background(.white, in: RoundedRectangle(cornerRadius: 24))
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
        .controlSize(.large)
        .ritmActionStyle()
        .disabled(candidate == nil)
        .accessibilityLabel(direction < 0 ? "Previous day" : "Next day")
        .accessibilityIdentifier("\(prefix).\(direction < 0 ? "previous" : "next")")
    }
}

struct JournalCalendarPicker: View {
    @Binding var date: Date
    let today: Date
    let identifier: String
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Button("Close", action: onClose)
                Spacer()
                Button("Today") {
                    date = today
                    onClose()
                }
                .accessibilityIdentifier("\(identifier).today")
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .accessibilityIdentifier(identifier)
                .onChange(of: Day.key(date)) { onClose() }
        }
        .padding()
        .presentationDetents([.medium, .large])
    }
}

struct DayStatusActions: View {
    let status: DayLogStatus
    let prefix: String
    var daySuffix = ""
    var prompt = "Mark day as"
    var hasFood = false
    let onSelect: (DayLogStatus) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                title.fixedSize()
                Spacer(minLength: 0)
                choices.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                title
                choices
            }
        }
    }

    private var title: some View {
        Text(prompt).font(.subheadline).foregroundStyle(Theme.muted)
    }

    private var choices: some View {
        HStack(spacing: 6) {
            choice("Incomplete", hasFood ? .incomplete : .notLogged)
            choice("Fasting", .fasting)
        }
        .font(.subheadline.weight(.semibold))
    }

    private func choice(_ name: String, _ value: DayLogStatus) -> some View {
        let active = status == value
        return Button(name) { onSelect(active ? (hasFood ? .recorded : .unresolved) : value) }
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

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            needsPosition = true
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard needsPosition, window != nil, bounds.width > 0, contentSize.width > bounds.width else { return }
        needsPosition = false
        if abs(contentOffset.x - selectedX) > 0.5 {
            setContentOffset(CGPoint(x: selectedX, y: 0), animated: false)
            super.layoutSubviews()
        }
    }
}

/// Delegate callbacks keep intermediate scroll positions out of the shared
/// diary date. UIKit supplies the projected resting point, including momentum.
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
    private var stride: CGFloat { max(1, floor(size.width / CGFloat(columns))) }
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

        func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                       targetContentOffset target: UnsafeMutablePointer<CGPoint>) {
            let index = days.nearestIndex(x: target.pointee.x, width: row.stride, inset: row.inset)
            target.pointee.x = CGFloat(index) * row.stride - row.inset
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle(scrollView) }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { settle(scrollView) }
        }

        private func settle(_ scrollView: UIScrollView) {
            let index = days.nearestIndex(x: scrollView.contentOffset.x, width: row.stride, inset: row.inset)
            let x = CGFloat(index) * row.stride - row.inset
            if abs(x - scrollView.contentOffset.x) > 0.5 {
                scrollView.setContentOffset(CGPoint(x: x, y: 0), animated: !row.reduceMotion)
            }
            row.select(days.day(at: index))
        }
    }
}

private struct DiaryScreen: View {
    @EnvironmentObject private var store: Diary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric private var dayHeight: CGFloat = 60
    @ScaledMetric private var dayWidth: CGFloat = 44
    @Binding var date: Date
    let today: Date
    let onCalendar: () -> Void
    let onAdd: () -> Void
    let onEdit: (Food) -> Void
    let onRepeat: (Food) -> Void

    private var day: String { Day.key(date) }

    var body: some View {
        let nutrition = DayNutrition(date: date, foods: store.effectiveFoods(day), status: store.logStatus(day))
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                JournalDateField(date: $date, today: today, prefix: "diary.date", calendarIdentifier: "diary.calendar",
                                 onCalendar: onCalendar)
                calendarStrip
                entries(nutrition)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Theme.bg)
        .foregroundStyle(Theme.ink)
    }

    private var calendarStrip: some View {
        VStack(spacing: 8) {
            HStack {
                weekButton(-1)
                Spacer(minLength: 6)
                Text(date.formatted(.dateTime.month(.wide).year().locale(journalLocale)))
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                Spacer(minLength: 6)
                weekButton(1)
            }
            GeometryReader { geometry in
                if geometry.size.width > 0 {
                    ScrollingDays(date: date, today: today, size: geometry.size,
                                  minWidth: max(44, dayWidth), reduceMotion: reduceMotion,
                                  select: { date = $0 }, content: dayButton)
                }
            }
            .frame(height: max(56, dayHeight))
        }
        .padding(10)
        .background(.white, in: RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("diary.week.strip")
    }

    private func weekButton(_ direction: Int) -> some View {
        let candidate = DiaryWeek.selection(from: date, movingBy: direction, through: today)
        return Button {
            moveWeek(direction)
        } label: {
            Image(systemName: direction < 0 ? "chevron.left.2" : "chevron.right.2")
                .font(.caption.bold()).frame(width: 44, height: 44)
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
                Text(day.formatted(.dateTime.weekday(.abbreviated).locale(journalLocale)))
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(selected ? .white.opacity(0.85) : Theme.muted)
                Text(day.formatted(.dateTime.day().locale(journalLocale)))
                    .font(.system(.headline, design: .rounded))
                Circle().fill(selected ? Theme.lime : Theme.accent)
                    .frame(width: 5, height: 5)
                    .opacity(status == .recorded || status == .incomplete ? 1 : 0)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
            .foregroundStyle(selected ? .white : Theme.ink)
            .background(selected ? Theme.accent : current ? Theme.bg : .clear, in: RoundedRectangle(cornerRadius: 13))
            .opacity(future ? 0.38 : 1)
        }
        .buttonStyle(.plain)
        .disabled(future)
        .accessibilityLabel((current ? "Today, " : "") + day.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(journalLocale)))
        .accessibilityValue(status == .recorded ? "Food logged" : (status == .incomplete || status == .notLogged) ? "Incomplete" : status == .fasting ? "Fasting" : "No entries")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("diary.day.\(Day.key(day))")
    }

    private func entries(_ nutrition: DayNutrition) -> some View {
        let energy = nutrition.amount(\.kcal)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Food log").font(.title2.bold())
                Spacer()
                if energy.value != nil {
                    Text(nutrition.energyDescription).font(.subheadline.bold()).foregroundStyle(Theme.muted)
                }
            }
            if nutrition.foods.isEmpty {
                emptyDay(nutrition)
            } else {
                DayStatusActions(status: nutrition.status, prefix: "diary.status", hasFood: true) {
                    store.setLogStatus($0, day: day, overridingFood: $0 == .fasting)
                }
                if nutrition.status == .fasting || nutrition.status == .incomplete {
                    Text(nutrition.status == .fasting
                         ? "Entries are saved but count as zero while Fasting is selected."
                         : "This day is excluded from nutrition totals, averages and calorie estimates.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(spacing: 12) {
                    ForEach(nutrition.foods) { food in
                        if food.sourceType == "apple_health" {
                            importedFood(food)
                        } else {
                            editableFood(food)
                        }
                        if food.id != nutrition.foods.last?.id { Divider() }
                    }
                }
                .panel()
            }
        }
    }

    private func emptyDay(_ nutrition: DayNutrition) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(emptyDayTitle(nutrition.status)).font(.headline)
                Spacer()
                if nutrition.status == .notLogged || nutrition.status == .fasting {
                    Button("Clear status") { store.setLogStatus(nil, day: day) }
                        .font(.subheadline)
                        .accessibilityIdentifier("diary.status.clear")
                }
            }
            DayStatusActions(status: nutrition.status, prefix: "diary.status") {
                store.setLogStatus($0, day: day)
            }
            Button(action: onAdd) {
                Label("Add entry", systemImage: "plus").font(.subheadline.bold())
            }
            .controlSize(.large)
            .ritmActionStyle(prominent: true)
            .accessibilityIdentifier("diary.add")
        }
        .panel()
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
            Label("Nutrition from Apple Health", systemImage: "heart.fill").font(.headline)
            Text(food.note).font(.subheadline).foregroundStyle(Theme.muted)
            Text(food.kcal.map { NutrientAmount.complete($0).formatted(unit: "kcal") } ?? "No calories imported")
                .font(.headline)
            Text("Daily total. Changes in the source app appear after syncing.")
                .font(.caption).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("diary.healthFood")
    }

    private func editableFood(_ food: Food) -> some View {
        let details = [food.restaurant, food.portionDisplay].filter { !$0.isEmpty }.joined(separator: " · ")
        let energy = DayNutrition(date: date, foods: [food]).energyDescription
        return Button { onEdit(food) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(food.name).font(.headline).foregroundStyle(Theme.ink)
                    if !details.isEmpty {
                        Text(details).font(.caption).foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: 0)
                Text(energy).font(.subheadline.bold()).foregroundStyle(Theme.accent)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("diary.food")
        .contextMenu {
            Button("Edit entry", systemImage: "pencil") { onEdit(food) }
            Button("Repeat today", systemImage: "plus.square.on.square") { onRepeat(food) }
            FavouriteButton(food: food)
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
