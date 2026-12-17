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

    private var energy: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(verbatim: calories).font(.title3.bold()).monospacedDigit()
            Text("kcal").font(.footnote.weight(.medium)).foregroundStyle(theme.muted)
        }
        .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
    }

    private var portionLabel: some View {
        // A long count may wrap, but the weight must stay visible below it.
        let showAll = expanded || typeSize.isAccessibilitySize || portion.contains(" · ")
        return ViewThatFits(in: .horizontal) {
            Text(verbatim: portion).fixedSize()
            Text(verbatim: portion.replacingOccurrences(of: " · ", with: "\n"))
                .lineLimit(showAll ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(theme.muted)
        .multilineTextAlignment(.trailing)
    }

    private var heading: some View {
        let title = Text(verbatim: name).font(.headline)
        return HStack(spacing: 11) {
            if onInclude == nil { badge }
            if typeSize >= .xxLarge {
                VStack(alignment: .trailing, spacing: 3) {
                    title.lineLimit(expanded || typeSize.isAccessibilitySize ? nil : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    energy
                    if !portion.isEmpty { portionLabel }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    // A short title can use all the space beside the calories.
                    VStack(alignment: .trailing, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            title.fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                            energy
                        }
                        if !portion.isEmpty { portionLabel }
                    }
                    MealHeaderColumns(expanded: expanded) {
                        title
                        VStack(alignment: .trailing, spacing: 2) {
                            energy
                            if !portion.isEmpty { portionLabel }
                        }
                    }
                }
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

/// Keep the portion on one line unless the title needs the space for its second line.
private struct MealHeaderColumns: Layout {
    let expanded: Bool

    private func columns(_ proposal: ProposedViewSize, _ views: Subviews) -> (title: CGSize, amounts: CGSize) {
        let title = views[0], amounts = views[1]
        let idealTitle = title.sizeThatFits(.unspecified)
        let idealAmounts = amounts.sizeThatFits(.unspecified)
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? (idealTitle.width + 8 + idealAmounts.width)
        let available = max(0, width - 8)
        // Leave room for font leading between the two lines, but never a third.
        let twoLines = idealTitle.height * 2.5
        var right = idealAmounts
        if right.width > available ||
            title.sizeThatFits(.init(width: available - right.width, height: nil)).height > twoLines {
            // Offer less than the inline width so ViewThatFits can move the weight below the count.
            let limit = min(available / 2, max(0, right.width - 1))
            right = amounts.sizeThatFits(.init(width: limit, height: nil))
        }
        let leftWidth = max(0, available - right.width)
        let height = title.sizeThatFits(.init(width: leftWidth, height: expanded ? nil : twoLines)).height
        return (CGSize(width: leftWidth, height: height), right)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (title, amounts) = columns(proposal, subviews)
        return CGSize(width: title.width + 8 + amounts.width, height: max(title.height, amounts.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (title, amounts) = columns(ProposedViewSize(bounds.size), subviews)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(title))
        subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing,
                          proposal: ProposedViewSize(amounts))
    }
}
