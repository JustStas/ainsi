import SwiftUI

extension CloudSync.Status {
    var description: (title: String, message: String) {
        switch self {
        case .checking:
            ("Checking iCloud…", "Waiting for the first check on this iPhone.")
        case .synced:
            ("Diary up to date", "Your diary syncs automatically via iCloud.")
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
                SettingsRow("Sync via iCloud", "icloud", .blue, summary(at: context.date),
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

struct CloudSettings: View {
    @EnvironmentObject private var cloud: CloudSync
    @EnvironmentObject private var diary: Diary
    @Environment(\.ainsiTheme) private var theme

    var body: some View {
        let description = cloud.status.description
        let waiting = cloud.retryAfter > .now
        Form {
            Section {
                VStack(spacing: 7) {
                    OnboardingIcon(icon: cloud.status.needsAttention ? "exclamationmark.icloud.fill" : "icloud.fill",
                                   color: cloud.status.needsAttention ? theme.warning : .blue, size: 54)
                    Text(cloud.isSyncing ? "Syncing…" : description.title).font(.title2.bold())
                    Text(cloud.isSyncing ? "Checking iCloud for changes." : description.message)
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
            Section {
                Text("Meals, drinks, manual weigh-ins, goals, weekly reviews, day labels, favourites, saved products, draft text, analysis results and preferred country.")
                    .listRowBackground(theme.panel)
            } header: {
                Text("Synced via iCloud")
            } footer: {
                Text("Weekly reviews can include dated weights and nutrition summaries from Apple Health.")
            }
            Section {
                Text("Meal photos and sign-in details.")
                    .listRowBackground(theme.panel)
            } header: {
                Text("Excluded from diary sync")
            } footer: {
                Text("Set up Apple Health separately on each iPhone.")
            }
        }
        .settingsPage("Sync via iCloud", theme: theme)
    }
}
