import SwiftUI

struct CompactFoodSummary: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    private let badge: FoodIconBadge
    private let name, portion, calories: String
    private let macros: [(metric: NutritionMetric, value: String)]
    private let expanded, included, canCorrect: Bool
    private let onToggle: () -> Void
    private let onCorrect, onInclude: (() -> Void)?

    init(draft: FoodDraft, targets: MacroTargets?, expanded: Bool, onToggle: @escaping () -> Void,
         onCorrect: (() -> Void)?, onInclude: (() -> Void)? = nil) {
        // A correction can supply missing calories. Never show the original totals
        // as if they were the selected amount when an edited quantity is invalid.
        let food = draft.correctionInput
        badge = FoodIconBadge(food: food ?? draft.original, targets: targets, size: 42)
        name = draft.name.isEmpty ? "New food" : draft.name
        portion = food?.compactPortion ?? "Check details"
        calories = food.flatMap { NutritionMetric.energy.amount(in: $0) }
            .map { NutrientAmount.complete($0.rounded()).formatted() } ?? "—"
        macros = NutritionMetric.macros.map { metric in
            let value = food.flatMap { metric.amount(in: $0) }
            return (metric, value.map { NutrientAmount.complete($0).formatted(unit: "g", fractionDigits: 1) } ?? "—")
        }
        self.expanded = expanded
        included = draft.isExcluded != true
        canCorrect = food != nil
        self.onToggle = onToggle
        self.onCorrect = onCorrect
        self.onInclude = onInclude
    }

    var accessibilitySummary: String {
        let values = macros.map { $0.metric.name + " " + $0.value }
        return ([name, portion, calories + " kcal"] + values).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                Button(action: onToggle) {
                    VStack(spacing: 5) {
                        heading.padding(.leading, onInclude == nil ? 0 : 54)
                        nutrients
                    }
                    .frame(maxWidth: .infinity, minHeight: 84)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(accessibilitySummary)
                .accessibilityHint(expanded ? "Collapse food details" : "Show portion, nutrition and source")
                .accessibilityIdentifier("food.summaryButton")

                if let onInclude {
                    Button(action: onInclude) {
                        Image(systemName: included ? "checkmark.circle.fill" : "circle")
                            .font(.title2).foregroundStyle(included ? theme.positive : theme.muted)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel((included ? "Exclude " : "Include ") + name)
                    .accessibilityAddTraits(included ? .isSelected : [])
                    .accessibilityIdentifier("food.include")
                }
            }
            .padding(.top, 12).padding(.bottom, 4)
            Divider()
            actions
        }
        .padding(.horizontal, 17)
        .buttonStyle(.plain)
        .multilineTextAlignment(.leading)
    }

    private var portionLabel: Text {
        guard let separator = portion.range(of: " · ") else {
            return Text(verbatim: portion).fontWeight(.semibold)
        }
        let count = Text(verbatim: String(portion[..<separator.lowerBound])).fontWeight(.semibold)
        let weight = Text(verbatim: String(portion[separator.lowerBound...])).foregroundStyle(theme.muted)
        return Text("\(count)\(weight)")
    }

    private var heading: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(spacing: 8))
        return HStack(spacing: 11) {
            if onInclude == nil { badge }
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: name).font(.headline).lineLimit(expanded || typeSize.isAccessibilitySize ? nil : 2)
                    if !portion.isEmpty {
                        portionLabel.font(.subheadline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: calories).font(.title3.bold()).monospacedDigit()
                    Text("kcal").font(.footnote.weight(.medium)).foregroundStyle(theme.muted)
                }
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
            }
        }
        .frame(minHeight: 44)
        .foregroundStyle(included ? theme.ink : theme.muted)
    }

    private var nutrients: some View {
        let count = typeSize.isAccessibilitySize ? 1 : typeSize >= .xxLarge ? 2 : 4
        let column = GridItem(.flexible(minimum: 0), spacing: 14, alignment: .leading)
        return LazyVGrid(columns: Array(repeating: column, count: count), spacing: 8) {
            ForEach(macros, id: \.metric.id) { item in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Circle().fill(theme[keyPath: item.metric.color]).frame(width: 6, height: 6)
                        Text(item.metric.name).font(.caption.weight(.medium)).foregroundStyle(theme.muted)
                    }
                    Text(verbatim: item.value).font(.callout.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(included ? theme.ink : theme.muted)
                }
                .lineLimit(1).minimumScaleFactor(0.75)
            }
        }
    }

    private var actions: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 8))
        let title = expanded ? "Hide details" : "Details"
        return layout {
            Button(action: onToggle) {
                HStack(spacing: 8) {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.bold()).foregroundStyle(theme.muted)
                    Text(title).font(.subheadline.weight(.medium)).foregroundStyle(theme.ink)
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
            }
            .accessibilityLabel(title + ", " + name)
            .accessibilityIdentifier("food.details")
            if let onCorrect {
                Button(action: onCorrect) {
                    Label("Edit with AI", systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(theme.accent)
                        .frame(minHeight: 48).contentShape(Rectangle())
                }
                .disabled(!canCorrect)
                .accessibilityLabel("Edit with AI, " + name)
                .accessibilityIdentifier("food.correct")
            }
        }
    }
}
