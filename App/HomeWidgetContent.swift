import AppIntents
import Charts
import SwiftUI
import WidgetKit

/// Shared by the Home Screen widgets and the app's layout tests.
struct HomeWidgetContent: View {
    let kind: HomeWidgetKind
    let day: AinsiDaySnapshot
    var buttons: [WidgetButtonAction] = [.photo, .scan]
    @Environment(\.ainsiTheme) private var theme

    var body: some View {
        GeometryReader { bounds in
            let inset: CGFloat = bounds.size.height < 150 ? 12 : 16
            Group {
                switch kind {
                case .today: today(compact: bounds.size.height < 150)
                case .dots: dots(diameter: min(bounds.size.width * 0.19, (bounds.size.height - 24) * 0.48))
                case .left: left
                case .fluids: fluids
                case .weight: weight
                case .quickLog: quickLog
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, inset)
            .padding(.vertical, inset - 3)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(theme.ink)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .buttonStyle(.plain)
    }

    private var blue: Color {
        theme.heroAppearance == .dark
            ? Color(red: 0.388, green: 0.831, blue: 0.937)
            : Color(red: 0.067, green: 0.439, blue: 0.647)
    }

    private struct Metric {
        let name: String
        let role: KeyPath<Theme, Color>
        let amount: Double?
        let goal: Double?
        let partial: Bool

        private func grams(_ value: Double) -> String {
            let digits = role == \.fibre ? 1 : 0
            return value.formatted(.number.precision(.fractionLength(0...digits))) + " g"
        }

        var intake: String {
            guard let amount else { return "—" }
            return (partial ? "≥" : "") + grams(amount)
        }

        var canCalculateBalance: Bool { amount != nil && goal != nil && !partial }

        func balance(showLeft: Bool) -> String {
            guard let amount, let goal, !partial else { return intake }
            let suffix = amount > goal ? " over" : (showLeft ? " left" : "")
            return grams(abs(goal - amount)) + suffix
        }

        var progress: Double? {
            guard let amount, let goal, goal > 0 else { return nil }
            return min(1, max(0, amount / goal))
        }

        var spoken: String {
            let target = goal.map { " of " + $0.formatted() + " g" } ?? ""
            return name + ", " + intake + target
        }
    }

    private var protein: Metric {
        Metric(name: "Protein", role: \.protein, amount: day.protein, goal: day.proteinGoal, partial: day.partial.contains("protein"))
    }

    private var fat: Metric {
        Metric(name: "Fat", role: \.fat, amount: day.fat, goal: day.fatGoal, partial: day.partial.contains("fat"))
    }

    private var carbs: Metric {
        Metric(name: "Carbs", role: \.carbs, amount: day.carbs, goal: day.carbsGoal, partial: day.partial.contains("carbs"))
    }

    private var fibre: Metric {
        Metric(name: "Fibre", role: \.fibre, amount: day.fiber, goal: day.fiberGoal, partial: day.partial.contains("fiber"))
    }

    private func number(_ value: Double?) -> String {
        value?.rounded().formatted(.number.precision(.fractionLength(0))) ?? "—"
    }

    private var eaten: String {
        (day.partial.contains("kcal") && day.kcal != nil ? "≥" : "") + number(day.kcal)
    }

    private var kcal: String {
        day.balance.map { number(abs($0)) } ?? eaten
    }

    private var energyUnit: String {
        guard let balance = day.balance else { return "kcal eaten" }
        return balance < 0 ? "kcal over" : "kcal left"
    }

    private func amount(_ value: String, _ unit: String, size: CGFloat = 33) -> some View {
        // Scale the value and its unit together so the unit can't squeeze out a long total.
        let number = Text(value).font(.system(size: size, weight: .bold, design: .rounded)).kerning(-0.6)
        let suffix = Text(unit).font(.system(size: size * 0.5, weight: .semibold))
        return Text("\(number) \(suffix)").lineLimit(1).minimumScaleFactor(0.52)
    }

    private func bar(_ progress: Double?, _ tint: Color, height: CGFloat = 6) -> some View {
        GeometryReader { rect in
            if let progress {
                Capsule().fill(theme.ink.opacity(0.11))
                if progress > 0 {
                    Capsule().fill(tint).frame(width: max(height, rect.size.width * progress)).widgetAccentable()
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    // MARK: Today and Three dots

    private func today(compact: Bool) -> some View {
        VStack(spacing: compact ? 2 : 4) {
            HStack(spacing: 3) {
                amount(kcal, energyUnit)
                Spacer(minLength: 0)
                buttonRow
            }
            if day.balance != nil, let target = day.target {
                bar(day.percent, theme.positive)
                HStack {
                    Text(eaten + " eaten")
                    Spacer()
                    Text(number(target) + " goal")
                }
                .font(.system(.footnote, design: .rounded, weight: .medium))
                .foregroundStyle(theme.muted)
            }
            HStack(spacing: 6) {
                tile(protein)
                tile(fat)
                tile(carbs)
                tile(fibre)
            }
        }
    }

    private func tile(_ metric: Metric) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(metric.name).font(.caption.weight(.medium))
            Text(metric.intake).font(.system(.body, design: .rounded, weight: .semibold))
            if let progress = metric.progress {
                bar(progress, theme[keyPath: metric.role], height: 3.5).padding(.top, 2)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(theme.macroFill(for: metric.role), in: RoundedRectangle(cornerRadius: 13))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metric.spoken)
    }

    private func dots(diameter: CGFloat) -> some View {
        HStack(spacing: buttons.count == 3 ? 14 : 18) {
            ZStack {
                dot(protein).offset(y: -diameter * 0.47)
                dot(carbs).offset(x: -diameter * 0.53, y: diameter * 0.47)
                dot(fat).offset(x: diameter * 0.53, y: diameter * 0.47)
            }
            .frame(width: diameter, height: diameter)
            .frame(width: diameter * 2.06, height: diameter * 1.94)
            VStack(alignment: .leading, spacing: 7) {
                amount(kcal, energyUnit, size: buttons.isEmpty ? 36 : 31)
                if day.balance != nil, let progress = day.percent { bar(progress, theme.positive, height: 5) }
                if !buttons.isEmpty {
                    buttonRow.padding(.top, 9)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func dot(_ metric: Metric) -> some View {
        let tint = theme[keyPath: metric.role]
        return ZStack {
            Circle().fill(theme.macroFill(for: metric.role))
            if let progress = metric.progress {
                Circle().strokeBorder(tint.opacity(0.22), lineWidth: 5)
                if progress > 0 {
                    Circle().inset(by: 2.5).trim(from: 0, to: progress)
                        .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90)).widgetAccentable()
                }
            }
            VStack(spacing: 0) {
                Text(String(metric.name.prefix(1))).font(.caption.bold())
                    .foregroundStyle(theme.heroAppearance == .dark ? tint : theme.ink)
                Text(metric.intake).font(.system(.subheadline, design: .rounded, weight: .bold))
            }.padding(.horizontal, 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metric.spoken)
    }

    // MARK: Small widgets

    private var left: some View {
        // With mixed or incomplete goals each known balance gets an explicit unit.
        let remaining = (day.balance ?? -1) >= 0 && protein.canCalculateBalance && fibre.canCalculateBalance
        return VStack(alignment: .leading, spacing: 2) {
            Text(remaining ? "Left today" : "Today").foregroundStyle(theme.muted)
            amount(kcal, remaining ? "kcal" : energyUnit)
            Spacer(minLength: 1)
            Divider().padding(.vertical, 3)
            Spacer(minLength: 1)
            balanceRow(protein, remaining: remaining)
            Spacer(minLength: 0)
            balanceRow(fibre, remaining: remaining)
        }
    }

    private func balanceRow(_ metric: Metric, remaining: Bool) -> some View {
        HStack(spacing: 5) {
            Circle().fill(theme[keyPath: metric.role]).frame(width: 8, height: 8)
            Text(metric.name).font(.footnote.weight(.medium))
            Spacer(minLength: 0)
            Text(metric.balance(showLeft: !remaining))
                .font(.system(.subheadline, design: .rounded, weight: .bold))
        }.accessibilityElement(children: .combine)
    }

    private var fluids: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: "drop.fill").foregroundStyle(blue)
                Text("Fluids").fontWeight(.semibold)
            }
            amount(number(day.fluids), "mL", size: 26)
            if let goal = day.fluidGoal, goal > 0, let fluids = day.fluids {
                bar(min(1, max(0, fluids / goal)), blue)
            }
            Spacer(minLength: 0)
            Text(number(day.water) + " mL water").font(.footnote.weight(.medium)).foregroundStyle(theme.muted)
            Spacer(minLength: 0)
            Button(intent: AddWidgetWaterIntent()) {
                Label("250 mL", systemImage: "plus")
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(blue.opacity(0.15), in: Capsule())
                    .foregroundStyle(blue)
            }
            .accessibilityLabel("Add 250 mL of water")
        }
    }

    @ViewBuilder private var weight: some View {
        if let data = day.weight, let average = data.average {
            VStack(alignment: .leading, spacing: 4) {
                Text("7-day average").foregroundStyle(theme.muted)
                amount(average.formatted(.number.precision(.fractionLength(1...2))), "kg", size: 29)
                weightChart(data)
                Text(data.status ?? (data.count == 1 ? "1 weigh-in" : "\(data.count) weigh-ins"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(data.status == "Within range" ? theme.positive : theme.muted)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "scalemass").font(.title2).foregroundStyle(theme.positive)
                Text("No weight this week").font(.footnote)
                Link(destination: WidgetDestination.weight.url) {
                    Text("Log weight").fontWeight(.semibold)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(theme.positive)
                        .background(theme.positive.opacity(0.14), in: Capsule())
                }
            }
        }
    }

    private func weightChart(_ data: WidgetWeight) -> some View {
        let values = (data.averages + [data.lower, data.upper]).compactMap { $0 }
        let low = values.min() ?? 0, high = values.max() ?? 1
        let padding = max(0.2, (high - low) * 0.18)
        return Chart {
            if let lower = data.lower, let upper = data.upper {
                RectangleMark(yStart: .value("Lower", lower), yEnd: .value("Upper", upper))
                    .foregroundStyle(theme.positive.opacity(0.14))
            }
            ForEach(data.averages.indices, id: \.self) { index in
                if let kg = data.averages[index] {
                    LineMark(x: .value("Day", index), y: .value("Weight", kg))
                        .interpolationMethod(.monotone).foregroundStyle(theme.positive)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    if index == data.averages.count - 1 {
                        PointMark(x: .value("Day", index), y: .value("Weight", kg)).symbolSize(42).foregroundStyle(theme.positive)
                    }
                }
            }
        }
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .chartXScale(domain: 0...max(1, data.averages.count - 1), range: .plotDimension(padding: 4))
        .chartYScale(domain: (low - padding)...(high + padding))
        .accessibilityHidden(true)
    }

    private var quickLog: some View {
        VStack(spacing: 7) {
            HStack(spacing: 7) {
                shortcut(.photo, "Photo", "camera.fill", theme.protein)
                shortcut(.scan, "Scan", "barcode.viewfinder", theme.carbs)
            }
            HStack(spacing: 7) {
                shortcut(.water, "Water", "drop.fill", blue)
                shortcut(.weight, "Weight", "scalemass.fill", theme.positive)
            }
        }
    }

    private func shortcut(_ destination: WidgetDestination, _ label: String, _ icon: String, _ tint: Color) -> some View {
        Link(destination: destination.url) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.headline).foregroundStyle(tint).widgetAccentable()
                Text(label).font(.caption.weight(.medium)).foregroundStyle(theme.ink)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 17))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private var buttonRow: some View {
        HStack(spacing: 3) {
            ForEach(buttons.indices, id: \.self) { index in
                action(buttons[index], title: kind == .dots && buttons.count <= 2 && index == 0)
            }
        }
    }

    @ViewBuilder private func action(_ action: WidgetButtonAction, title: Bool) -> some View {
        if let destination = action.destination {
            Link(destination: destination.url) {
                actionLabel(action, title: title)
            }
            .accessibilityLabel(action == .water ? "Choose water amount" : action.label)
        } else {
            Button(intent: AddWidgetWaterIntent()) {
                actionLabel(action, title: title)
            }
            .accessibilityLabel("Add 250 mL of water")
        }
    }

    private func actionLabel(_ action: WidgetButtonAction, title: Bool) -> some View {
        let water = action == .water || action == .glass
        let tint = water ? blue : title ? theme.positive : theme.ink
        return HStack(spacing: 4) {
            if action == .glass && !title {
                Image(systemName: "plus").font(.caption.bold())
            }
            Image(systemName: action.symbol).font(.system(size: title ? 15 : 18, weight: .semibold))
            if title { Text(action.label).font(.subheadline.weight(.semibold)) }
        }
        .frame(minWidth: 44, maxWidth: title ? .infinity : 44, minHeight: 44)
        .foregroundStyle(tint)
        .background(tint.opacity(water || title ? 0.14 : 0.08), in: Capsule())
        .contentShape(Rectangle())
    }
}
