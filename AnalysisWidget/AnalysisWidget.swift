import ActivityKit
import SwiftUI
import WidgetKit

private typealias Context = ActivityViewContext<AnalysisAttributes>

private extension ActivityViewContext where Attributes == AnalysisAttributes {
    var title: String {
        if isStale { return "Open Ritm to check progress" }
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

    var running: Bool { !isStale && state.phase != .ready && state.phase != .stopped }
}

@main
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
                    Label("Ritm", systemImage: context.symbol).foregroundStyle(lime)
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
                    Text(context.state.phase == .ready ? "Done" : "Ritm").font(.caption2)
                }
            } minimal: {
                icon(context)
            }
            .keylineTint(lime)
        }
    }

    private func icon(_ context: Context) -> some View {
        Image(systemName: context.symbol).foregroundStyle(lime).accessibilityLabel(context.title)
    }

    private func details(_ context: Context) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text("Ritm").fontWeight(.semibold).foregroundStyle(lime)
                count(context)
            }.font(.caption)
            Text(context.title).font(.headline).lineLimit(2)
        }
    }

    @ViewBuilder private func count(_ context: Context) -> some View {
        if !context.isStale, context.state.count > 0 {
            Text(context.state.count == 1 ? "1 item" : "\(context.state.count) items")
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    @ViewBuilder private func timer(_ context: Context) -> some View {
        if context.running {
            Text(context.attributes.startedAt, style: .timer)
                .font(.subheadline.monospacedDigit()).foregroundStyle(lime)
                .multilineTextAlignment(.trailing).frame(width: 60)
        }
    }
}
