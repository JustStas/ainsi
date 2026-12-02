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
    @EnvironmentObject private var store: Diary
    @ObservedObject private var auth = Auth.shared
    @State private var progress = false
    @State private var date = Date()
    @State private var screen: Sheet?
    enum Sheet: Identifiable {
        case scan, manual, login, calendar, health, edit(Food)
        var id: String {
            switch self {
            case .scan: return "scan"
            case .manual: return "manual"
            case .calendar: return "calendar"
            case .login: return "login"
            case .health: return "health"
            case .edit(let item): return item.id.uuidString
            }
        }
    }
    var day: String { Day.key(date) }
    var items: [Food] { store.effectiveFoods(day) }
    var today: Bool { Day.calendar.isDateInToday(date) }
    var body: some View {
        NavigationStack {
            Group {
                if progress { ProgressScreen() }
                else { diary.toolbar(.hidden, for: .navigationBar) }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack {
                    tab("Дневник", "fork.knife", false)
                    tab("Вес и цель", "chart.line.uptrend.xyaxis", true)
                }.padding(.horizontal, 20).padding(.vertical, 9).background(.white)
            }
        }
        .sheet(item: $screen) { sheet in
            switch sheet {
            case .scan: Capture(day:day, manual:false)
            case .manual: Capture(day:day, manual:true)
            case .edit(let food): Capture(day:day, manual:true, editing:food)
            case .login: LoginScreen()
            case .health: HealthScreen()
            case .calendar:
                DatePicker("Дата", selection:$date, in: ...Date(), displayedComponents:.date)
                    .datePickerStyle(.graphical).padding().presentationDetents([.medium,.large])
                    .onChange(of: date) { screen = nil }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            if screen == nil, Day.calendar.isDateInYesterday(date) { date = Date() }
        }
    }
    func tab(_ title:String, _ icon:String, _ selected:Bool) -> some View {
        Button { progress = selected } label: {
            Label(title, systemImage:icon).font(.subheadline.weight(.semibold))
                .frame(maxWidth:.infinity, minHeight:44)
                .background(progress == selected ? Theme.bg : .clear, in:Capsule())
                .foregroundStyle(progress == selected ? Theme.accent : Theme.muted)
        }.accessibilityIdentifier(selected ? "tab.progress" : "tab.diary")
    }
    var diary: some View {
        ScrollView {
            VStack(alignment:.leading, spacing:16) {
                HStack {
                    Label("Ритм", systemImage:"waveform.path").font(.system(.title, design:.rounded, weight:.bold))
                    Spacer()
                    Button { screen = .health } label: {
                        Image(systemName: "heart.fill").font(.headline)
                            .frame(width:44, height:44).background(.white, in: Circle())
                    }.accessibilityLabel("Apple Health").accessibilityIdentifier("diary.health")
                    Button { screen = .login } label: {
                        Label("ChatGPT", systemImage:auth.connected ? "checkmark.circle.fill" : "person.crop.circle")
                            .font(.subheadline.bold()).padding(.horizontal,14).padding(.vertical,10)
                            .background(.white,in:Capsule())
                    }.accessibilityIdentifier("diary.login")
                }
                HStack {
                    step(-1)
                    Spacer()
                    Button { screen = .calendar } label: {
                        let stamp = date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier:"ru_RU")))
                        Text((today ? "Сегодня, " : "") + stamp).font(.headline)
                        Image(systemName:"chevron.down").font(.caption.bold())
                    }
                    Spacer()
                    step(1).disabled(today)
                }
                overview
                HStack(spacing:10) {
                    Button { screen = .scan } label: {
                        Label("Фото или скриншот",systemImage:"viewfinder").frame(maxWidth:.infinity,minHeight:52)
                            .foregroundStyle(Theme.ink).background(Theme.lime,in:Capsule())
                    }.accessibilityIdentifier("diary.scan")
                    Button { screen = .manual } label: {
                        Image(systemName:"square.and.pencil").font(.title3).frame(width:54,height:52)
                            .background(.white,in:Circle())
                    }.accessibilityLabel("Добавить вручную").accessibilityIdentifier("diary.manual")
                }.font(.headline)
                entries
            }.padding(.horizontal,18).padding(.vertical,14)
        }.background(Theme.bg).foregroundStyle(Theme.ink)
    }
    func step(_ n:Int) -> some View {
        Button { date = Day.calendar.date(byAdding:.day,value:n,to:date) ?? date } label: {
            Image(systemName:n < 0 ? "chevron.left" : "chevron.right").font(.subheadline.bold())
                .frame(width:40,height:40).background(.white,in:Circle())
        }.accessibilityLabel(n < 0 ? "Предыдущий день" : "Следующий день")
    }
    var overview: some View {
        let energy = items.total(\.kcal)
        let usedValue = energy.value.rounded()
        let amount = usedValue.formatted(.number.precision(.fractionLength(0)))
        let amountText = energy.complete ? amount : (energy.value > 0 ? "≥" + amount : "—")
        let used = Int(exactly: usedValue)
        let target = today ? Coach.result(weights:store.weights, calories:store.dailyCalories, settings:store.settings, today:day).target : nil
        return VStack(spacing:18) {
            HStack {
                VStack(alignment:.leading,spacing:6) {
                    Text("СЪЕДЕНО").font(.caption.bold()).tracking(1.6).foregroundStyle(Theme.lime)
                    HStack(alignment:.firstTextBaseline,spacing:6) {
                        Text(amountText)
                            .font(.system(size:46,weight:.bold,design:.rounded)).minimumScaleFactor(0.6)
                        Text("ккал").font(.headline)
                    }
                    if let target {
                        if energy.complete, let used, used < Int.max - target {
                            Text("Цель \(target) · " + (target >= used ? "осталось \(target-used)" : "сверх \(used-target)"))
                                .font(.subheadline)
                        } else {
                            Text("Цель \(target)").font(.subheadline)
                        }
                    } else if today {
                        Button("Настроить цель  ›") { progress = true }.foregroundStyle(Theme.lime).font(.subheadline.bold())
                    }
                }
                Spacer()
                if energy.complete {
                    ZStack {
                        Circle().stroke(.white.opacity(0.19),lineWidth:8)
                        if let target, target > 0 {
                            Circle().trim(from:0,to:min(1,usedValue/Double(target)))
                                .stroke(Theme.lime,style:StrokeStyle(lineWidth:8,lineCap:.round))
                                .rotationEffect(.degrees(-90))
                        }
                        Image(systemName:"flame.fill").font(.title).foregroundStyle(Theme.lime)
                    }.frame(width:70,height:70).padding(.trailing,5)
                }
            }
            Rectangle().fill(.white.opacity(0.19)).frame(height:1)
            HStack(spacing:0) {
                nutrient("Белки", \.protein, Theme.lime)
                nutrient("Жиры", \.fat, .orange)
                nutrient("Углеводы", \.carbs, .cyan)
                nutrient("Клетчатка", \.fiber, Color(red:1,green:0.68,blue:0.64))
            }
            if items.contains(where: { $0.protein == nil || $0.fat == nil || $0.carbs == nil || $0.fiber == nil }) {
                Text("≥ учтена часть данных    ·    — нет данных").font(.caption)
            }
        }.padding(20).foregroundStyle(.white)
            .background(LinearGradient(colors:[Theme.accent,Theme.ink],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:28))
    }
    func nutrient(_ label:String,_ field:KeyPath<Food,Double?>,_ tint:Color) -> some View {
        let total = items.total(field)
        let amount = total.value.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier:"ru_RU")))
        return VStack(alignment:.leading,spacing:6) {
            Capsule().fill(tint).frame(width:20,height:4)
            Text(label).font(.caption)
            Text(!total.complete && total.value == 0 ? "—" : (total.complete ? "" : "≥") + amount + " г")
                .font(.system(.headline,design:.rounded))
        }.frame(maxWidth:.infinity,alignment:.leading).lineLimit(1).minimumScaleFactor(0.65)
    }
    var entries: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Рацион").font(.title2.bold())
            if items.isEmpty {
                VStack(alignment:.leading,spacing:10) {
                    Text("Пока нет записей").font(.headline)
                    Text("Сфотографируйте блюдо, загрузите заказ или укажите данные сами.")
                        .font(.subheadline).foregroundStyle(Theme.muted)
                    Button("Добавить вручную  ›") { screen = .manual }.font(.subheadline.bold())
                }.panel()
            } else {
                VStack(spacing:15) {
                    ForEach(items) { item in
                        if item.sourceType == "apple_health" {
                            VStack(alignment: .leading, spacing: 7) {
                                Label("Питание из Apple Health", systemImage: "heart.fill").font(.headline)
                                Text(item.note).font(.subheadline).foregroundStyle(Theme.muted)
                                Text(item.kcal.map { "\($0.formatted(.number.precision(.fractionLength(0)))) ккал" } ?? "Калории не переданы")
                                    .font(.headline)
                                Text("Суточный итог. Изменения в приложении-источнике появятся после синхронизации.")
                                    .font(.caption).foregroundStyle(Theme.muted)
                            }.accessibilityIdentifier("diary.healthFood")
                        } else {
                          Button { screen = .edit(item) } label: {
                            HStack {
                                VStack(alignment:.leading,spacing:4) {
                                    Text(item.name).font(.headline)
                                    Text([item.restaurant,item.portion,item.multiplier == 1 ? "" : FoodDraft.format(item.multiplier * 100) + "%"].filter{!$0.isEmpty}.joined(separator:" · "))
                                        .font(.caption).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                Text("\(Int(((item.kcal ?? 0)*item.multiplier).rounded())) ккал").font(.subheadline.bold())
                                Image(systemName:"chevron.right").font(.caption)
                            }.multilineTextAlignment(.leading)
                        }.accessibilityIdentifier("diary.food")
                        }
                        if item.id != items.last?.id { Divider() }
                    }
                }.panel()
                Button { store.toggleComplete(day) } label: {
                    Label(store.complete(day) ? "День учтён полностью" : "Я записал всё за день",systemImage:store.complete(day) ? "checkmark.circle.fill":"circle")
                        .font(.headline).frame(maxWidth:.infinity,minHeight:44)
                }.accessibilityIdentifier("diary.complete")
                Text("Для расчёта расхода нужны полные дни. После правки рациона подтвердите день заново.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }.padding(.vertical,6)
    }
}
