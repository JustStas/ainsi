import SwiftUI
import Charts

private let russian = Locale(identifier: "ru_RU")
private let coachCaution = "Оценка для взрослых. При беременности, кормлении грудью, дефиците веса или расстройствах пищевого поведения согласуйте питание с врачом."

private func kg(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(1...2)).locale(russian))
}

private func shortDate(_ day: String) -> String {
    Day.date(day).formatted(.dateTime.day().month(.abbreviated).locale(russian))
}

private func parseWeight(_ text: String) -> Double? {
    guard let value = Double(text.replacingOccurrences(of: ",", with: ".")),
          Coach.weightRange.contains(value) else { return nil }
    return (value * 100).rounded() / 100
}

struct ProgressScreen: View {
    @EnvironmentObject private var store: Diary
    @State private var editor: Editor?
    let result: CoachResult
    let today: String

    private enum Editor: Identifiable {
        case weight(String), goal
        var id: String {
            switch self {
            case .weight(let day): return day
            case .goal: return "goal"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            weightCard
            goalCard(result)
            if !store.weights.isEmpty { history }
        }
        .sheet(item: $editor) { item in
            NavigationStack {
                switch item {
                case .weight(let day): WeightEditor(day: day, weight: store.localWeights[day])
                case .goal: GoalEditor(settings: store.settings)
                }
            }
            .tint(Theme.accent)
            .environment(\.locale, russian)
        }
    }

    private var weightCard: some View {
        let goalWeight = store.settings.goalWeight.flatMap { Coach.weightRange.contains($0) ? $0 : nil }
        let history = WeightHistory(weights: store.weights, through: today)
        return VStack(alignment: .leading, spacing: 13) {
            Text("Динамика веса").font(.title3.bold())
            if let last = result.points.last {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Замер за \(shortDate(last.day))").font(.subheadline).foregroundStyle(Theme.muted)
                        Text("\(kg(last.kg)) кг").font(.system(.largeTitle, design: .rounded, weight: .bold))
                        if let source = store.healthWeightSource(last.day) {
                            Label(source, systemImage: "heart.fill")
                                .font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("Среднее за 7 дней").font(.caption).foregroundStyle(Theme.muted)
                        Text(history.days.last?.average.map { "\(kg($0)) кг" } ?? "—")
                            .font(.headline).foregroundStyle(Theme.accent)
                            .accessibilityIdentifier("weight.average")
                    }
                }
            } else {
                Text("За последние четыре недели нет измерений.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
            if history.days.contains(where: { $0.average != nil }) || goalWeight != nil {
                WeightGraph(history: history, goalWeight: goalWeight, today: Day.date(today))
            }
            Button { editor = .weight(today) } label: {
                Label("Записать вес", systemImage: "plus")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 28)
            }
            .ritmActionStyle(prominent: true).controlSize(.large)
            .accessibilityIdentifier("weight.add")
        }.panel()
    }

    private func goalCard(_ result: CoachResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Цель на день", systemImage: "scope").font(.headline)
                Spacer()
                Button("Настроить") { editor = .goal }
                    .font(.subheadline.weight(.semibold))
                    .ritmActionStyle()
                    .accessibilityIdentifier("goal.edit")
            }
            if let value = result.target {
                Text("\(String(value)) ккал")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .accessibilityIdentifier("goal.target")
            }
            Text(goalDescription(result)).font(.subheadline.weight(.medium))
            if let mean = result.averageIntake, let expenditure = result.expenditure {
                Divider()
                metric("Среднее потребление", "\(Int(mean.rounded())) ккал")
                metric("Оценка расхода", "\(Int(expenditure.rounded())) ккал")
                metric("Полных дней", "\(result.intakeDays) из \(result.totalDays)")
            }
            if !result.explanation.isEmpty {
                Text(result.explanation).font(.subheadline).foregroundStyle(Theme.muted)
            }
            if result.capped {
                Text("Поправка ограничена 15% от расхода. Темп может быть ниже выбранного.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
            Divider()
            DisclosureGroup("Как считается цель") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Запишите вес минимум 6 раз за 2–4 недели. Между первым и последним замером нужно хотя бы 14 дней. Перерыв между замерами — до недели, а последний нужен за последние 7 дней.")
                    Text("Отметьте полными хотя бы 80% дней от первого взвешивания до утра последнего. При пропусках используем среднее по полным дням.")
                    Text("Расход равен среднему потреблению минус изменение веса в кг за сутки × 7700. Для расчёта цели используем устойчивый тренд за 2–4 недели; на графике показано скользящее среднее за 7 дней. При снижении веса вычитаем из расхода калории под выбранный темп, при наборе — прибавляем.")
                    Text("Вода, состав тела и погрешности дневника влияют на результат. Коэффициент 7700 приблизительный. Цель пересчитывается при изменении данных.")
                }
                .font(.footnote).foregroundStyle(Theme.muted).padding(.top, 10)
            }
            .font(.subheadline.weight(.semibold)).tint(Theme.accent)
            Text(coachCaution).font(.caption).foregroundStyle(Theme.muted)
        }
        .panel()
    }

    private func goalDescription(_ result: CoachResult) -> String {
        let settings = store.settings
        if result.goalReached { return "Целевой вес достигнут · поддержание" }
        if settings.goal == .maintain { return "Поддержание веса" }
        let end = settings.goalWeight.map { " до \(kg($0)) кг" } ?? ""
        return "\(settings.goal == .lose ? "Снижение" : "Набор")\(end) · \(kg(settings.rate)) кг/нед."
    }

    private func metric(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(Theme.muted)
            Spacer()
            Text(value).bold()
        }
        .font(.subheadline)
    }

    private var history: some View {
        let weights = store.weights
        return LazyVStack(alignment: .leading, spacing: 0) {
            Text("Все измерения").font(.headline).padding(.bottom, 8)
            ForEach(weights.keys.sorted(by: >), id: \.self) { day in
                if let weight = weights[day] {
                    if let source = store.healthWeightSource(day) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(Day.date(day).formatted(.dateTime.day().month().year().locale(russian)))
                                Label(source, systemImage: "heart.fill").font(.caption).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Text("\(kg(weight)) кг").bold().monospacedDigit()
                        }.font(.subheadline).frame(minHeight: 50)
                    } else {
                      Button { editor = .weight(day) } label: {
                        HStack {
                            Text(Day.date(day).formatted(.dateTime.day().month().year().locale(russian)))
                            Spacer()
                            Text("\(kg(weight)) кг").bold().monospacedDigit()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted)
                        }
                        .font(.subheadline).foregroundStyle(Theme.ink).frame(minHeight: 46)
                        .contentShape(Rectangle())
                    }
                    }
                    Divider()
                }
            }
        }
        .panel()
    }
}

private struct WeightGraph: View {
    let history: WeightHistory
    let goalWeight: Double?
    let today: Date

    private var isolatedAverages: [WeightHistory.DayValue] {
        let linked = Set(history.segments.flatMap { [$0.start.day, $0.end.day] })
        return history.days.filter { $0.average != nil && !linked.contains($0.day) }
    }

    var body: some View {
        let weights = history.days.flatMap { [$0.weight, $0.average].compactMap { $0 } } + [goalWeight].compactMap { $0 }
        let lower = (weights.min() ?? 0) - 0.3
        let upper = (weights.max() ?? 0) + 0.3
        let end = today
        let start = history.days.first.map { Day.date($0.day) } ?? Day.calendar.date(byAdding: .day, value: -28, to: end)!
        Chart {
            if let goalWeight {
                RuleMark(y: .value("Целевой вес", goalWeight))
                    .foregroundStyle(Theme.muted)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [8, 5]))
                    .accessibilityLabel("Целевой вес")
                    .accessibilityValue("\(kg(goalWeight)) кг")
            }
            ForEach(history.segments) { segment in
                ForEach([segment.start, segment.end]) { point in
                    if let average = point.average {
                        LineMark(x: .value("Дата", Day.date(point.day)),
                                 y: .value("Среднее за 7 дней", average),
                                 series: .value("Отрезок", segment.id))
                            .interpolationMethod(.linear)
                            .foregroundStyle(Theme.accent)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .butt,
                                                   dash: segment.isDashed ? [3, 3] : []))
                            .accessibilityLabel(shortDate(point.day) + (point.weight == nil ? ", без взвешивания" : ""))
                            .accessibilityValue("Среднее за 7 дней: \(kg(average)) кг")
                    }
                }
            }
            ForEach(isolatedAverages) { point in
                if let average = point.average {
                    PointMark(x: .value("Дата", Day.date(point.day)), y: .value("Среднее за 7 дней", average))
                        .symbol(.diamond).symbolSize(35)
                        .foregroundStyle(Theme.accent)
                        .accessibilityLabel("Среднее за 7 дней, " + shortDate(point.day))
                        .accessibilityValue("\(kg(average)) кг")
                }
            }
            ForEach(history.days) { point in
                if let weight = point.weight {
                    PointMark(x: .value("Дата", Day.date(point.day)), y: .value("Вес", weight))
                        .symbolSize(25)
                        .foregroundStyle(Theme.muted.opacity(0.65))
                        .accessibilityLabel("Взвешивание, " + shortDate(point.day))
                        .accessibilityValue("\(kg(weight)) кг")
                }
            }
        }
        .chartYScale(domain: lower...upper)
        .chartXScale(domain: start...end, range: .plotDimension(padding: 5))
        .chartXAxis {
            AxisMarks(values: [start, end]) { value in
                if let date = value.as(Date.self) {
                    AxisValueLabel { Text(shortDate(Day.key(date))) }
                }
            }
        }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
        .chartLegend(.hidden)
        .frame(height: 160)
        .accessibilityLabel("Динамика веса: скользящее среднее за 7 дней и взвешивания")
        .accessibilityIdentifier("weight.chart")
        HStack(spacing: 14) {
            HStack(spacing: 5) {
                Circle().fill(Theme.muted.opacity(0.65)).frame(width: 6, height: 6)
                Text("Взвешивания")
            }
            HStack(spacing: 5) {
                Rectangle().fill(Theme.accent).frame(width: 18, height: 2)
                Text("Среднее за 7 дней")
            }
        }.font(.caption).foregroundStyle(Theme.muted)
        Text("Пунктир на линии среднего — дни без взвешивания. Учитываются только замеры за последние 7 дней.")
            .font(.caption).foregroundStyle(Theme.muted)
            .accessibilityIdentifier("weight.chart.legend")
        if let goalWeight {
            Text("Целевой вес \(kg(goalWeight)) кг")
                .font(.caption).foregroundStyle(Theme.muted)
                .accessibilityIdentifier("weight.chart.target")
        }
    }
}

private struct WeightEditor: View {
    @EnvironmentObject private var store: Diary
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var text: String
    @State private var confirmDeletion = false
    @FocusState private var editing: Bool
    private var key: String { Day.key(date) }

    init(day: String, weight: Double?) {
        _date = State(initialValue: min(Date(), Day.date(day)))
        _text = State(initialValue: weight.map(kg) ?? "")
    }

    var body: some View {
        Form {
            Section {
                DatePicker("Дата", selection: $date, in: ...Date(), displayedComponents: .date)
                    .onChange(of: key) { old, new in
                        if let existing = store.localWeights[new] { text = kg(existing) }
                        else if store.localWeights[old] != nil { text = "" }
                    }
                LabeledContent("Вес, кг") {
                    TextField("0,0", text: $text)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing).focused($editing)
                        .accessibilityIdentifier("weight.value")
                }
            } footer: {
                if !text.isEmpty && parseWeight(text) == nil {
                    Text("Введите вес от 35 до 350 кг.")
                } else if store.localWeights[key] != nil {
                    Text("За этот день уже есть измерение. При сохранении оно обновится.")
                } else if let source = store.healthWeightSource(key) {
                    Text("Вес получен из \(source). Введите вес, чтобы добавить своё измерение за этот день.")
                } else {
                    Text("Старайтесь взвешиваться примерно в одно время, например утром до завтрака.")
                }
            }
            if store.localWeights[key] != nil {
                Button("Удалить измерение", role: .destructive) { confirmDeletion = true }
                    .confirmationDialog("Удалить вес за \(shortDate(key))?", isPresented: $confirmDeletion,
                                        titleVisibility: .visible) {
                        Button("Удалить", role: .destructive) {
                            store.setWeight(nil, day: key)
                            dismiss()
                        }
                    }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle("Вес")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить") {
                    guard let weight = parseWeight(text) else { return }
                    store.setWeight(weight, day: key)
                    dismiss()
                }
                .disabled(parseWeight(text) == nil)
                .accessibilityIdentifier("weight.save")
            }
        }
        .onAppear { editing = true }
    }
}

private struct GoalEditor: View {
    @EnvironmentObject private var store: Diary
    @Environment(\.dismiss) private var dismiss
    @State private var goal: CoachGoal
    @State private var rate: Double
    @State private var baseline: String
    @State private var weight: String

    init(settings: CoachSettings) {
        _goal = State(initialValue: settings.goal)
        _rate = State(initialValue: settings.rate)
        _baseline = State(initialValue: settings.baseline.map(String.init) ?? "")
        _weight = State(initialValue: settings.goalWeight.map(kg) ?? "")
    }

    private var validBaseline: Bool { baseline.isEmpty || Coach.energyRange.contains(Int(baseline) ?? 0) }
    private var validWeight: Bool { goal == .maintain || weight.isEmpty || parseWeight(weight) != nil }

    var body: some View {
        Form {
            Section {
                Picker("Цель", selection: $goal) {
                    ForEach(CoachGoal.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                if goal != .maintain {
                    Picker("Темп", selection: $rate) {
                        ForEach([0.1, 0.2, 0.3, 0.4], id: \.self) { Text("\(kg($0)) кг/нед.").tag($0) }
                    }
                    LabeledContent("Целевой вес, кг") {
                        TextField("По желанию", text: $weight)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("goal.weight")
                    }
                }
            } header: {
                Text("Вес")
            } footer: {
                if !validWeight {
                    Text("Введите вес от 35 до 350 кг или оставьте поле пустым.")
                } else if goal != .maintain {
                    Text("Когда тренд достигнет выбранного веса, цель будет рассчитана для поддержания. Пока тренда нет, используем медиану взвешиваний за неделю.")
                }
            }

            Section {
                LabeledContent("Ккал в день") {
                    TextField("По желанию", text: $baseline)
                        .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("goal.baseline")
                }
            } header: {
                Text("Стартовая калорийность")
            } footer: {
                Text(validBaseline
                     ? "Если знаете, сколько калорий вам нужно для поддержания веса, укажите это число. Учтём выбранный темп. Когда данных хватит, перейдём к оценке по дневнику."
                     : "Введите целое число от 1500 до 5000 или оставьте поле пустым.")
            }
            Section {
                Text(coachCaution).font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle("Моя цель")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить") {
                    store.setSettings(CoachSettings(goal: goal, rate: rate, baseline: Int(baseline),
                                                    goalWeight: goal == .maintain ? nil : parseWeight(weight)))
                    dismiss()
                }
                .disabled(!validWeight || !validBaseline)
                .accessibilityIdentifier("goal.save")
            }
        }
    }
}
