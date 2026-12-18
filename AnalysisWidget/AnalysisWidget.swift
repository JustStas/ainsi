import ActivityKit
import SwiftUI
import WidgetKit

private typealias LiveContext = ActivityViewContext<AnalysisAttributes>

private extension ActivityViewContext where Attributes == AnalysisAttributes {
    var title: String {
        guard Acknowledgments.isAccepted else { return "Open Ainsi" }
        if isStale { return "Open Ainsi to check progress" }
        switch state.phase {
        case .preparing: return "Preparing analysis"
        case .analyzing: return "Identifying food"
        case .searching: return "Checking sources"
        case .calculating: return "Estimating nutrients"
        case .reconnecting: return "Reconnecting…"
        case .ready: return "Ready to review"
        case .stopped: return "Analysis stopped"
        }
    }

    var symbol: String {
        guard Acknowledgments.isAccepted else { return "fork.knife" }
        if isStale { return "clock.badge.exclamationmark" }
        switch state.phase {
        case .preparing: return "viewfinder"
        case .analyzing: return "fork.knife"
        case .searching: return "magnifyingglass"
        case .calculating: return "chart.bar.fill"
        case .reconnecting: return "arrow.triangle.2.circlepath"
        case .ready: return "checkmark.circle.fill"
        case .stopped: return "pause.circle"
        }
    }

    var running: Bool { Acknowledgments.isAccepted && !isStale && state.phase != .ready && state.phase != .stopped }
}

@main
struct AinsiWidgetBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        DotsWidget()
        LeftWidget()
        FluidsWidget()
        WeightWidget()
        QuickLogWidget()
        DailyNutritionWidget()
        DailyMacrosWidget()
        AnalysisWidget()
    }
}

private struct DailyEntry: TimelineEntry {
    let date: Date
    let day: AinsiDaySnapshot?
    var buttons: [WidgetButtonAction] = [.photo, .scan]
}

private struct DailyProvider: TimelineProvider {
    var kind: HomeWidgetKind? = nil

    func placeholder(in context: Context) -> DailyEntry {
        let now = Date()
        return DailyEntry(date: now, day: .example(on: now))
    }

    private func entry(at date: Date, snapshot: AinsiDaySnapshot?) -> DailyEntry {
        // A previous version may have written calories but no hydration or weight.
        // Do not treat a missing measurement as a zero in an upgraded widget.
        if kind != nil, snapshot?.fluids == nil { return DailyEntry(date: date, day: nil) }
        var day = snapshot?.forDate(date)
        if kind == .fluids, let current = day, let inbox = WidgetWaterInbox.shared {
            day = inbox.preview(current)
        }
        return DailyEntry(date: date, day: day)
    }

    func getSnapshot(in context: Context, completion: @escaping (DailyEntry) -> Void) {
        completion(snapshot(in: context))
    }

    func snapshot(in context: Context) -> DailyEntry {
        let now = Date()
        return context.isPreview ? placeholder(in: context) : entry(at: now, snapshot: AinsiWidgetStore.load())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DailyEntry>) -> Void) {
        completion(timeline(buttons: []))
    }

    func timeline(buttons: [WidgetButtonAction]) -> Timeline<DailyEntry> {
        let now = Date()
        let day = AinsiWidgetStore.load()
        let midnight = Calendar.current.dateInterval(of: .day, for: now)!.end
        let entries = [now, midnight].map { date in
            var value = entry(at: date, snapshot: day)
            value.buttons = buttons
            return value
        }
        return Timeline(entries: entries, policy: .atEnd)
    }
}

// Keep choices on each widget's timeline, separate from the shared daily snapshot.
private struct MediumProvider: AppIntentTimelineProvider {
    let daily: DailyProvider

    func placeholder(in context: Context) -> DailyEntry { daily.placeholder(in: context) }

    func snapshot(for configuration: WidgetButtonsIntent, in context: Context) async -> DailyEntry {
        var value = daily.snapshot(in: context)
        value.buttons = configuration.buttons
        return value
    }

    func timeline(for configuration: WidgetButtonsIntent, in context: Context) async -> Timeline<DailyEntry> {
        daily.timeline(buttons: configuration.buttons)
    }
}

// WidgetKit instantiates each configuration by type when it builds the gallery.
private struct TodayWidget: MediumWidget { let kind = HomeWidgetKind.today }
private struct DotsWidget: MediumWidget { let kind = HomeWidgetKind.dots }
private struct LeftWidget: SmallWidget { let kind = HomeWidgetKind.left }
private struct FluidsWidget: SmallWidget { let kind = HomeWidgetKind.fluids }
private struct WeightWidget: SmallWidget { let kind = HomeWidgetKind.weight }
private struct QuickLogWidget: SmallWidget { let kind = HomeWidgetKind.quickLog }

private protocol HomeScreenWidget: Widget {
    var kind: HomeWidgetKind { get }
}

private protocol MediumWidget: HomeScreenWidget {}
private protocol SmallWidget: HomeScreenWidget {}

private extension HomeScreenWidget {
    var name: LocalizedStringKey {
        switch kind {
        case .today: "Today"
        case .dots: "Three dots"
        case .left: "Left today"
        case .fluids: "Fluids"
        case .weight: "Weight"
        case .quickLog: "Quick log"
        }
    }

    var detail: LocalizedStringKey {
        switch kind {
        case .today: "See calories, macros and fibre. Choose up to three buttons."
        case .dots: "Track protein, fat and carbs in three rings. Choose up to three buttons."
        case .left: "Check your remaining calories, protein and fibre."
        case .fluids: "Track drinks and log a 250 mL glass of water."
        case .weight: "See your seven-day average and maintenance range."
        case .quickLog: "Take a photo, scan a barcode, or log water or weight."
        }
    }
}

private extension MediumWidget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind.rawValue, intent: WidgetButtonsIntent.self,
                               provider: MediumProvider(daily: DailyProvider(kind: kind))) { entry in
            HomeScreenEntry(kind: kind, entry: entry)
        }
        .configurationDisplayName(name)
        .description(detail)
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

private extension SmallWidget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind.rawValue, provider: DailyProvider(kind: kind)) { entry in
            HomeScreenEntry(kind: kind, entry: entry)
        }
        .configurationDisplayName(name)
        .description(detail)
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

private struct HomeScreenEntry: View {
    let kind: HomeWidgetKind
    let entry: DailyEntry
    @Environment(\.colorScheme) private var system
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var destination: WidgetDestination {
        guard Acknowledgments.isAccepted else { return .today }
        return switch kind {
        case .weight: entry.day == nil ? .today : entry.day?.weight == nil ? .weight : .progress
        case .fluids: .water
        default: .today
        }
    }

    var body: some View {
        let day = entry.day
        let background = day?.themeBackground.flatMap(ThemeBackground.init(rawValue:)) ?? .neutral
        let accent = day?.themeIcon.flatMap(AppIconChoice.init(rawValue:)) ?? .classic
        let mode = day?.themeMode.flatMap(ThemeMode.init(rawValue:)) ?? .system
        let scheme = renderingMode == .fullColor ? (mode.override ?? system) : system
        let theme = background.palette(for: scheme, accent: accent)
        Group {
            if let day {
                HomeWidgetContent(kind: kind, day: day, buttons: entry.buttons)
            } else if kind == .quickLog && Acknowledgments.isAccepted {
                HomeWidgetContent(kind: kind, day: .init(day: AinsiDaySnapshot.key(entry.date)))
            } else {
                Label("Open Ainsi", systemImage: "fork.knife").font(.headline)
            }
        }
        .environment(\.ainsiTheme, theme)
        .environment(\.colorScheme, scheme)
        .privacySensitive(kind != .quickLog)
        .widgetURL(destination.url)
        .containerBackground(for: .widget) { theme.panel }
    }
}

private struct DailyView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DailyEntry
    var macros = false
    var body: some View {
        Group {
            if let day = entry.day {
                AinsiWidgetContent(day: day, layout: macros ? .macros :
                    family == .accessoryCircular ? .calories : .summary)
            } else {
                VStack(spacing: 2) {
                    Image(systemName: "fork.knife")
                    Text("Open Ainsi").font(.caption2).minimumScaleFactor(0.7).lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(for: .widget) { Color.clear }
    }
}

private struct DailyNutritionWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: AinsiWidgetStore.energyKind, provider: DailyProvider()) {
            DailyView(entry: $0)
        }
        .configurationDisplayName("Daily calories")
        .description("See calories eaten and left today. The wide widget also shows protein, fat and carbs.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}

private struct DailyMacrosWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: AinsiWidgetStore.macroKind, provider: DailyProvider()) {
            DailyView(entry: $0, macros: true)
        }
        .configurationDisplayName("Daily macros")
        .description("See today’s protein, fat and carbs in grams.")
        .supportedFamilies([.accessoryCircular])
        .contentMarginsDisabled()
    }
}

struct AnalysisWidget: Widget {
    private let lime = Color(red: 0.84, green: 0.95, blue: 0.52)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AnalysisAttributes.self) { context in
            HStack(spacing: 14) {
                icon(context).font(.title2.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(lime.opacity(0.14), in: Circle())
                details(context)
                Spacer(minLength: 0)
                timer(context)
            }
            .padding(16)
            .foregroundStyle(.white)
            .activityBackgroundTint(Color(red: 0.08, green: 0.30, blue: 0.24))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Ainsi", systemImage: context.symbol).foregroundStyle(lime)
                        .font(.headline).padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    timer(context).padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(context.title).font(.headline)
                        Spacer()
                        count(context)
                    }.padding(.horizontal, 6)
                }
            } compactLeading: {
                icon(context)
            } compactTrailing: {
                if context.running {
                    Text(context.attributes.startedAt, style: .timer)
                        .monospacedDigit().font(.caption2).multilineTextAlignment(.trailing).frame(width: 36)
                } else {
                    Text(Acknowledgments.isAccepted && context.state.phase == .ready ? "Done" : "Ainsi").font(.caption2)
                }
            } minimal: {
                icon(context)
            }
            .keylineTint(lime)
        }
    }

    private func icon(_ context: LiveContext) -> some View {
        Image(systemName: context.symbol).foregroundStyle(lime).accessibilityLabel(context.title)
    }

    private func details(_ context: LiveContext) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text("Ainsi").fontWeight(.semibold).foregroundStyle(lime)
                count(context)
            }.font(.caption)
            Text(context.title).font(.headline).lineLimit(2)
        }
    }

    @ViewBuilder private func count(_ context: LiveContext) -> some View {
        if Acknowledgments.isAccepted, !context.isStale, context.state.count > 0 {
            Text(context.state.count == 1 ? "1 item" : "\(context.state.count) items")
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    @ViewBuilder private func timer(_ context: LiveContext) -> some View {
        if context.running {
            Text(context.attributes.startedAt, style: .timer)
                .font(.subheadline.monospacedDigit()).foregroundStyle(lime)
                .multilineTextAlignment(.trailing).frame(width: 60)
        }
    }
}
