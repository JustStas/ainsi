import SwiftUI

/// History and the optional weekly plan share one calendar-day scale, including gaps.
struct ProgressWeightChart: View {
    @Environment(\.ainsiTheme) private var theme
    @ScaledMetric(relativeTo: .caption) private var gutter: CGFloat = 46
    @ScaledMetric(relativeTo: .caption) private var bottom: CGFloat = 26
    @ScaledMetric(relativeTo: .caption) private var top: CGFloat = 9
    let history: WeightHistory
    let forecast: ForecastSeries?
    @Binding var selection: Int?
    var targetRange: WeightRange?

    private var today: Int { history.elapsedDays }
    private var last: Int { today + (forecast?.horizon ?? 0) }
    private var index: Int { min(last, max(0, selection ?? last)) }

    var body: some View {
        Canvas { context, size in
            drawPlot(&context, size: size)
        }
        .frame(height: top + 108 + bottom)
        .overlay {
            ChartDayTouchSurface(horizon: last, selection: $selection)
                .padding(.trailing, gutter - 6)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((forecast == nil ? "Weight history, " : "Weight history and plan, ") + history.range.title)
        .accessibilityValue(description)
        .accessibilityHint("Adjust to select a day.")
        .accessibilityIdentifier("weight.chart")
        .accessibilityAdjustableAction { direction in
            selection = min(last, max(0, index + (direction == .increment ? 1 : -1)))
        }
    }

    private func date(at i: Int) -> Date {
        guard let lastDay = history.days.last else { return .now }
        let end = Day.date(lastDay.day)
        return Day.calendar.date(byAdding: .day, value: i - today, to: end) ?? end
    }

    private var description: String {
        guard !history.days.isEmpty else { return "No weigh-ins" }
        let date = date(at: index).formatted(.dateTime.day().month().year().locale(progressLocale))
        if let forecast, index > today {
            return date + ", planned weight " + kg(forecast.kg(at: index - today)) + " kg"
        }
        guard let reading = history.reading(at: index) else { return date }
        let weight = reading.weight.map { kg($0) + " kg" } ?? "No weigh-in"
        let average = reading.average.map { ", \(reading.averageTitle) \(kg($0)) kg" } ?? ""
        let range = targetRange.map { ", target range \(kg($0.lower)) to \(kg($0.upper)) kg" } ?? ""
        return date + ", " + weight + average + range
    }

    private func drawPlot(_ context: inout GraphicsContext, size: CGSize) {
        let days = history.days
        let goal = forecast.map { $0.kg(at: $0.horizon) }
        var values = days.compactMap(\.weight) + days.compactMap(\.average) + [goal].compactMap { $0 }
        if let targetRange {
            // Leave space on both sides even when all readings are inside the band.
            let margin = max(0.1, targetRange.tolerance * 0.25)
            values.append(contentsOf: [targetRange.lower - margin, targetRange.upper + margin])
        }
        guard let minimum = values.min(), let maximum = values.max(), !days.isEmpty, last > 0 else { return }
        let low = floor(minimum * 10) / 10
        let high = ceil(maximum * 10) / 10
        let step = [0.1, 0.2, 0.3, 0.4, 0.5, 1, 1.5, 2, 3, 4, 5, 10, 15, 20, 30, 40, 50, 100]
            .first { low + $0 * 4 >= high } ?? 100
        let centered = (((low + high) / 2 - 2 * step) * 10).rounded() / 10
        let lower = max(0, goal == minimum ? low : goal == maximum ? high - 4 * step : centered)
        let width = max(1, size.width - gutter - 6)
        let base = size.height - bottom
        let color = theme.positive
        func x(_ i: Int) -> CGFloat { 6 + width * CGFloat(i) / CGFloat(last) }
        func y(_ kg: Double) -> CGFloat { base - (base - top) * CGFloat((kg - lower) / (4 * step)) }
        func dot(_ point: CGPoint, radius: CGFloat, tint: Color) {
            let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: rect), with: .color(tint))
        }
        func gridLine(_ value: Double, isGoal: Bool) {
            let line = Path { path in
                path.move(to: CGPoint(x: x(0), y: y(value)))
                path.addLine(to: CGPoint(x: x(last), y: y(value)))
            }
            let style = isGoal ? StrokeStyle(lineWidth: 1.2, dash: [3, 4]) : StrokeStyle(lineWidth: 0.7)
            context.stroke(line, with: .color(isGoal ? theme.accent : theme.ink.opacity(0.12)), style: style)
            let label = Text(PortionUnit.format(value)).font(.system(.caption, design: .rounded, weight: .medium))
                .foregroundStyle(isGoal ? theme.accent : theme.muted)
            context.draw(label, at: CGPoint(x: size.width, y: y(value)), anchor: .trailing)
        }
        if let targetRange {
            let band = CGRect(x: x(0), y: y(targetRange.upper), width: width,
                              height: max(1, y(targetRange.lower) - y(targetRange.upper)))
            context.fill(Path(band), with: .color(color.opacity(0.15)))
            let edges = Path { path in
                for edge in [band.minY, band.maxY] {
                    path.move(to: CGPoint(x: band.minX, y: edge))
                    path.addLine(to: CGPoint(x: band.maxX, y: edge))
                }
            }
            context.stroke(edges, with: .color(color.opacity(0.5)), lineWidth: 0.8)
        }
        for tick in stride(from: 0, through: 4, by: bottom > 38 ? 2 : 1) {
            let value = lower + Double(tick) * step
            if let goal, abs(y(goal) - y(value)) < 2 * top { continue }
            gridLine(value, isGoal: false)
        }
        if let goal { gridLine(goal, isGoal: true) }
        drawDates(&context, size: size, x: x)

        // The average expires after seven days. Keep each filled area separate,
        // and use a finer dash wherever its endpoints lack fresh measurements.
        var solid = Path(), dashed = Path()
        for run in days.split(whereSeparator: { $0.average == nil }) {
            let points = run.compactMap { day in day.average.map { CGPoint(x: x(day.offset), y: y($0)) } }
            guard let first = points.first, let end = points.last else { continue }
            if points.count == 1 {
                dot(first, radius: 3, tint: color)
                continue
            }
            var area = Path()
            area.move(to: first)
            for i in 1..<points.count {
                let a = points[i - 1], b = points[i]
                let j = run.startIndex + i
                if WeightHistory.Segment(start: days[j - 1], end: days[j]).isDashed {
                    area.addLine(to: b)
                    if dashed.currentPoint != a { dashed.move(to: a) }
                    dashed.addLine(to: b)
                } else {
                    let previous = points[max(0, i - 2)], next = points[min(points.count - 1, i + 1)]
                    let h = (b.x - a.x) / 3
                    let c1 = CGPoint(x: a.x + h, y: a.y + (b.y - previous.y) / 6)
                    let c2 = CGPoint(x: b.x - h, y: b.y - (next.y - a.y) / 6)
                    area.addCurve(to: b, control1: c1, control2: c2)
                    if solid.currentPoint != a { solid.move(to: a) }
                    solid.addCurve(to: b, control1: c1, control2: c2)
                }
            }
            guard targetRange == nil else { continue }
            area.addLine(to: CGPoint(x: end.x, y: base))
            area.addLine(to: CGPoint(x: first.x, y: base))
            area.closeSubpath()
            let gradient = Gradient(colors: [color.opacity(theme.heroAppearance == .dark ? 0.19 : 0.16), color.opacity(0.01)])
            context.fill(area, with: .linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: 0, y: base)))
        }
        let radius: CGFloat = last <= 7 ? 2.8 : last <= 28 ? 2.3 : 1.6
        for point in days {
            if let weight = point.weight {
                dot(CGPoint(x: x(point.offset), y: y(weight)), radius: radius, tint: theme.ink.opacity(0.4))
            }
        }
        context.stroke(solid, with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        context.stroke(dashed, with: .color(color), style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
        if let forecast, let goal {
            let end = CGPoint(x: x(last), y: y(goal))
            let plan = Path { path in
                path.move(to: CGPoint(x: x(today), y: y(forecast.kg(at: 0))))
                path.addLine(to: end)
            }
            context.stroke(plan, with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [4, 5]))
            dot(end, radius: 5, tint: theme.accent)
            dot(end, radius: 2.5, tint: theme.panel)
        }
        if selection != nil {
            let cursor = Path { path in
                path.move(to: CGPoint(x: x(index), y: 4))
                path.addLine(to: CGPoint(x: x(index), y: base))
            }
            context.stroke(cursor, with: .color(theme.ink.opacity(0.45)), lineWidth: 1)
        }
        let marker = selection == nil ? today : index
        if let value = marker > today ? forecast?.kg(at: marker - today) : history.reading(at: marker)?.average {
            let point = CGPoint(x: x(marker), y: y(value))
            dot(point, radius: 8, tint: color.opacity(0.22))
            dot(point, radius: 4.5, tint: color)
            dot(point, radius: 1.9, tint: theme.panel)
        }
    }

    private func drawDates(_ context: inout GraphicsContext, size: CGSize, x: (Int) -> CGFloat) {
        // Prioritise the plan date and today, then fit history and intermediate ticks.
        let divisions = history.range == .quarter || history.range == .week ? 3 : 4
        let ticks = forecast != nil
            ? [last, today, 0, (today + last) / 2, today / 2]
            : [last, 0] + (1..<divisions).map { Int((Double(last * $0) / Double(divisions)).rounded()) }
        var occupied = [CGRect]()
        for i in ticks {
            let day = date(at: i)
            let caption: String
            if last >= 270 {
                let month = day.formatted(.dateTime.month(.abbreviated).locale(progressLocale))
                let year = day.formatted(.dateTime.year(.twoDigits).locale(progressLocale))
                caption = month + " ’" + year
            } else {
                caption = day.formatted(.dateTime.day().month(.abbreviated).locale(progressLocale))
            }
            let text = context.resolve(Text(caption).font(.caption.weight(.medium)).foregroundStyle(theme.muted))
            let label = text.measure(in: size)
            let left = min(size.width - label.width, max(0, x(i) - label.width / 2))
            let rect = CGRect(x: left, y: size.height - label.height, width: label.width, height: label.height)
            guard !occupied.contains(where: { $0.intersects(rect) }) else { continue }
            occupied.append(rect.insetBy(dx: -6, dy: 0))
            context.draw(text, at: CGPoint(x: rect.midX, y: rect.midY))
        }
    }
}
