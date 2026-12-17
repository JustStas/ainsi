import SwiftUI
import WidgetKit

private struct WatchEntry: TimelineEntry {
    let date: Date
    let day: AinsiDaySnapshot?
}

private struct WatchProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchEntry {
        WatchEntry(date: .now, day: .example(on: .now))
    }

    func getSnapshot(in context: Context, completion: @escaping (WatchEntry) -> Void) {
        if context.isPreview { return completion(placeholder(in: context)) }
        let now = Date()
        completion(WatchEntry(date: now, day: WatchSnapshotStore.load()?.current(at: now)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchEntry>) -> Void) {
        let now = Date()
        guard let day = WatchSnapshotStore.load()?.current(at: now) else {
            // Keychain may be unavailable until the first unlock after a restart.
            let waiting = WatchEntry(date: now, day: nil)
            return completion(Timeline(entries: [waiting], policy: .after(now.addingTimeInterval(1800))))
        }
        var entries = [WatchEntry(date: now, day: day)]
        // Explicitly remove yesterday's numbers even if the phone is offline at midnight.
        if let end = Calendar.autoupdatingCurrent.dateInterval(of: .day, for: now)?.end {
            entries.append(WatchEntry(date: end, day: nil))
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

private struct WatchEntryView: View {
    @Environment(\.widgetFamily) private var family
    let metric: WatchMetric
    let entry: WatchEntry

    var body: some View {
        Group {
            if let day = entry.day {
                WatchComplicationView(kind: metric, day: day, family: family)
            } else if family == .accessoryRectangular {
                Label("Open Ainsi on iPhone", systemImage: "iphone")
                    .font(.headline).minimumScaleFactor(0.75).padding(.horizontal, 10)
            } else if family == .accessoryInline {
                Text("Open Ainsi")
            } else {
                Image(systemName: "iphone.and.arrow.forward")
                    .accessibilityLabel("Open Ainsi on iPhone to update")
            }
        }
        .containerBackground(for: .widget) { Color(white: 0.15) }
    }
}

private protocol MetricWidget: Widget {
    var metric: WatchMetric { get }
}

private extension MetricWidget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Ainsi.watch." + metric.rawValue, provider: WatchProvider()) { entry in
            WatchEntryView(metric: metric, entry: entry)
        }
        .configurationDisplayName(metric.title)
        .description(metric.subtitle)
        .supportedFamilies(metric.families)
        .contentMarginsDisabled()
    }
}

private struct SummaryWidget: MetricWidget { let metric = WatchMetric.summary }
private struct DotsWidget: MetricWidget { let metric = WatchMetric.dots }
private struct MacrosWidget: MetricWidget { let metric = WatchMetric.macros }
private struct FluidsWidget: MetricWidget { let metric = WatchMetric.fluids }
private struct WeightWidget: MetricWidget { let metric = WatchMetric.weight }
private struct LeftWidget: MetricWidget { let metric = WatchMetric.left }
private struct CaloriesWidget: MetricWidget { let metric = WatchMetric.calories }
private struct ProteinWidget: MetricWidget { let metric = WatchMetric.protein }
private struct HydrationWidget: MetricWidget { let metric = WatchMetric.hydration }
private struct PercentWidget: MetricWidget { let metric = WatchMetric.percent }
private struct AverageWidget: MetricWidget { let metric = WatchMetric.average }
private struct RingsWidget: MetricWidget { let metric = WatchMetric.rings }

@main struct AinsiWatchWidgets: WidgetBundle {
    var body: some Widget {
        SummaryWidget()
        DotsWidget()
        MacrosWidget()
        FluidsWidget()
        WeightWidget()
        LeftWidget()
        CaloriesWidget()
        ProteinWidget()
        HydrationWidget()
        PercentWidget()
        AverageWidget()
        RingsWidget()
    }
}
