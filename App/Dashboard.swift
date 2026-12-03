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
            return Diary(url: FileManager.default.temporaryDirectory.appendingPathComponent(id))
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

struct EmptyDayStatusActions: View {
    let status: DayLogStatus
    let prefix: String
    var daySuffix = ""
    let onSelect: (DayLogStatus) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button("Not logged") { onSelect(.notLogged) }
                .ritmActionStyle(prominent: status == .notLogged)
                .disabled(status == .notLogged)
                .accessibilityIdentifier("\(prefix).notLogged\(daySuffix)")
            Button("Fasting") { onSelect(.fasting) }
                .ritmActionStyle(prominent: status == .fasting)
                .disabled(status == .fasting)
                .accessibilityIdentifier("\(prefix).fasting\(daySuffix)")
        }
        .font(.subheadline.weight(.semibold))
    }
}

private struct DiaryScreen: View {
    @EnvironmentObject private var store: Diary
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
                Text(DiaryWeek(containing: date).title)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                Spacer(minLength: 6)
                weekButton(1)
            }
            HStack(spacing: 4) {
                ForEach(DiaryWeek(containing: date).days, id: \.self) { date in
                    dayButton(date)
                }
            }
        }
        .padding(10)
        .background(.white, in: RoundedRectangle(cornerRadius: 24))
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            let horizontal = drag.translation.width
            guard abs(horizontal) >= 40, abs(horizontal) > abs(drag.translation.height) else { return }
            moveWeek(horizontal > 0 ? -1 : 1)
        })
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
                    .foregroundStyle(selected ? .white.opacity(0.85) : Theme.muted)
                Text(day.formatted(.dateTime.day().locale(journalLocale)))
                    .font(.system(.headline, design: .rounded))
                Circle().fill(selected ? Theme.lime : Theme.accent)
                    .frame(width: 5, height: 5)
                    .opacity(status == .recorded || status == .incomplete ? 1 : 0)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(selected ? .white : Theme.ink)
            .background(selected ? Theme.accent : current ? Theme.bg : .clear, in: RoundedRectangle(cornerRadius: 13))
            .opacity(future ? 0.38 : 1)
        }
        .buttonStyle(.plain)
        .disabled(future)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(journalLocale)))
        .accessibilityValue(status == .recorded ? "Food logged" : status == .incomplete ? "Incomplete" : status == .fasting ? "Fasting" : "No entries")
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
                    Text(energy.formatted(unit: "kcal")).font(.subheadline.bold()).foregroundStyle(Theme.muted)
                }
            }
            if nutrition.foods.isEmpty {
                emptyDay(nutrition)
            } else {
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
                incompleteToggle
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
            EmptyDayStatusActions(status: nutrition.status, prefix: "diary.status") {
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
        case .notLogged: return "Not logged"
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
        let energy = DayNutrition(date: date, foods: [food]).amount(\.kcal)
        return Button { onEdit(food) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(food.name).font(.headline).foregroundStyle(Theme.ink)
                    if !details.isEmpty {
                        Text(details).font(.caption).foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: 0)
                Text(energy.formatted(unit: "kcal")).font(.subheadline.bold()).foregroundStyle(Theme.accent)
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

    private var incompleteToggle: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Incomplete day", isOn: Binding(
                get: { store.logStatus(day) == .incomplete },
                set: { incomplete in
                    if incomplete != (store.logStatus(day) == .incomplete) { store.toggleIncomplete(day) }
                }
            ))
            .accessibilityIdentifier("diary.status.incomplete")
            Text("Mark days when some food is missing. Incomplete days are excluded from averages and calorie estimates.")
                .font(.caption).foregroundStyle(Theme.muted)
        }
        .panel()
    }
}
