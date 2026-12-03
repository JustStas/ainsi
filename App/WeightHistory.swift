import Foundation

struct WeightHistory {
    enum Range: Int { case month = 29, quarter = 90 }
    struct DayValue: Identifiable {
        let day: String
        let weight: Double?
        let average: Double?
        var id: String { day }
    }

    struct Segment: Identifiable {
        let start: DayValue
        let end: DayValue
        var isDashed: Bool { start.weight == nil || end.weight == nil }
        var id: String { start.day }
    }

    let days: [DayValue]
    let segments: [Segment]

    var weeklyDifference: Double? {
        guard let current = days.last?.average, let previous = days.dropLast(7).last?.average else { return nil }
        return current - previous
    }

    init(weights: [String: Double], through: String, range: Range = .month) {
        let calendar = Day.calendar
        let last = Day.date(through)
        let visibleDays = range.rawValue
        let previousDaysInAverage = 6
        let firstOffset = -(visibleDays - 1 + previousDaysInAverage)
        let keys = (firstOffset...0).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: last).map(Day.key)
        }
        let measurements = keys.map { day in
            weights[day].flatMap { Coach.weightRange.contains($0) ? $0 : nil }
        }
        days = keys.indices.dropFirst(previousDaysInAverage).map { index in
            let window = measurements[(index - previousDaysInAverage)...index].compactMap { $0 }
            let average = window.isEmpty ? nil : window.reduce(0, +) / Double(window.count)
            return DayValue(day: keys[index], weight: measurements[index], average: average)
        }
        segments = zip(days, days.dropFirst()).compactMap { start, end in
            guard start.average != nil, end.average != nil else { return nil }
            return Segment(start: start, end: end)
        }
    }
}
