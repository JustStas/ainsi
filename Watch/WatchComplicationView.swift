#if os(iOS)  // Also compiled into the iPhone layout test target.
@testable import Ainsi
#endif
import SwiftUI
import WidgetKit

enum WatchMetric: String, CaseIterable, Identifiable {
    case summary, dots, macros, fluids, weight, left
    case calories, protein, hydration, percent, average, rings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .summary: "Today"
        case .dots: "Three dots"
        case .macros: "Daily macros"
        case .fluids: "Fluids and water"
        case .weight: "Weight trend"
        case .left: "Left today"
        case .calories: "Calories"
        case .protein: "Protein"
        case .hydration: "Fluids"
        case .percent: "Calorie goal"
        case .average: "Average weight"
        case .rings: "Macro rings"
        }
    }

    var subtitle: String {
        switch self {
        case .summary: "Calories left and grams of protein, fat and carbs."
        case .dots: "See calories left and three rings for your macros."
        case .macros: "Track your progress towards each macro goal."
        case .fluids: "Total fluids, your daily goal and plain water."
        case .weight: "See how your 7-day average weight is changing."
        case .left: "Calories, protein and fibre left today."
        case .calories: "Calories left today, or intake when no goal is set."
        case .protein: "Grams of protein eaten today."
        case .hydration: "Total fluids today in litres."
        case .percent: "Percentage of your daily calorie goal eaten."
        case .average: "Your 7-day average weight in kilograms."
        case .rings: "Protein on top, carbs on the left and fat on the right."
        }
    }

    var families: [WidgetFamily] {
        switch self {
        case .summary, .dots, .macros, .fluids, .weight, .left:
            return [.accessoryRectangular]
        case .calories, .hydration:
            var result: [WidgetFamily] = [.accessoryCircular]
            #if os(watchOS)
            result.append(.accessoryCorner)
            #endif
            if self == .calories { result.append(.accessoryInline) }
            return result
        default:
            return [.accessoryCircular]
        }
    }
}

struct WatchComplicationView: View {
    let kind: WatchMetric
    let day: AinsiDaySnapshot
    let family: WidgetFamily
    private let theme: Theme
    private let blue = Color(red: 0.388, green: 0.831, blue: 0.937)

    init(kind: WatchMetric, day: AinsiDaySnapshot, family: WidgetFamily) {
        self.kind = kind
        self.day = day
        self.family = family
        let accent = day.themeIcon.flatMap(AppIconChoice.init(rawValue:)) ?? .classic
        theme = ThemeBackground.neutral.palette(for: .dark, accent: accent)
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                Label("\(energy) \(energyUnit)", systemImage: "fork.knife")
            #if os(watchOS)
            case .accessoryCorner:
                corner
            #endif
            case .accessoryCircular:
                scaled(width: 50, height: 50) { circular }
            default:
                scaled(width: 184, height: 80) { rectangular.padding(.horizontal, 10) }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.55)
        .monospacedDigit()
        .privacySensitive()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    // Fit the 45 mm design into the slot provided by the current watch face or Smart Stack.
    private func scaled<Content: View>(width: CGFloat, height: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        let view = content()
        return GeometryReader { bounds in
            view.frame(width: width, height: height)
                .scaleEffect(min(bounds.size.width / width, bounds.size.height / height))
                .position(x: bounds.size.width / 2, y: bounds.size.height / 2)
        }
        .fontDesign(.rounded)
        .foregroundStyle(.white)
    }

    // MARK: Display values

    private struct Nutrient {
        let name: String
        let value: Double?
        let goal: Double?
        let partial: Bool
        let tint: Color

        var amount: String {
            guard let value else { return "—" }
            return (partial ? "≥" : "") + grams(value)
        }

        var intake: String { value == nil ? "—" : amount + "g" }

        var remaining: String {
            guard let value else { return "—" }
            guard let goal, goal > 0, !partial else { return intake + " eaten" }
            return grams(abs(goal - value)) + (value > goal ? "g over" : "g left")
        }

        var progress: Double? {
            guard let value, let goal, goal > 0 else { return nil }
            return min(1, max(0, value / goal))
        }

        private func grams(_ grams: Double) -> String {
            grams.formatted(.number.grouping(.never).precision(.fractionLength(0...(name == "Fibre" ? 1 : 0))))
        }
    }

    private var protein: Nutrient {
        Nutrient(name: "Protein", value: day.protein, goal: day.proteinGoal,
                 partial: day.partial.contains("protein"), tint: theme.protein)
    }

    private var fat: Nutrient {
        Nutrient(name: "Fat", value: day.fat, goal: day.fatGoal, partial: day.partial.contains("fat"), tint: theme.fat)
    }

    private var carbs: Nutrient {
        Nutrient(name: "Carbs", value: day.carbs, goal: day.carbsGoal,
                 partial: day.partial.contains("carbs"), tint: theme.carbs)
    }

    private var fibre: Nutrient {
        Nutrient(name: "Fibre", value: day.fiber, goal: day.fiberGoal,
                 partial: day.partial.contains("fiber"), tint: theme.fibre)
    }

    private var energy: String { day.balance.map { AinsiDaySnapshot.number(abs($0)) } ?? day.energyText }
    private var direction: String {
        guard let balance = day.balance else { return "kcal" }
        return balance < 0 ? "over" : "left"
    }
    private var energyUnit: String { day.balance == nil ? "kcal eaten" : "kcal " + direction }
    private var energyColor: Color { (day.balance ?? 0) < 0 ? theme.warning : theme.positive }

    // A filled ring stops at the goal. The printed percentage can exceed 100%.
    private var percent: String {
        guard let kcal = day.kcal, let target = day.target, target > 0 else { return "—" }
        return (day.partial.contains("kcal") ? "≥" : "") + AinsiDaySnapshot.number(100 * kcal / target) + "%"
    }

    private var fluidProgress: Double? {
        guard let fluids = day.fluids, let goal = day.fluidGoal, goal > 0 else { return nil }
        return min(1, max(0, fluids / goal))
    }

    private func litres(_ ml: Double?) -> String {
        guard let ml else { return "—" }
        return (ml / 1000).formatted(.number.precision(.fractionLength(0...2)))
    }

    private var average: String {
        day.weight?.average?.formatted(.number.precision(.fractionLength(1...2))) ?? "—"
    }

    private var spoken: String {
        let kcal = energy + " " + energyUnit
        let nutrients = "Protein \(protein.intake), fat \(fat.intake), carbs \(carbs.intake)"
        let drinks = "Fluids \(litres(day.fluids)) litres"
        switch kind {
        case .summary, .dots: return kcal + ". " + nutrients
        case .macros, .rings: return nutrients
        case .left: return "\(kcal). Protein \(protein.remaining), fibre \(fibre.remaining)"
        case .fluids: return drinks + ", including \(litres(day.water)) litres of water"
        case .weight, .average: return day.weight?.average == nil ? "No weight this week" : "7-day average \(average) kg"
        case .calories: return kcal
        case .protein: return "Protein \(protein.intake)"
        case .hydration: return drinks
        case .percent: return day.percent == nil ? kcal : "\(percent) of calorie goal eaten"
        }
    }

    // MARK: Rectangular

    @ViewBuilder private var rectangular: some View {
        switch kind {
        case .summary:
            VStack(alignment: .leading, spacing: 5) {
                headline
                bar(day.percent, energyColor)
                HStack(spacing: 3) {
                    forEachMacro
                }
            }
        case .dots:
            HStack(spacing: 10) {
                triangle(compact: false)
                VStack(spacing: 2) {
                    Text(energy).font(.system(size: 31, weight: .bold))
                    Text(energyUnit).font(.system(size: 15, weight: .semibold))
                    bar(day.percent, energyColor).padding(.top, 3)
                }
            }
        case .macros:
            VStack(spacing: 5) {
                macroRow(protein)
                macroRow(fat)
                macroRow(carbs)
            }
        case .fluids:
            HStack(spacing: 11) {
                ring(fluidProgress, blue, width: 5)
                    .overlay { Image(systemName: "drop.fill").foregroundStyle(blue).widgetAccentable().font(.title2) }
                    .frame(width: 54, height: 54)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Fluids").foregroundStyle(blue).widgetAccentable()
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(litres(day.fluids)).font(.system(size: 22, weight: .bold))
                        if let goal = day.fluidGoal, goal > 0 {
                            Text("/ \(litres(goal)) L").opacity(0.8)
                        } else {
                            Text("L")
                        }
                    }
                    Text("\(litres(day.water)) L water").opacity(0.8)
                }
                .font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .weight:
            if let data = day.weight, data.average != nil {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("7-day avg").font(.system(size: 14, weight: .semibold)).opacity(0.8)
                        Text("\(Text(average).font(.system(size: 26, weight: .bold))) kg").font(.system(size: 15, weight: .semibold))
                    }
                    .frame(width: 84, alignment: .leading)
                    trend(data).frame(height: 55)
                }
            } else {
                Label("No weight this week", systemImage: "scalemass").font(.system(size: 15))
            }
        case .left:
            VStack(alignment: .leading, spacing: 2) {
                headline
                balanceRow(protein)
                balanceRow(fibre)
            }
        default:
            EmptyView()
        }
    }

    private var headline: some View {
        let amount = Text(energy).font(.system(size: kind == .left ? 26 : 30, weight: .bold))
        return Text("\(amount) \(energyUnit)").font(.system(size: 15, weight: .semibold))
    }

    @ViewBuilder private var forEachMacro: some View {
        ForEach([protein, fat, carbs], id: \.name) { nutrient in
            HStack(spacing: 2) {
                Text(String(nutrient.name.prefix(1))).foregroundStyle(nutrient.tint).widgetAccentable()
                Text(nutrient.intake)
            }
            .font(.system(size: 15, weight: .bold))
            if nutrient.name != carbs.name { Spacer(minLength: 0) }
        }
    }

    private func macroRow(_ nutrient: Nutrient) -> some View {
        HStack(spacing: 5) {
            Text(nutrient.name).font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(nutrient.tint).widgetAccentable()
                .frame(width: 50, alignment: .leading)
            bar(nutrient.progress, nutrient.tint, height: 5)
            Text(nutrient.intake).font(.system(size: 15, weight: .bold)).frame(width: 45, alignment: .trailing)
        }
    }

    private func balanceRow(_ nutrient: Nutrient) -> some View {
        HStack(spacing: 5) {
            Circle().fill(nutrient.tint).widgetAccentable().frame(width: 7, height: 7)
            Text(nutrient.name).opacity(0.8)
            Spacer(minLength: 0)
            Text(nutrient.remaining)
        }
        .font(.system(size: 14, weight: .semibold))
    }

    private func trend(_ data: WidgetWeight) -> some View {
        GeometryReader { bounds in
            let values = (data.averages + [data.average, data.lower, data.upper]).compactMap { $0 }
            let low = values.min() ?? 0, high = values.max() ?? 1
            let margin = max(0.2, (high - low) * 0.18)
            let y: (Double) -> CGFloat = { bounds.size.height * (high + margin - $0) / (high - low + 2 * margin) }
            let step = (bounds.size.width - 8) / CGFloat(max(1, data.averages.count - 1))
            if let lower = data.lower, let upper = data.upper, upper > lower {
                RoundedRectangle(cornerRadius: 5).fill(theme.positive.opacity(0.15))
                    .frame(height: y(lower) - y(upper)).offset(y: y(upper))
            }
            Path { path in
                for (index, kg) in data.averages.enumerated() {
                    guard let kg else { continue }
                    let point = CGPoint(x: 4 + CGFloat(index) * step, y: y(kg))
                    if path.isEmpty { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
            .stroke(theme.positive, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .widgetAccentable()
            if let last = data.average {
                Circle().fill(theme.positive).widgetAccentable().frame(width: 6, height: 6)
                    .position(x: bounds.size.width - 4, y: y(last))
            }
        }
    }

    // MARK: Circular, corner and inline

    @ViewBuilder private var circular: some View {
        switch kind {
        case .calories, .percent:
            if kind == .percent, day.percent != nil {
                openRing(day.percent, energyColor, "fork.knife", percent)
            } else {
                ring(day.percent, energyColor)
                    .overlay {
                        VStack(spacing: -1) {
                            Text(energy).font(.system(size: min(16, 50 / CGFloat(energy.count)), weight: .bold))
                                .minimumScaleFactor(0.48)
                            Text(direction).font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(energyColor).widgetAccentable()
                        }
                        .frame(width: 35)
                    }
            }
        case .protein:
            ring(protein.progress, protein.tint)
                .overlay {
                    VStack(spacing: -1) {
                        Text("P").font(.system(size: 11, weight: .bold)).foregroundStyle(protein.tint).widgetAccentable()
                        Text(protein.intake).font(.system(size: 15, weight: .bold))
                    }
                    .padding(.horizontal, 8)
                }
        case .hydration:
            openRing(fluidProgress, blue, "drop.fill", day.fluids == nil ? "—" : litres(day.fluids) + "L")
        case .average:
            ZStack {
                Circle().fill(.white.opacity(0.12))
                VStack(spacing: 1) {
                    Image(systemName: "scalemass.fill").font(.system(size: 14)).foregroundStyle(theme.fibre).widgetAccentable()
                    Text(average).font(.system(size: 15, weight: .bold))
                }
                .padding(.horizontal, 6)
            }
        case .rings:
            triangle(compact: true)
        default:
            EmptyView()
        }
    }

    #if os(watchOS)
    private var corner: some View {
        let isFluid = kind == .hydration
        let progress = isFluid ? fluidProgress : day.percent
        let tint = isFluid ? blue : energyColor
        let symbol = Text(Image(systemName: isFluid ? "drop.fill" : "fork.knife")).foregroundStyle(tint)
        let value = isFluid ? litres(day.fluids) + "L" : ((day.balance ?? 0) < 0 ? "+" : "") + energy
        return Text("\(value) \(symbol)")
            .font(.system(.body, design: .rounded, weight: .semibold))
            .widgetCurvesContent()
            .widgetLabel {
                if let progress {
                    Gauge(value: progress) { Text(kind.title) }.tint(tint).privacySensitive()
                } else {
                    Text(isFluid ? "Fluids" : "kcal eaten")
                }
            }
    }
    #endif

    private func openRing(_ value: Double?, _ color: Color, _ icon: String, _ text: String) -> some View {
        ring(value, color, open: true)
            .overlay {
                Text(text).font(.system(size: 15, weight: .bold)).padding(.horizontal, 7).offset(y: -2)
            }
            .overlay(alignment: .bottom) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(color).widgetAccentable().padding(.bottom, 2)
            }
    }

    private func triangle(compact: Bool) -> some View {
        let size: CGFloat = compact ? 23 : 35
        return ZStack {
            dot(protein, size, compact).offset(y: -size * 0.46)
            dot(carbs, size, compact).offset(x: -size * 0.53, y: size * 0.46)
            dot(fat, size, compact).offset(x: size * 0.53, y: size * 0.46)
        }
        .frame(width: size * 2.06, height: size * 1.92)
    }

    private func dot(_ nutrient: Nutrient, _ diameter: CGFloat, _ compact: Bool) -> some View {
        ZStack {
            if !compact { Circle().fill(nutrient.tint.opacity(0.1)) }
            ring(nutrient.progress, nutrient.tint, width: 3.4)
            if compact && nutrient.progress == nil {
                Text("—").font(.system(size: 10)).foregroundStyle(nutrient.tint)
            } else if !compact {
                VStack(spacing: -1) {
                    Text(String(nutrient.name.prefix(1))).font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(nutrient.tint).widgetAccentable()
                    Text(nutrient.amount).font(.system(size: 11.5, weight: .bold))
                        .minimumScaleFactor(0.46).frame(width: 25)
                }
            }
        }
        .frame(width: diameter, height: diameter)
    }

    // MARK: Shared progress indicators

    private func bar(_ progress: Double?, _ color: Color, height: CGFloat = 4) -> some View {
        GeometryReader { bounds in
            if let progress {
                Capsule().fill(color.opacity(0.23))
                if progress > 0 {
                    Capsule().fill(color).widgetAccentable().frame(width: max(height, bounds.size.width * progress))
                }
            }
        }
        .frame(height: height)
    }

    private func ring(_ progress: Double?, _ color: Color, width: CGFloat = 4.5, open: Bool = false) -> some View {
        let circle = Circle().inset(by: width / 2)
        let stroke = StrokeStyle(lineWidth: width, lineCap: .round)
        let extent: CGFloat = open ? 0.8 : 1
        return ZStack {
            circle.trim(from: 0, to: extent)
                .stroke(color.opacity(0.23), style: stroke)
            if let progress, progress > 0 {
                circle.trim(from: 0, to: CGFloat(progress) * extent)
                    .stroke(color, style: stroke).widgetAccentable()
            }
        }
        .rotationEffect(.degrees(open ? 126 : -90))
    }
}
