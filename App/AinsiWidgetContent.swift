import SwiftUI

struct AinsiWidgetContent: View {
    enum Layout { case calories, macros, summary }
    let day: AinsiDaySnapshot
    let layout: Layout

    var body: some View {
        Group {
            switch layout {
            case .calories: calories
            case .macros: macros
            case .summary: summary
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .privacySensitive()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary)
    }

    private var spokenSummary: String {
        let energy = "\(day.energyText) kilocalories eaten, \(day.balanceText)"
        let nutrients = "Protein \(day.proteinText) grams, fat \(day.fatText) grams, carbohydrates \(day.carbsText) grams"
        switch layout {
        case .calories: return energy
        case .macros: return nutrients
        case .summary: return energy + ". " + nutrients
        }
    }

    private var calories: some View {
        ZStack {
            Circle().strokeBorder(.primary.opacity(0.22), lineWidth: 3)
            if let progress = day.percent, progress > 0 {
                Circle().inset(by: 1.5).trim(from: 0, to: progress)
                    .stroke(.primary, style: .init(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 0) {
                Text(day.energyText)
                    .font(.system(size: day.energyText.count > 5 ? 12 : 17, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.55)
                Text(day.balance == nil && !day.partial.contains("kcal") ? "kcal" : day.balanceText)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .padding(.horizontal, 3)
            }.padding(.horizontal, 7)
        }.aspectRatio(1, contentMode: .fit)
    }

    private var macros: some View {
        VStack(spacing: 0) {
            metric("P", day.proteinText)
            metric("F", day.fatText)
            metric("C", day.carbsText)
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .padding(.horizontal, 10)
        .aspectRatio(1, contentMode: .fit)
    }

    private func metric(_ name: String, _ value: String, grams: Bool = false) -> some View {
        HStack(spacing: 2) {
            Text(name).foregroundStyle(.primary.opacity(0.78)).fontWeight(.medium)
            if !grams { Spacer(minLength: 0) }
            Text(value + (grams && value != "—" ? "g" : "")).fontWeight(.bold)
        }
    }

    private var summary: some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(day.energyText).font(.system(size: 22, weight: .bold, design: .rounded))
                Text("kcal").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(day.balanceText).font(.system(size: 14, weight: .semibold, design: .rounded))
            }
            if let progress = day.percent {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.primary.opacity(0.23))
                        Capsule().fill(.primary).frame(width: geo.size.width * progress)
                    }
                }.frame(height: 3)
            }
            HStack(spacing: 3) {
                metric("P", day.proteinText, grams: true)
                Spacer(minLength: 0)
                metric("F", day.fatText, grams: true)
                Spacer(minLength: 0)
                metric("C", day.carbsText, grams: true)
            }.font(.system(size: 13, weight: .semibold, design: .rounded))
        }
    }
}
