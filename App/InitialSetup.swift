import SwiftUI

struct InitialSetupScreen: View {
    @Binding var themeSelection: ThemeSelection
    let onFinish: (Bool) -> Void

    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var store: Diary
    @ObservedObject private var auth = Auth.shared
    @State private var connection: Connection?

    private enum Connection: String, Identifiable {
        case chatGPT, health, appearance
        var id: Self { self }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Make Ainsi yours")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Everything here is optional. You can also find these choices in Settings.")
                        .foregroundStyle(theme.muted)
                }

                connectionCard("ChatGPT", icon: "viewfinder.circle",
                               detail: "Analyze food from a photo or description using your ChatGPT plan or credits.",
                               action: auth.connected ? "Manage ChatGPT" : "Connect ChatGPT",
                               identifier: "onboarding.chatgpt", destination: .chatGPT)

                if health.available {
                    connectionCard("Apple Health", icon: "heart",
                                   detail: "Import weight and nutrition and choose what to share with Apple Health.",
                                   action: store.healthSettings.enabled ? "Manage Apple Health" : "Configure Apple Health",
                                   identifier: "onboarding.health", destination: .health)
                }
                Button { connection = .appearance } label: {
                    HStack {
                        Label("Appearance", systemImage: "paintpalette")
                            .font(.headline)
                        Spacer()
                        Text(themeSelection.mode.name).foregroundStyle(theme.muted)
                        Image(systemName: "chevron.right").font(.subheadline)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .panel()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("onboarding.appearance")
                Text("Signing in to ChatGPT doesn’t send your meals. You decide separately whether to allow AI analysis.")
                    .font(.footnote).foregroundStyle(theme.muted)
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .clipped()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                SetupAction(title: "Open diary") { onFinish(false) }
                    .accessibilityIdentifier("onboarding.finish")
                Button("Show me around · 3 tips") { onFinish(true) }
                    .font(.body.weight(.medium))
                    .foregroundStyle(theme.accent).frame(minHeight: 44)
                    .accessibilityIdentifier("onboarding.tour")
            }
            .background(theme.bg)
        }
        .foregroundStyle(theme.ink)
        .background(theme.bg.ignoresSafeArea())
        .sheet(item: $connection) { destination in
            switch destination {
            case .chatGPT: LoginScreen()
            case .health: HealthScreen()
            case .appearance:
                NavigationStack {
                    ThemeGallery(appliedTheme: Binding(get: { themeSelection }, set: { newValue in
                        guard themeSelection != newValue else { return }
                        themeSelection = newValue
                        connection = nil
                    }))
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { connection = nil }
                        }
                    }
                }
            }
        }
    }

    private func connectionCard(_ title: LocalizedStringKey, icon: String, detail: LocalizedStringKey,
                                action: LocalizedStringKey, identifier: String, destination: Connection) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .foregroundStyle(theme.muted)
            Button { connection = destination } label: {
                Text(action)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 44)
            }
            .ainsiActionStyle()
            .accessibilityIdentifier(identifier)
        }
        .panel()
    }
}

struct SetupAction: View {
    let title: LocalizedStringKey
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.ainsiTheme) private var theme

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 48)
                .multilineTextAlignment(.center)
                .foregroundStyle(enabled ? theme.bg : theme.ink)
                .background(enabled ? theme.accent : theme.muted.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .frame(maxWidth: 520)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(theme.bg.ignoresSafeArea(edges: .bottom))
    }
}
