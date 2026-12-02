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
                .environment(\.locale, Locale(identifier: "ru_RU"))
                .tint(Theme.accent)
                .alert("Дневник", isPresented: Binding(get:{store.error != nil}, set:{if !$0 {store.error = nil}})) {
                    Button("Понятно") { store.error = nil }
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
        case login, calendar, health, edit(Food, day: String)

        var id: String {
            switch self {
            case .calendar: return "calendar"
            case .login: return "login"
            case .health: return "health"
            case .edit(let food, _): return food.id.uuidString
            }
        }
    }

    var body: some View {
        tabs
        .sheet(item: $screen) { sheet in
            switch sheet {
            case .edit(let food, let day): Capture(day: day, manual: true, editing: food)
            case .login: LoginScreen()
            case .health: HealthScreen()
            case .calendar:
                DatePicker("Дата", selection: $date, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding()
                    .presentationDetents([.medium, .large])
                    .accessibilityIdentifier("date.picker")
                    .onChange(of: Day.key(date)) { screen = nil }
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
                    .tabItem { Label("Обзор", systemImage: "chart.bar.xaxis").accessibilityIdentifier("tab.overview") }
                    .tag(HomeTab.overview)
                diaryPage
                    .tabItem { Label("Дневник", systemImage: "book").accessibilityIdentifier("tab.diary") }
                    .tag(HomeTab.diary)
                addPage
                    .tabItem { Label("Добавить", systemImage: "plus.circle").accessibilityIdentifier("tab.add") }
                    .tag(HomeTab.add)
            }
        }
    }

    @available(iOS 18.0, *)
    private var modernTabs: some View {
        TabView(selection: $tab) {
            Tab("Обзор", systemImage: "chart.bar.xaxis", value: HomeTab.overview) { overviewPage }
                .accessibilityIdentifier("tab.overview")
            Tab("Дневник", systemImage: "book", value: HomeTab.diary) { diaryPage }
                .accessibilityIdentifier("tab.diary")
            Tab("Добавить", systemImage: "plus.circle", value: HomeTab.add, role: addTabRole) { addPage }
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
            OverviewScreen(today: today, selectedDate: date, onSelectWeek: { screen = .calendar })
                .navigationTitle("Обзор")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { integrations }
        }
    }

    private var diaryPage: some View {
        NavigationStack {
            DiaryScreen(date: $date, today: today, onCalendar: { screen = .calendar },
                        onAdd: { tab = .add }, onEdit: { screen = .edit($0, day: Day.key(date)) })
                .navigationTitle("Дневник")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { integrations }
        }
    }

    private var addPage: some View {
        Capture(day: Day.key(date), manual: false, embedded: true, onSaved: { tab = .diary })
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

private struct DiaryScreen: View {
    @EnvironmentObject private var store: Diary
    @Binding var date: Date
    let today: Date
    let onCalendar: () -> Void
    let onAdd: () -> Void
    let onEdit: (Food) -> Void

    private var day: String { Day.key(date) }

    var body: some View {
        let nutrition = DayNutrition(date: date, foods: store.effectiveFoods(day))
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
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
                Button(action: onCalendar) {
                    Label(selectedDateTitle, systemImage: "calendar")
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .frame(minHeight: 44)
                }
                .accessibilityHint("Открыть календарь")
                .accessibilityIdentifier("diary.calendar")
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
    }

    private var selectedDateTitle: String {
        let calendar = Day.calendar
        var format = Date.FormatStyle().day().month(.wide).locale(journalLocale)
        if !calendar.isDate(date, equalTo: today, toGranularity: .year) { format = format.year() }
        let title = date.formatted(format)
        return calendar.isDate(date, inSameDayAs: today) ? "Сегодня, " + title : title
    }

    private func weekButton(_ direction: Int) -> some View {
        let candidate = DiaryWeek.selection(from: date, movingBy: direction, through: today)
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
        .accessibilityLabel(direction < 0 ? "Предыдущая неделя" : "Следующая неделя")
        .accessibilityIdentifier(direction < 0 ? "diary.week.previous" : "diary.week.next")
    }

    private func dayButton(_ day: Date) -> some View {
        let calendar = Day.calendar
        let selected = calendar.isDate(day, inSameDayAs: date)
        let future = day > today
        let current = calendar.isDate(day, inSameDayAs: today)
        return Button { date = day } label: {
            VStack(spacing: 5) {
                Text(day.formatted(.dateTime.weekday(.abbreviated).locale(journalLocale)))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(selected ? .white.opacity(0.85) : Theme.muted)
                Text(day.formatted(.dateTime.day().locale(journalLocale)))
                    .font(.system(.headline, design: .rounded))
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(selected ? .white : Theme.ink)
            .background(selected ? Theme.accent : current ? Theme.bg : .clear, in: RoundedRectangle(cornerRadius: 13))
            .opacity(future ? 0.38 : 1)
        }
        .buttonStyle(.plain)
        .disabled(future)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(journalLocale)))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("diary.day.\(Day.key(day))")
    }

    private func entries(_ nutrition: DayNutrition) -> some View {
        let energy = nutrition.amount(\.kcal)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Рацион").font(.title2.bold())
                Spacer()
                if energy.value != nil {
                    Text(energy.formatted(unit: "ккал")).font(.subheadline.bold()).foregroundStyle(Theme.muted)
                }
            }
            if nutrition.foods.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Пока нет записей").font(.headline)
                    Button(action: onAdd) {
                        Label("Добавить запись", systemImage: "plus")
                            .font(.subheadline.bold())
                    }
                    .controlSize(.large)
                    .ritmActionStyle(prominent: true)
                    .accessibilityIdentifier("diary.add")
                }
                .panel()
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
                completion(energy)
            }
        }
    }

    private func importedFood(_ food: Food) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Питание из Apple Health", systemImage: "heart.fill").font(.headline)
            Text(food.note).font(.subheadline).foregroundStyle(Theme.muted)
            Text(food.kcal.map { NutrientAmount.complete($0).formatted(unit: "ккал") } ?? "Калории не переданы")
                .font(.headline)
            Text("Суточный итог. Изменения в приложении-источнике появятся после синхронизации.")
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
                Text(energy.formatted(unit: "ккал")).font(.subheadline.bold()).foregroundStyle(Theme.accent)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("diary.food")
    }

    private func completion(_ energy: NutrientAmount) -> some View {
        let complete = store.complete(day)
        let available = energy.value != nil && !energy.isPartial
        return VStack(spacing: 6) {
            Button { store.toggleComplete(day) } label: {
                Label(complete ? "День учтён полностью" : "Я записал всё за день",
                      systemImage: complete ? "checkmark.circle.fill" : "circle")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .disabled(!available)
            .accessibilityIdentifier("diary.complete")
            Text(available
                 ? "Для расчёта расхода нужны полные дни. После правки рациона подтвердите день заново."
                 : "Чтобы подтвердить день, укажите калорийность всех записей.")
                .font(.caption).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
