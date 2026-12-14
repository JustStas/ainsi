import SwiftUI

private extension CloudSync.Status {
    var description: (title: String, message: String) {
        switch self {
        case .checking:
            ("Checking iCloud…", "Waiting for the first check on this iPhone.")
        case .synced:
            ("Diary up to date", "Changes sync automatically between your devices.")
        case .empty:
            ("Ready to sync", "There are no entries to sync yet.")
        case .signedOut:
            ("Sign in to iCloud", "Your diary is saved on this iPhone. Sign in to iCloud in iPhone Settings to sync.")
        case .accountChanged:
            ("Sync paused", "Sign in to the original Apple Account in iPhone Settings to resume syncing this diary.")
        case .retrying:
            ("Couldn’t sync", "Your changes are saved on this iPhone. Ainsi will retry automatically.")
        }
    }

    var needsAttention: Bool {
        self == .signedOut || self == .accountChanged || self == .retrying
    }
}

struct CloudSettingsLink: View {
    @EnvironmentObject private var cloud: CloudSync
    @EnvironmentObject private var diary: Diary

    var body: some View {
        NavigationLink {
            CloudSettings()
        } label: {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                SettingsRow("iCloud", "icloud", .blue, summary(at: context.date),
                            warning: !cloud.isSyncing && cloud.status.needsAttention)
            }
        }
        .accessibilityIdentifier("settings.icloud")
    }

    private func summary(at now: Date) -> String {
        if cloud.isSyncing { return "Syncing…" }
        switch cloud.status {
        case .checking: return "Checking…"
        case .signedOut: return "Sign in"
        case .synced:
            guard let date = cloud.lastSuccessfulSync(for: diary) else { return "Synced" }
            guard now.timeIntervalSince(date) >= 60 else { return "Synced just now" }
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .short
            formatter.locale = Locale(identifier: "en_GB")
            return "Synced " + formatter.localizedString(for: date, relativeTo: now)
        default: return cloud.status.description.title
        }
    }
}

private struct CloudSettings: View {
    @EnvironmentObject private var cloud: CloudSync
    @EnvironmentObject private var diary: Diary
    @Environment(\.ainsiTheme) private var theme

    var body: some View {
        let description = cloud.status.description
        let waiting = cloud.retryAfter > .now
        Form {
            Section {
                VStack(spacing: 7) {
                    Image(systemName: cloud.status.needsAttention ? "exclamationmark.icloud" : "icloud")
                        .font(.largeTitle)
                        .foregroundStyle(cloud.status.needsAttention ? theme.warning : Color.blue)
                        .accessibilityHidden(true)
                    Text(cloud.isSyncing ? "Syncing…" : description.title).font(.title2.bold())
                    Text(cloud.isSyncing ? "Checking for changes on your devices." : description.message)
                        .font(.subheadline).foregroundStyle(theme.muted)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                let date = cloud.lastSuccessfulSync(for: diary)
                let timestamp = date?.formatted(date: .abbreviated, time: .shortened) ?? "No sync recorded"
                CardPair {
                    Text("Last successful sync")
                } trailing: {
                    Text(timestamp).font(.subheadline).foregroundStyle(theme.muted)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Last successful sync")
                .accessibilityValue(Text(timestamp))
                .accessibilityIdentifier("settings.icloud.lastSync")
                .listRowBackground(theme.panel)

                if cloud.status != .accountChanged && cloud.status != .signedOut {
                    Button {
                        Task { await cloud.syncNow(diary) }
                    } label: {
                        if cloud.isSyncing {
                            HStack { ProgressView(); Text("Syncing…") }
                        } else {
                            Label(cloud.status == .retrying ? "Try again" : "Sync now", systemImage: "arrow.clockwise")
                                .foregroundStyle(theme.accent)
                        }
                    }
                    .disabled(cloud.isSyncing || waiting || diary.readFailed)
                    .accessibilityIdentifier("settings.icloud.sync")
                    .listRowBackground(theme.panel)
                }
            } footer: {
                if waiting {
                    Text("iCloud has asked Ainsi to wait. Try again after \(cloud.retryAfter.formatted(date: .omitted, time: .standard)).")
                }
            }
            Section("Synced with iCloud") {
                Text("Meals, weight, goals, favourites, saved products, draft text, analysis results and preferred country.")
                    .listRowBackground(theme.panel)
            }
            Section {
                Text("Meal photos, Apple Health imports and sign-in details aren’t synced by Ainsi.")
                    .listRowBackground(theme.panel)
            } header: {
                Text("On this iPhone")
            } footer: {
                Text("Set up Apple Health separately on each iPhone.")
            }
        }
        .settingsPage("iCloud", theme: theme)
    }
}
