import SwiftUI

/// Count and weight edit the same selected amount. Choosing grams here never
/// redefines the weight of the original sandwich (that belongs in Portion options).
struct CompactFoodQuantity: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var draft: FoodDraft
    @Binding var chosenUnit: PortionUnit?
    private enum Field { case quantity, weight }
    @FocusState private var focused: Field?

    private var primaryUnit: PortionUnit { draft.compactUnit(choosing: chosenUnit) }

    private var quantity: Binding<String> {
        let unit = primaryUnit
        return Binding {
            draft.selectedAmount(in: unit)
        } set: { value in
            draft.setSelectedAmount(value, in: unit)
        }
    }

    private var displayUnit: String {
        if primaryUnit == draft.compactCountBasis, let title = draft.compactCountUnit { return title }
        return primaryUnit.isHundredUnit ? primaryUnit.quantitySuffix : primaryUnit.title(for: quantity.wrappedValue)
    }

    private var stacked: Bool {
        typeSize >= .xxLarge || displayUnit.count > 11
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let showWeight = (primaryUnit == .serving || primaryUnit == .piece) && draft.availableUnits.contains(.grams)
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(alignment: .bottom, spacing: 8))
            layout {
                amountField(.quantity, text: quantity)
                if showWeight {
                    if !stacked {
                        Text("=").font(.subheadline).foregroundStyle(theme.muted)
                            .frame(height: 46).accessibilityHidden(true)
                    }
                    amountField(.weight, text: $draft.compactWeight)
                        .frame(maxWidth: stacked ? .infinity : 128)
                }
            }
            if let equation = primaryUnit.equation(quantity.wrappedValue) {
                Text(equation).font(.subheadline.bold()).monospacedDigit()
                    .accessibilityLabel(primaryUnit.equation(quantity.wrappedValue, spoken: true) ?? equation)
                    .accessibilityIdentifier("food.quantityEquation")
            }
            let choices = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            let presets = draft.compactPresets
            choices {
                fractionButton(presets.smaller, id: "food.half")
                fractionButton(presets.larger, id: "food.full")
            }
        }
        .onChange(of: focused) { _, field in
            guard let field else { return }
            DispatchQueue.main.async {
                guard focused == field else { return }
                UIApplication.shared.sendAction(#selector(UIResponderStandardEditActions.selectAll(_:)),
                                                to: nil, from: nil, for: nil)
            }
        }
    }

    private func amountField(_ field: Field, text: Binding<String>) -> some View {
        let isWeight = field == .weight
        let id = isWeight ? "food.selectedWeight" : "food.quantity"
        return VStack(alignment: .leading, spacing: 7) {
            Text(isWeight ? "Weight" : "Quantity")
                .font(.footnote.weight(.medium)).foregroundStyle(theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle()).onTapGesture { focused = field }
            HStack(spacing: 0) {
                TextField("—", text: text)
                    .font(.title3.weight(.semibold)).monospacedDigit()
                    .keyboardType(.decimalPad).focused($focused, equals: field)
                    .frame(minWidth: 44, maxWidth: .infinity, minHeight: 46)
                    .padding(.leading, 12)
                    .accessibilityLabel(isWeight ? "Selected weight in grams" : "Food quantity")
                    .accessibilityIdentifier(id)
                if focused == field {
                    Button { text.wrappedValue = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(theme.muted)
                            .frame(width: 44, height: 46).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(text.wrappedValue.isEmpty)
                    .accessibilityLabel(isWeight ? "Clear weight" : "Clear quantity")
                    .accessibilityIdentifier(id + ".clear")
                } else if isWeight {
                    Text("g").font(.subheadline.weight(.medium)).foregroundStyle(theme.muted)
                        .padding(.trailing, 12).accessibilityHidden(true)
                } else {
                    unitMenu
                }
            }
            .background(theme.bg, in: RoundedRectangle(cornerRadius: 13))
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .strokeBorder(focused == field ? theme.accent : theme.muted.opacity(0.2), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .background { if focused == field { QuantityEditingArea() } }
    }

    private var unitMenu: some View {
        Menu {
            ForEach(draft.availableUnits) { unit in
                Button {
                    if draft.selectUnit(unit) { chosenUnit = unit }
                } label: {
                    let title = unit == draft.compactCountBasis ? draft.compactCountUnit ?? unit.title : unit.title
                    if primaryUnit == unit { Label(title, systemImage: "checkmark") }
                    else { Text(title) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(displayUnit).font(.subheadline.weight(.medium))
                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(theme.muted)
            }
            .foregroundStyle(theme.ink)
            .padding(.horizontal, 10)
            .frame(minWidth: 44, minHeight: 46)
            .contentShape(Rectangle())
        }
        .layoutPriority(1)
        .disabled(draft.consumedMultiplier == nil)
        .accessibilityLabel("Amount unit")
        .accessibilityValue(displayUnit)
        .accessibilityIdentifier("food.amountUnit")
    }

    private func fractionButton(_ preset: FoodDraft.PortionPreset, id: String) -> some View {
        let fraction = preset.multiplier
        let selected = abs((draft.consumedMultiplier ?? 0) - fraction) < 1e-8
        return Button {
            focused = nil
            draft.selectCompactFraction(fraction)
            chosenUnit = nil
        } label: {
            HStack(spacing: 6) {
                if selected { Image(systemName: "checkmark") }
                Text(preset.label).fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(selected ? theme.positive : theme.ink)
            .background(selected ? theme.fat.opacity(0.13) : theme.bg, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}
