import SwiftUI
import Charts

private let progressLocale = Locale(identifier: "en_GB")
private let progressLocaleWeekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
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
    @State private var range = WeightHistory.Range.month
    let day: String
    let today: String
    let onEdit: () -> Void

    var body: some View {
        let goalWeight = day == today ? store.settings.goalWeight.flatMap { Coach.weightRange.contains($0) ? $0 : nil } : nil
        let history = WeightHistory(weights: store.weights, through: day, range: range)
        return VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Weight history").font(.title3.bold())
                Spacer()
                if day != today || store.weights[day] != nil {
                    Button(store.localWeights[day] == nil ? "Log weight" : "Edit weight", action: onEdit)
                        .font(.subheadline.weight(.semibold)).ritmActionStyle()
                        .accessibilityIdentifier("weight.add")
                }
            }
            if let last = history.days.last(where: { $0.weight != nil }), let value = last.weight {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Weighed on \(shortDate(last.day))").font(.subheadline).foregroundStyle(Theme.muted)
                        Text("\(kg(value)) kg").font(.system(.largeTitle, design: .rounded, weight: .bold))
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
                Text("No weigh-ins in this period.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
            if let change = history.weeklyDifference {
                let value = abs(change) < 0.005 ? "Unchanged" : (change > 0 ? "+" : "−") + kg(abs(change)) + " kg"
                Text(value + " vs previous 7-day average")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("weight.change")
            }
            if !store.weights.isEmpty {
                Picker("Weight history range", selection: $range) {
                    Text("4 weeks").tag(WeightHistory.Range.month)
                    Text("90 days").tag(WeightHistory.Range.quarter)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("weight.range")
            }
            if history.days.contains(where: { $0.average != nil }) || goalWeight != nil {
                WeightGraph(history: history, goalWeight: goalWeight, end: Day.date(day), isToday: day == today)
            }
        }.panel()
    }

}

private struct WeightGraph: View {
    let history: WeightHistory
    let goalWeight: Double?
    let end: Date
    let isToday: Bool

    private var isolatedAverages: [WeightHistory.DayValue] {
        let linked = Set(history.segments.flatMap { [$0.start.day, $0.end.day] })
        return history.days.filter { $0.average != nil && !linked.contains($0.day) }
    }

    var body: some View {
        let weights = history.days.flatMap { [$0.weight, $0.average].compactMap { $0 } } + [goalWeight].compactMap { $0 }
        let lower = (weights.min() ?? 0) - 0.3
        let upper = (weights.max() ?? 0) + 0.3
        let marker = isToday ? "Today" : shortDate(Day.key(end))
        let start = history.days.first.map { Day.date($0.day) } ?? Day.calendar.date(byAdding: .day, value: -28, to: end)!
        Chart {
            RuleMark(x: .value("Selected day", end))
                .foregroundStyle(Theme.accent.opacity(0.3))
                .lineStyle(StrokeStyle(lineWidth: 1.5))
                .annotation(position: .top, alignment: .trailing) {
                    Text(marker)
                        .font(.caption2.bold()).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Theme.lime, in: Capsule())
                }
                .accessibilityLabel(marker)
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
                        .symbolSize(point.day == Day.key(end) ? 45 : 25)
                        .foregroundStyle(point.day == Day.key(end) ? Theme.accent : Theme.muted.opacity(0.65))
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
        .accessibilityLabel("Weight history: 7-day moving average and weigh-ins. The vertical line marks " + (isToday ? "today, " : "") + shortDate(Day.key(end)))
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
        Text("Dashes mark days without a weigh-in.")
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
    @State private var saveError: String?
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
                            save(nil)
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
                    save(weight)
                }
                .disabled(parseWeight(text) == nil)
                .accessibilityIdentifier("weight.save")
            }
        }
        .onAppear { editing = true }
        .safeAreaInset(edge: .bottom) {
            if let saveError {
                Text(saveError).font(.footnote).foregroundStyle(.red)
                    .frame(maxWidth: .infinity).padding().background(.regularMaterial)
            }
        }
        .sheet(isPresented: $showingDate) {
            JournalCalendarPicker(date: $date, today: Day.calendar.startOfDay(for: Date()),
                                  identifier: "weight.date", onClose: { showingDate = false })
        }
    }

    private func save(_ value: Double?) {
        store.setWeight(value, day: key)
        if let message = store.error {
            saveError = message
            store.error = nil
        } else {
            dismiss()
        }
    }
}

struct GoalEditor: View {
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
    @State private var reviewWeekday: Int
    @State private var selectedSplit: MacroSuggestion?
    @State private var saveError: String?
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
        _reviewWeekday = State(initialValue: settings.reviewWeekday ?? Day.calendar.component(.weekday, from: Date()))
    }

    private var validMacros: Bool { [protein, fat, carbs, fiber].allSatisfy(MacroTargets.isValid) }
    private var macroTargets: MacroTargets? {
        let targets = MacroTargets(protein: MacroTargets.parse(protein), fat: MacroTargets.parse(fat),
                                   carbs: MacroTargets.parse(carbs), fiber: MacroTargets.parse(fiber))
        return targets.isEmpty ? nil : targets
    }

    private var draftSettings: CoachSettings {
        var settings = store.settings
        settings.goal = goal
        settings.rate = rate
        settings.baseline = Int(baseline)
        settings.goalWeight = goal == .maintain ? nil : parseWeight(weight)
        settings.macroTargets = macroTargets
        settings.reviewWeekday = reviewWeekday
        return settings
    }

    private var split: MacroSuggestion? {
        let day = Day.key(.now)
        return MacroSuggestion(calories: store.goalCalories(for: draftSettings, today: day),
                               kg: ProteinBasis.referenceKg(weights: store.weights, today: day))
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
                    Text("A goal weight requires a weigh-in from the past week. With enough records, your review suggests maintenance when you reach your goal.")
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
                     ? "We use this starting value until your diary supports an estimate. Changing your goal can update today’s calorie target. To set an exact target, open Weekly review."
                     : "Enter a whole number between 1,500 and 5,000 or leave it blank.")
            }
            Section {
                if validWeight && validBaseline {
                    MacroSuggestionRow(suggestion: split, prefix: "goal") { value in
                        editingField = nil
                        selectedSplit = value
                        protein = PortionUnit.format(value.protein)
                        if let f = value.fat, let c = value.carbs {
                            fat = PortionUnit.format(f)
                            carbs = PortionUnit.format(c)
                        }
                    }
                }
                macroField("Protein, g", text: $protein, field: .protein)
                if let basis = selectedSplit == nil ? store.targets(on: Day.key(.now))?.proteinBasis : selectedSplit?.basis,
                   basis.grams == macroTargets?.protein {
                    Text("Protein uses \(PortionUnit.format(basis.rate)) g/kg. Saving a different gram value turns off g/kg. To change the rate, open Weekly review.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("goal.protein.basis")
                }
                macroField("Fat, g", text: $fat, field: .fat)
                macroField("Carbs, g", text: $carbs, field: .carbs)
                macroField("Fibre, g", text: $fiber, field: .fiber)
            } header: {
                Text("Daily macro targets")
            } footer: {
                if validMacros {
                    Text("Leave a field blank to remove that target. You can set protein in g/kg in Weekly review.")
                } else {
                    Text("Enter a number from 0 to 1,000 g for each target, or leave the field blank.")
                        .foregroundStyle(.red)
                }
            }
            Section {
                Picker("Review day", selection: $reviewWeekday) {
                    ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { weekday in
                        Text(progressLocaleWeekdays[weekday - 1]).tag(weekday)
                    }
                }
                .accessibilityIdentifier("goal.reviewWeekday")
            } header: {
                Text("Weekly check-in")
            } footer: {
                Text("Review your calories and macros once a week. Your accepted targets stay the same between reviews, unless you edit your goal or apply an early review.")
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
        .safeAreaInset(edge: .bottom) {
            if let saveError {
                Text(saveError).font(.footnote).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(.regularMaterial)
                    .accessibilityIdentifier("goal.error")
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    let suggestion = selectedSplit.flatMap { $0.protein == macroTargets?.protein ? $0 : nil }
                    if store.setSettings(draftSettings, suggestion: suggestion) {
                        dismiss()
                    } else {
                        saveError = store.error ?? "Your goal could not be saved. Please try again."
                    }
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
