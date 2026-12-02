import Foundation
import Charts
import SwiftUI

let journalLocale = Locale(identifier: "ru_RU")

struct DiaryWeek {
    let days: [Date]

    init(containing date: Date) {
        let calendar = Day.calendar
        let selected = calendar.startOfDay(for: date)
        let daysSinceMonday = (calendar.component(.weekday, from: selected) + 5) % 7
        days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0 - daysSinceMonday, to: selected) }
    }

    static func selection(from date: Date, movingBy weeks: Int, through today: Date) -> Date? {
        let calendar = Day.calendar
        let last = calendar.startOfDay(for: today)
        guard let candidate = calendar.date(byAdding: .weekOfYear, value: weeks, to: calendar.startOfDay(for: date)),
              let monday = Self(containing: candidate).days.first, monday <= last else { return nil }
        return min(candidate, last)
    }
}

enum NutrientAmount: Equatable {
    case unknown, partial(Double), complete(Double)

    var value: Double? {
        switch self {
        case .unknown: return nil
        case .partial(let value), .complete(let value): return value
        }
    }

    var isPartial: Bool {
        if case .partial = self { return true }
        return false
    }

    func formatted(unit: String = "", fractionDigits: Int = 0) -> String {
        guard let value else { return "—" }
        let amount = value.formatted(.number.precision(.fractionLength(0...fractionDigits)).locale(journalLocale))
        return (isPartial ? "≥ " : "") + amount + (unit.isEmpty ? "" : " " + unit)
    }
}

struct DayNutrition: Identifiable {
    let date: Date
    let foods: [Food]
    var id: String { Day.key(date) }

    func amount(_ field: KeyPath<Food, Double?>) -> NutrientAmount {
        guard foods.contains(where: { $0[keyPath: field] != nil }) else { return .unknown }
        let total = foods.total(field)
        guard total.value.isFinite else { return .unknown }
        return total.complete ? .complete(total.value) : .partial(total.value)
    }
}

struct NutritionWeek {
    let days: [DayNutrition]
    var recordedDays: Int { days.filter { !$0.foods.isEmpty }.count }

    init(containing date: Date, through today: Date, foodsForDay: (String) -> [Food]) {
        let end = Day.calendar.startOfDay(for: today)
        days = DiaryWeek(containing: date).days.map {
            DayNutrition(date: $0, foods: $0 <= end ? foodsForDay(Day.key($0)) : [])
        }
    }

    func amount(_ field: KeyPath<Food, Double?>) -> (total: NutrientAmount, average: NutrientAmount, coveredDays: Int) {
        let amounts = days.filter { !$0.foods.isEmpty }.map { $0.amount(field) }
        let values = amounts.compactMap(\.value)
        let sum = values.reduce(0, +)
        guard !values.isEmpty, sum.isFinite else { return (.unknown, .unknown, 0) }

        let hasPartial = amounts.contains(where: \.isPartial)
        let mean = sum / Double(values.count)
        let total: NutrientAmount = hasPartial || values.count < amounts.count ? .partial(sum) : .complete(sum)
        return (total, hasPartial ? .partial(mean) : .complete(mean), values.count)
    }
}

struct OverviewScreen: View {
    @EnvironmentObject private var store: Diary
    let today: Date
    let selectedDate: Date
    let onSelectWeek: () -> Void

    var body: some View {
        let todayKey = Day.key(today)
        let selectedKey = Day.key(selectedDate)
        let isToday = selectedKey == todayKey
        let nutrition = DayNutrition(date: selectedDate, foods: store.effectiveFoods(selectedKey))
        let week = NutritionWeek(containing: selectedDate, through: today, foodsForDay: store.effectiveFoods)
        let coach = Coach.result(weights: store.weights, calories: store.dailyCalories,
                                 settings: store.settings, today: todayKey)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DayNutritionCard(nutrition: nutrition, isToday: isToday, target: isToday ? coach.target : nil)
                WeekNutritionCard(week: week, onSelectWeek: onSelectWeek)
                ProgressScreen(result: coach, today: todayKey)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Theme.bg)
        .foregroundStyle(Theme.ink)
    }
}

private struct NutritionMetric: Identifiable {
    let name: String
    let field: KeyPath<Food, Double?>
    let unit: String
    let color: Color
    var id: String { name }
    var fractionDigits: Int { unit == "г" ? 1 : 0 }

    static let energy = Self(name: "Калории", field: \.kcal, unit: "ккал", color: Theme.accent)
    static let macros = [
        Self(name: "Белки", field: \.protein, unit: "г", color: Theme.lime),
        Self(name: "Жиры", field: \.fat, unit: "г", color: .orange),
        Self(name: "Углеводы", field: \.carbs, unit: "г", color: .cyan),
        Self(name: "Клетчатка", field: \.fiber, unit: "г", color: Color(red: 1, green: 0.68, blue: 0.64))
    ]
}

private struct DayNutritionCard: View {
    let nutrition: DayNutrition
    let isToday: Bool
    let target: Int?

    var body: some View {
        let energy = nutrition.amount(\.kcal)
        let date = Date.FormatStyle().day().month(.wide).locale(journalLocale)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(isToday ? "Сегодня" : "Питание за день").font(.headline).foregroundStyle(Theme.lime)
                Spacer()
                Text(nutrition.date.formatted(isToday ? date : date.year()))
                    .font(.subheadline).foregroundStyle(.white.opacity(0.8))
            }
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(energy.formatted()).font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .accessibilityLabel(energy.value == nil ? "Нет данных о калориях" : energy.formatted(unit: "ккал"))
                    .accessibilityIdentifier("overview.today.energy")
                Text("ккал").font(.headline).accessibilityHidden(true)
                Spacer()
                if let target {
                    Text("Цель \(target.formatted(.number.locale(journalLocale)))")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.8))
                }
            }
            Rectangle().fill(.white.opacity(0.2)).frame(height: 1)
            HStack(alignment: .top, spacing: 7) {
                ForEach(NutritionMetric.macros) { metric in
                    VStack(alignment: .leading, spacing: 5) {
                        Capsule().fill(metric.color).frame(width: 16, height: 3)
                        Text(metric.name).font(.caption2).foregroundStyle(.white.opacity(0.85))
                        Text(nutrition.amount(metric.field).formatted(unit: metric.unit, fractionDigits: metric.fractionDigits))
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
            if nutrition.foods.isEmpty {
                Text(isToday ? "Нет записей за сегодня" : "Нет записей за этот день")
                    .font(.caption).foregroundStyle(.white.opacity(0.8))
            } else if ([NutritionMetric.energy] + NutritionMetric.macros).contains(where: {
                let amount = nutrition.amount($0.field)
                return amount.value == nil || amount.isPartial
            }) {
                Text("≥ Частичные данные   ·   — Нет данных").font(.caption).foregroundStyle(.white.opacity(0.8))
            }
        }
        .padding(18)
        .foregroundStyle(.white)
        .background(
            LinearGradient(colors: [Theme.accent, Theme.ink], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 26)
        )
    }
}

private struct WeekNutritionCard: View {
    let week: NutritionWeek
    let onSelectWeek: () -> Void

    private var range: String {
        guard let start = week.days.first?.date, let end = week.days.last?.date else { return "" }
        let dateFormat = Date.FormatStyle().day().month(.abbreviated).locale(journalLocale)
        let first = Day.calendar.isDate(start, equalTo: end, toGranularity: .month)
            ? start.formatted(.dateTime.day().locale(journalLocale)) : start.formatted(dateFormat)
        return "\(first)–\(end.formatted(dateFormat))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Неделя").font(.title3.bold())
                Spacer(minLength: 6)
                Button(action: onSelectWeek) {
                    Label(range, systemImage: "calendar")
                        .font(.subheadline.weight(.semibold))
                }
                .accessibilityHint("Выбрать дату в неделе")
                .accessibilityIdentifier("overview.week.calendar")
            }
            Text("Записи за \(week.recordedDays) из 7 дней")
                .font(.subheadline).foregroundStyle(Theme.muted)
                .accessibilityIdentifier("overview.week.coverage")
            if week.days.contains(where: { $0.amount(\.kcal).value != nil }) {
                energyChart
                if week.days.contains(where: { $0.amount(\.kcal).isPartial }) {
                    Text("Светлые столбцы показывают часть калорий.")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
            } else {
                Text("За эту неделю нет данных о калориях.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Theme.bg, in: RoundedRectangle(cornerRadius: 14))
            }
            if week.recordedDays > 0 {
                Divider()
                weeklyTotals
                Text("Средние по дням с данными. ≥ Частичные данные · — Нет данных")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .panel()
    }

    private var energyChart: some View {
        Chart(week.days) { day in
            let amount = day.amount(\.kcal)
            if let kcal = amount.value {
                if kcal == 0 {
                    PointMark(x: .value("Дата", day.id), y: .value("Ккал", kcal))
                        .foregroundStyle(amount.isPartial ? Theme.muted.opacity(0.65) : Theme.accent)
                        .accessibilityLabel(day.date.formatted(.dateTime.day().month(.wide).locale(journalLocale)))
                        .accessibilityValue(amount.formatted(unit: "ккал"))
                } else {
                    BarMark(x: .value("Дата", day.id), y: .value("Ккал", kcal), width: .ratio(0.62))
                        .clipShape(.rect(cornerRadius: 4))
                        .foregroundStyle(amount.isPartial ? Theme.muted.opacity(0.65) : Theme.accent)
                        .accessibilityLabel(day.date.formatted(.dateTime.day().month(.wide).locale(journalLocale)))
                        .accessibilityValue(amount.formatted(unit: "ккал"))
                }
            }
        }
        .chartXScale(domain: week.days.map(\.id))
        .chartYScale(domain: .automatic(includesZero: true))
        .chartXAxis {
            AxisMarks(values: week.days.map(\.id)) { value in
                if let key = value.as(String.self), let day = week.days.first(where: { $0.id == key }) {
                    AxisValueLabel {
                        Text(day.date.formatted(.dateTime.weekday(.abbreviated).locale(journalLocale)))
                            .foregroundStyle(Theme.muted)
                    }
                }
            }
        }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
        .frame(height: 122)
        .accessibilityLabel("Калории по дням")
        .accessibilityIdentifier("overview.week.chart")
    }

    private var weeklyTotals: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow {
                Color.clear.frame(width: 0, height: 0).gridCellUnsizedAxes(.horizontal)
                Text("Всего").gridColumnAlignment(.trailing)
                Text("В среднем").gridColumnAlignment(.trailing)
            }
            .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
            ForEach([NutritionMetric.energy] + NutritionMetric.macros) { metric in
                let amount = week.amount(metric.field)
                GridRow {
                    Text(metric.name).frame(maxWidth: .infinity, alignment: .leading)
                    Text(amount.total.formatted(unit: metric.unit, fractionDigits: metric.fractionDigits))
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(amount.average.formatted(unit: metric.unit, fractionDigits: metric.fractionDigits))
                        if amount.coveredDays > 0 {
                            Text("\(amount.coveredDays) из \(week.recordedDays) дн.")
                                .font(.caption2).foregroundStyle(Theme.muted)
                        }
                    }
                }
                .font(.subheadline)
                .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
