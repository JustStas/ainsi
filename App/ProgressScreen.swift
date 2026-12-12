import SwiftUI
import Charts

private let progressLocale = Locale(identifier: "en_GB")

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
    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var store: Diary
    @State private var range = WeightHistory.Range.month
    let day: String
    let today: String
    let onEdit: () -> Void

    var body: some View {
        let goalWeight = day == today ? store.settings.goalWeight.flatMap { Coach.weightRange.contains($0) ? $0 : nil } : nil
        let history = WeightHistory(weights: store.weights, through: day, range: range)
        return VStack(alignment: .leading, spacing: 13) {
            CardPair(alignment: .center) {
                Text("Weight history").font(.title3.bold())
            } trailing: {
                if day != today || store.weights[day] != nil {
                    Button(store.isHealthWeight(day) ? "View weight" : (store.localWeights[day] == nil ? "Log weight" : "Edit weight"), action: onEdit)
                        .font(.subheadline.weight(.semibold)).ainsiActionStyle().frame(minHeight: 44)
                        .accessibilityIdentifier("weight.add")
                }
            }
            if let last = history.days.last(where: { $0.weight != nil }), let value = last.weight {
                let weighed = Text("Weighed on \(shortDate(last.day))")
                    .font(.subheadline).foregroundStyle(theme.muted)
                let current = Text("\(kg(value)) kg")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                let caption = Text(history.days.last?.averageTitle ?? "7-day average").font(.subheadline).foregroundStyle(theme.muted)
                let average = Text(history.days.last?.average.map { "\(kg($0)) kg" } ?? "—")
                    .font(.headline.monospacedDigit()).foregroundStyle(theme.accent)
                    .accessibilityIdentifier("weight.average")
                ViewThatFits(in: .horizontal) {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                        GridRow(alignment: .firstTextBaseline) {
                            weighed.fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                            caption.fixedSize().gridColumnAlignment(.trailing)
                        }
                        GridRow(alignment: .firstTextBaseline) {
                            current.fixedSize()
                            average.fixedSize()
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        weighed
                        current.minimumScaleFactor(0.65).fixedSize(horizontal: false, vertical: true)
                        caption.padding(.top, 4)
                        average
                    }
                }
                if let source = store.healthWeightSource(last.day) {
                    Label(source, systemImage: "heart.fill")
                        .font(.caption).foregroundStyle(theme.muted)
                }
            } else {
                Text("No weigh-ins in this period.")
                    .font(.subheadline).foregroundStyle(theme.muted)
            }
            if let change = history.weeklyDifference {
                let value = abs(change) < 0.005 ? "Unchanged" : (change > 0 ? "+" : "−") + kg(abs(change)) + " kg"
                let previous = history.days.dropLast(7).last?.measurementCount == 1
                    ? " vs one weigh-in last week" : " vs previous 7-day average"
                Text(value + previous)
                    .font(.subheadline).foregroundStyle(theme.muted)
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
    @Environment(\.ainsiTheme) private var theme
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
                .foregroundStyle(theme.accent.opacity(0.3))
                .lineStyle(StrokeStyle(lineWidth: 1.5))
                .annotation(position: .top, alignment: .trailing,
                            overflowResolution: .init(x: .fit(to: .chart))) {
                    Text(marker)
                        .font(.caption2.bold()).foregroundStyle(theme.hero)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(theme.lime, in: Capsule())
                }
                .accessibilityLabel(marker)
            if let goalWeight {
                RuleMark(y: .value("Goal weight", goalWeight))
                    .foregroundStyle(theme.muted)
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
                            .foregroundStyle(theme.accent)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .butt,
                                                   dash: segment.isDashed ? [3, 3] : []))
                            .accessibilityLabel(shortDate(point.day) + (point.weight == nil ? ", no weigh-in" : ""))
                            .accessibilityValue("\(point.averageTitle), \(kg(average)) kg")
                    }
                }
            }
            ForEach(isolatedAverages) { point in
                if let average = point.average {
                    PointMark(x: .value("Date", Day.date(point.day)), y: .value("7-day average", average))
                        .symbol(.diamond).symbolSize(35)
                        .foregroundStyle(theme.accent)
                        .accessibilityLabel(point.averageTitle + ", " + shortDate(point.day))
                        .accessibilityValue("\(kg(average)) kg")
                }
            }
            ForEach(history.days) { point in
                if let weight = point.weight {
                    PointMark(x: .value("Date", Day.date(point.day)), y: .value("Weight", weight))
                        .symbolSize(point.day == Day.key(end) ? 45 : 25)
                        .foregroundStyle(point.day == Day.key(end) ? theme.accent : theme.muted.opacity(0.65))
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
        CardPair(alignment: .center) {
            HStack(spacing: 5) {
                Circle().fill(theme.muted.opacity(0.65)).frame(width: 6, height: 6)
                Text("Weigh-ins")
            }
        } trailing: {
            HStack(spacing: 5) {
                Rectangle().fill(theme.accent).frame(width: 18, height: 2)
                Text("7-day average")
            }
        }.font(.caption).foregroundStyle(theme.muted)
        if let goalWeight {
            Text("Goal weight \(kg(goalWeight)) kg")
                .font(.caption).foregroundStyle(theme.muted)
                .accessibilityIdentifier("weight.chart.target")
        }
    }
}

struct WeightEditor: View {
    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var store: Diary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var date: Date
    @State private var text: String
    @State private var initialWeight: Double?
    @State private var newMeasurement = false
    private var viewingHealth: Bool { store.isHealthWeight(key) && !newMeasurement }
    @State private var confirmDeletion = false
    @State private var showingDate = false
    @State private var saveError: String?
    @FocusState private var editing: Bool
    private var key: String { Day.key(date) }

    init(day: String, weight: Double?) {
        _date = State(initialValue: min(Date(), Day.date(day)))
        _text = State(initialValue: weight.map(kg) ?? "")
        _initialWeight = State(initialValue: weight)
    }

    var body: some View {
        Form {
            Section {
                let dateLayout = typeSize >= .xxLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout())
                dateLayout {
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
                    initialWeight = store.weights[new]
                    newMeasurement = false
                    if let existing = initialWeight { text = kg(existing) }
                    else if store.weights[old] != nil { text = "" }
                }
                if viewingHealth, let value = store.weights[key] {
                    LabeledContent("Weight", value: "\(kg(value)) kg")
                        .accessibilityIdentifier("weight.imported")
                    Button("Log a new weigh-in") {
                        newMeasurement = true
                        initialWeight = value
                        text = ""
                        editing = true
                    }
                    .accessibilityIdentifier("weight.new")
                } else {
                    LabeledContent("Weight, kg") {
                        TextField("0.0", text: $text)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing).focused($editing)
                            .accessibilityIdentifier("weight.value")
                    }
                }
            } footer: {
                if !viewingHealth && !text.isEmpty && parseWeight(text) == nil {
                    Text("Enter a weight between 35 and 350 kg.")
                } else if let source = store.healthWeightSource(key) {
                    Text("Current weight from \(source). A new weigh-in takes priority in Ainsi.")
                } else if store.localWeights[key] != nil {
                    Text("Saving replaces this weigh-in.")
                }
            }
            if store.localWeights[key] != nil && !store.isHealthWeight(key) {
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
        .background(theme.bg)
        .navigationTitle("Weight")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard let weight = parseWeight(text) else { return }
                    save(weight)
                }
                .disabled(viewingHealth || parseWeight(text) == nil || parseWeight(text) == initialWeight)
                .accessibilityIdentifier("weight.save")
            }
        }
        .onAppear { editing = !viewingHealth }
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
        guard initialWeight == store.weights[key] else {
            initialWeight = store.weights[key]
            saveError = "This weigh-in changed. Review the latest value before saving."
            text = initialWeight.map(kg) ?? ""
            newMeasurement = false
            return
        }
        store.setWeight(value, day: key, explicitlyReplacing: newMeasurement)
        if let message = store.error {
            saveError = message
            store.error = nil
        } else {
            dismiss()
        }
    }
}
