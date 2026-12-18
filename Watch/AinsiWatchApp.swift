import SwiftUI
import WidgetKit
import WatchKit

@main struct AinsiWatchApp: App {
    @StateObject private var receiver = WatchReceiver()
    @Environment(\.scenePhase) private var phase
    @AppStorage("complicationRefreshVersion") private var refreshVersion = 0

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                TimelineView(.everyMinute) { time in
                    Group {
                        if let snapshot = receiver.latest, let day = snapshot.current(at: time.date) {
                            WatchToday(day: day, updated: snapshot.sentAt)
                        } else {
                            ContentUnavailableView("Waiting for today", systemImage: "iphone",
                                                   description: Text("Open Ainsi on your iPhone to sync your day."))
                        }
                    }
                    .onChange(of: AinsiDaySnapshot.key(time.date)) { _, _ in
                        if phase == .active { receiver.start() }
                    }
                }
                .navigationTitle("Ainsi")
            }
            .onAppear {
                // Replace cached complications even if the phone has yet to send a new summary.
                if refreshVersion != Acknowledgments.currentVersion {
                    WidgetCenter.shared.reloadAllTimelines()
                    refreshVersion = Acknowledgments.currentVersion
                }
            }
            .onChange(of: phase, initial: true) { _, next in
                if next == .active { receiver.start() }
            }
        }
        .backgroundTask(.watchConnectivity) { await receiver.handleBackgroundTransfer() }
    }
}

private struct WatchToday: View {
    let day: AinsiDaySnapshot
    let updated: Date

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                WatchComplicationView(kind: .dots, day: day, family: .accessoryRectangular)
                    .frame(height: 80)
                HStack {
                    Text(day.energyText + " kcal eaten")
                    Spacer()
                    if let goal = day.target, goal > 0 {
                        Text(AinsiDaySnapshot.number(goal) + " goal")
                    }
                }
                .font(.caption2).foregroundStyle(.secondary).minimumScaleFactor(0.7).lineLimit(1)
                ForEach([WatchMetric.macros, .fluids, .weight]) { metric in
                    WatchComplicationView(kind: metric, day: day, family: .accessoryRectangular)
                        .frame(height: 80)
                        .background(Color(white: 0.15), in: RoundedRectangle(cornerRadius: 18))
                }
                Text("Updated \(updated, style: .time)")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
            .privacySensitive()
        }
    }
}
