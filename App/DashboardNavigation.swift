import SwiftUI

enum HomeTab: Hashable {
    case today, progress, score, add
}

struct DashboardPeriodPicker: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var selection: Int
    var includesAllTime = false
    let clearInspection: () -> Void

    private static let periods = [
        (days: 7, label: "7D", name: "7 days"),
        (days: 28, label: "4W", name: "4 weeks"),
        (days: 90, label: "3M", name: "3 months"),
        (days: 365, label: "1Y", name: "1 year")
    ]

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                picker(fullNames: true).pickerStyle(.menu)
            } else {
                picker(fullNames: false).pickerStyle(.segmented)
            }
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity, minHeight: 44)
    }

    private func picker(fullNames: Bool) -> some View {
        // The native picker owns the moving highlight. Clear a chart inspection
        // in the same update so it never points into the newly selected range.
        let period = Binding(get: { selection }, set: { next in
            guard selection != next else { return }
            clearInspection()
            selection = next
        })
        return Picker("Period", selection: period) {
            ForEach(Self.periods, id: \.days) { period in
                Text(fullNames ? period.name : period.label)
                    .accessibilityLabel(period.name)
                    .tag(period.days)
            }
            if includesAllTime {
                Text(fullNames ? "All time" : "All")
                    .accessibilityLabel("All time")
                    .tag(WeightHistory.Range.all.rawValue)
            }
        }
    }
}
