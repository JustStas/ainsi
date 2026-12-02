import SwiftUI
import Charts

private let progressLocale = Locale(identifier: "en_GB")
private let coachCaution = "Estimates are for adults. If you are pregnant, breastfeeding, underweight or have an eating disorder, discuss your nutrition with a clinician."

private func kg(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(1...2)).locale(progressLocale))
}

private func shortDate(_ day: String) -> String {
    Day.date(day).formatted(.dateTime.day().month(.abbreviated).locale(progressLocale))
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
        }
        .sheet(item: $editor) { item in
            NavigationStack {
                switch item {
                case .weight(let day): WeightEditor(day: day, weight: store.localWeights[day])
                case .goal: GoalEditor(settings: store.settings)
                }
            }
            .tint(Theme.accent)
            .environment(\.locale, progressLocale)
        }
    }

    private var weightCard: some View {
        let goalWeight = store.settings.goalWeight.flatMap { Coach.weightRange.contains($0) ? $0 : nil }
        let history = WeightHistory(weights: store.weights, through: today)
        return VStack(alignment: .leading, spacing: 13) {
            Text("Weight history").font(.title3.bold())
            if let last = result.points.last {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Weighed on \(shortDate(last.day))").font(.subheadline).foregroundStyle(Theme.muted)
                        Text("\(kg(last.kg)) kg").font(.system(.largeTitle, design: .rounded, weight: .bold))
                        if let source = store.healthWeightSource(last.day) {
                            Label(source, systemImage: "heart.fill")
                                .font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("7-day average").font(.caption).foregroundStyle(Theme.muted)
                        Text(history.days.last?.average.map { "\(kg($0)) kg" } ?? "—")
                            .font(.headline).foregroundStyle(Theme.accent)
                            .accessibilityIdentifier("weight.average")
                    }
                }
            } else {
                Text("No weigh-ins in the past four weeks.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
            if history.days.contains(where: { $0.average != nil }) || goalWeight != nil {
                WeightGraph(history: history, goalWeight: goalWeight, today: Day.date(today))
            }
            Button { editor = .weight(today) } label: {
                Label("Log weight", systemImage: "plus")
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
                Label("Daily target", systemImage: "scope").font(.headline)
                Spacer()
                Button("Edit") { editor = .goal }
                    .font(.subheadline.weight(.semibold))
                    .ritmActionStyle()
                    .accessibilityIdentifier("goal.edit")
            }
            if let value = result.target {
                Text("\(String(value)) kcal")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .accessibilityIdentifier("goal.target")
            }
            Text(goalDescription(result)).font(.subheadline.weight(.medium))
            if let targets = store.settings.macroTargets, !targets.isEmpty {
                Divider()
                Text("Daily macro targets").font(.subheadline.weight(.semibold))
                macroTarget("Protein", value: targets.protein, identifier: "protein")
                macroTarget("Fat", value: targets.fat, identifier: "fat")
                macroTarget("Carbs", value: targets.carbs, identifier: "carbs")
                macroTarget("Fibre", value: targets.fiber, identifier: "fiber")
            }
            if let mean = result.averageIntake, let expenditure = result.expenditure {
                Divider()
                metric("Average intake", "\(Int(mean.rounded())) kcal")
                metric("Estimated expenditure", "\(Int(expenditure.rounded())) kcal")
            }
            if !result.explanation.isEmpty {
                Text(result.explanation).font(.subheadline).foregroundStyle(Theme.muted)
            }
            if result.capped {
                Text("The adjustment is limited to 15% of expenditure. Your pace may be slower than selected.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
            Divider()
            DisclosureGroup("How your target is calculated") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Log at least 6 weigh-ins across 2–4 weeks, spanning at least 14 days. Keep gaps within a week and include a weigh-in from the past 7 days.")
                    Text("Log food on at least 80% of days from the first weigh-in to the morning of the last. Days marked Incomplete or Not logged are excluded. Fasting counts as zero intake.")
                    Text("Expenditure is average daily intake minus daily weight change in kg × 7,700. The target uses a robust trend over 2–4 weeks; the chart shows a 7-day moving average. Your selected pace adjusts the target down for weight loss or up for weight gain.")
                    Text("Water, body composition and logging accuracy affect the estimate. The 7,700 factor is approximate. The target updates when your data changes.")
                }
                .font(.footnote).foregroundStyle(Theme.muted).padding(.top, 10)
            }
            .font(.subheadline.weight(.semibold)).tint(Theme.accent)
            Text(coachCaution).font(.caption).foregroundStyle(Theme.muted)
        }
        .panel()
    }

    @ViewBuilder
    private func macroTarget(_ label: String, value: Double?, identifier: String) -> some View {
        if let value {
            metric(label, PortionUnit.format(value) + " g")
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("goal.target.\(identifier)")
        }
    }

    private func goalDescription(_ result: CoachResult) -> String {
        let settings = store.settings
        if result.goalReached { return "Goal weight reached · maintenance" }
        if settings.goal == .maintain { return "Weight maintenance" }
        let end = settings.goalWeight.map { " to \(kg($0)) kg" } ?? ""
        return "\(settings.goal == .lose ? "Weight loss" : "Weight gain")\(end) · \(kg(settings.rate)) kg/week"
    }

    private func metric(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(Theme.muted)
            Spacer()
            Text(value).bold()
        }
        .font(.subheadline)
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
            RuleMark(x: .value("Today", today))
                .foregroundStyle(Theme.accent.opacity(0.3))
                .lineStyle(StrokeStyle(lineWidth: 1.5))
                .annotation(position: .top, alignment: .trailing) {
                    Text("Today")
                        .font(.caption2.bold()).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Theme.lime, in: Capsule())
                }
                .accessibilityLabel("Today, " + shortDate(Day.key(today)))
            if let goalWeight {
                RuleMark(y: .value("Goal weight", goalWeight))
                    .foregroundStyle(Theme.muted)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [8, 5]))
                    .accessibilityLabel("Goal weight")
                    .accessibilityValue("\(kg(goalWeight)) kg")
            }
            ForEach(history.segments) { segment in
                ForEach([segment.start, segment.end]) { point in
                    if let average = point.average {
                        LineMark(x: .value("Date", Day.date(point.day)),
                                 y: .value("7-day average", average),
                                 series: .value("Segment", segment.id))
                            .interpolationMethod(.linear)
                            .foregroundStyle(Theme.accent)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .butt,
                                                   dash: segment.isDashed ? [3, 3] : []))
                            .accessibilityLabel(shortDate(point.day) + (point.weight == nil ? ", no weigh-in" : ""))
                            .accessibilityValue("7-day average: \(kg(average)) kg")
                    }
                }
            }
            ForEach(isolatedAverages) { point in
                if let average = point.average {
                    PointMark(x: .value("Date", Day.date(point.day)), y: .value("7-day average", average))
                        .symbol(.diamond).symbolSize(35)
                        .foregroundStyle(Theme.accent)
                        .accessibilityLabel("7-day average, " + shortDate(point.day))
                        .accessibilityValue("\(kg(average)) kg")
                }
            }
            ForEach(history.days) { point in
                if let weight = point.weight {
                    PointMark(x: .value("Date", Day.date(point.day)), y: .value("Weight", weight))
                        .symbolSize(point.day == Day.key(today) ? 45 : 25)
                        .foregroundStyle(point.day == Day.key(today) ? Theme.accent : Theme.muted.opacity(0.65))
                        .accessibilityLabel("Weigh-in, " + shortDate(point.day))
                        .accessibilityValue("\(kg(weight)) kg")
                }
            }
        }
        .chartYScale(domain: lower...upper)
        .chartXScale(domain: start...end, range: .plotDimension(padding: 14))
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
        .padding(.top, 16)
        .accessibilityLabel("Weight history: 7-day moving average and weigh-ins. The vertical line marks today, " + shortDate(Day.key(today)))
        .accessibilityIdentifier("weight.chart")
        HStack(spacing: 14) {
            HStack(spacing: 5) {
                Circle().fill(Theme.muted.opacity(0.65)).frame(width: 6, height: 6)
                Text("Weigh-ins")
            }
            HStack(spacing: 5) {
                Rectangle().fill(Theme.accent).frame(width: 18, height: 2)
                Text("7-day average")
            }
        }.font(.caption).foregroundStyle(Theme.muted)
        Text("Dashes on the average line mark days without a weigh-in. Each average uses weigh-ins from that day and the previous 6 days.")
            .font(.caption).foregroundStyle(Theme.muted)
            .accessibilityIdentifier("weight.chart.legend")
        if let goalWeight {
            Text("Goal weight \(kg(goalWeight)) kg")
                .font(.caption).foregroundStyle(Theme.muted)
                .accessibilityIdentifier("weight.chart.target")
        }
    }
}

struct WeightEditor: View {
    @EnvironmentObject private var store: Diary
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var text: String
    @State private var confirmDeletion = false
    @State private var showingDate = false
    @FocusState private var editing: Bool
    private var key: String { Day.key(date) }

    init(day: String, weight: Double?) {
        _date = State(initialValue: min(Date(), Day.date(day)))
        _text = State(initialValue: weight.map(kg) ?? "")
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    Button {
                        editing = false
                        showingDate = true
                    } label: {
                        LabeledContent("Date", value: date.formatted(.dateTime.day().month(.abbreviated).year().locale(progressLocale)))
                    }
                    .buttonStyle(.borderless)
                    .accessibilityValue(key)
                    .accessibilityIdentifier("weight.date")
                    Button("Today") {
                        editing = false
                        date = Day.calendar.startOfDay(for: Date())
                    }
                    .buttonStyle(.borderless)
                    .disabled(Day.calendar.isDateInToday(date))
                    .accessibilityIdentifier("weight.date.returnToday")
                }
                    .onChange(of: key) { old, new in
                        if let existing = store.localWeights[new] { text = kg(existing) }
                        else if store.localWeights[old] != nil { text = "" }
                    }
                LabeledContent("Weight, kg") {
                    TextField("0.0", text: $text)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing).focused($editing)
                        .accessibilityIdentifier("weight.value")
                }
            } footer: {
                if !text.isEmpty && parseWeight(text) == nil {
                    Text("Enter a weight between 35 and 350 kg.")
                } else if store.localWeights[key] != nil {
                    Text("This date already has a weigh-in. Saving will update it.")
                } else if let source = store.healthWeightSource(key) {
                    Text("Weight from \(source). Enter a weight to add your own measurement for this date.")
                } else {
                    Text("Try weighing yourself at a consistent time, such as before breakfast.")
                }
            }
            if store.localWeights[key] != nil {
                Button("Delete weigh-in", role: .destructive) { confirmDeletion = true }
                    .confirmationDialog("Delete weigh-in for \(shortDate(key))?", isPresented: $confirmDeletion,
                                        titleVisibility: .visible) {
                        Button("Delete", role: .destructive) {
                            store.setWeight(nil, day: key)
                            dismiss()
                        }
                    }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle("Weight")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard let weight = parseWeight(text) else { return }
                    store.setWeight(weight, day: key)
                    dismiss()
                }
                .disabled(parseWeight(text) == nil)
                .accessibilityIdentifier("weight.save")
            }
        }
        .onAppear { editing = true }
        .sheet(isPresented: $showingDate) {
            JournalCalendarPicker(date: $date, today: Day.calendar.startOfDay(for: Date()),
                                  identifier: "weight.date", onClose: { showingDate = false })
        }
    }
}

private struct GoalEditor: View {
    @EnvironmentObject private var store: Diary
    @Environment(\.dismiss) private var dismiss
    @State private var goal: CoachGoal
    @State private var rate: Double
    @State private var baseline: String
    @State private var weight: String
    @State private var protein: String
    @State private var fat: String
    @State private var carbs: String
    @State private var fiber: String
    @FocusState private var editingField: Field?

    private enum Field: String {
        case weight, baseline, protein, fat, carbs, fiber
    }

    init(settings: CoachSettings) {
        _goal = State(initialValue: settings.goal)
        _rate = State(initialValue: settings.rate)
        _baseline = State(initialValue: settings.baseline.map(String.init) ?? "")
        _weight = State(initialValue: settings.goalWeight.map(kg) ?? "")
        _protein = State(initialValue: PortionUnit.format(settings.macroTargets?.protein))
        _fat = State(initialValue: PortionUnit.format(settings.macroTargets?.fat))
        _carbs = State(initialValue: PortionUnit.format(settings.macroTargets?.carbs))
        _fiber = State(initialValue: PortionUnit.format(settings.macroTargets?.fiber))
    }

    private var validMacros: Bool { [protein, fat, carbs, fiber].allSatisfy(MacroTargets.isValid) }
    private var macroTargets: MacroTargets? {
        let targets = MacroTargets(protein: MacroTargets.parse(protein), fat: MacroTargets.parse(fat),
                                   carbs: MacroTargets.parse(carbs), fiber: MacroTargets.parse(fiber))
        return targets.isEmpty ? nil : targets
    }

    private var validBaseline: Bool { baseline.isEmpty || Coach.energyRange.contains(Int(baseline) ?? 0) }
    private var validWeight: Bool { goal == .maintain || weight.isEmpty || parseWeight(weight) != nil }

    var body: some View {
        Form {
            Section {
                Picker("Goal", selection: $goal) {
                    ForEach(CoachGoal.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                if goal != .maintain {
                    Picker("Pace", selection: $rate) {
                        ForEach([0.1, 0.2, 0.3, 0.4], id: \.self) { Text("\(kg($0)) kg/week").tag($0) }
                    }
                    LabeledContent("Goal weight, kg") {
                        TextField("Optional", text: $weight)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            .focused($editingField, equals: .weight)
                            .accessibilityIdentifier("goal.weight")
                    }
                }
            } header: {
                Text("Weight")
            } footer: {
                if !validWeight {
                    Text("Enter a weight between 35 and 350 kg or leave it blank.")
                } else if goal != .maintain {
                    Text("When your weight trend reaches your goal, the calorie target switches to maintenance. Until a trend is available, we use the median of the past week’s weigh-ins.")
                }
            }

            Section {
                LabeledContent("kcal per day") {
                    TextField("Optional", text: $baseline)
                        .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        .focused($editingField, equals: .baseline)
                        .accessibilityIdentifier("goal.baseline")
                }
            } header: {
                Text("Starting maintenance calories")
            } footer: {
                Text(validBaseline
                     ? "If you know your maintenance calories, enter them here. We adjust for your selected pace and use diary-based estimates once enough data is available."
                     : "Enter a whole number between 1,500 and 5,000 or leave it blank.")
            }
            Section {
                macroField("Protein, g", text: $protein, field: .protein)
                macroField("Fat, g", text: $fat, field: .fat)
                macroField("Carbs, g", text: $carbs, field: .carbs)
                macroField("Fibre, g", text: $fiber, field: .fiber)
            } header: {
                Text("Daily macro targets")
            } footer: {
                if validMacros {
                    Text("Set your daily gram targets independently of your calorie target. Leave a field blank if you do not want a target for that nutrient.")
                } else {
                    Text("Enter a number from 0 to 1,000 g for each target, or leave the field blank.")
                        .foregroundStyle(.red)
                }
            }
            Section {
                Text(coachCaution).font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle("My goal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    var settings = store.settings
                    settings.goal = goal
                    settings.rate = rate
                    settings.baseline = Int(baseline)
                    settings.goalWeight = goal == .maintain ? nil : parseWeight(weight)
                    settings.macroTargets = macroTargets
                    store.setSettings(settings)
                    dismiss()
                }
                .disabled(!validWeight || !validBaseline || !validMacros)
                .accessibilityIdentifier("goal.save")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { editingField = nil }
                    .accessibilityIdentifier("goal.keyboard.done")
            }
        }
    }

    private func macroField(_ label: String, text: Binding<String>, field: Field) -> some View {
        LabeledContent(label) {
            TextField("Optional", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .focused($editingField, equals: field)
                .accessibilityIdentifier("goal.\(field.rawValue)")
        }
    }
}
