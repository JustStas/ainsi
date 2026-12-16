import SwiftUI

struct InitialSetupScreen: View {
    let onBack: () -> Void
    let onFinish: () -> Void

    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var store: Diary
    @ObservedObject private var auth = Auth.shared
    @State private var connection: Connection?

    private enum Connection: String, Identifiable {
        case chatGPT, health
        var id: Self { self }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Button(action: onBack) {
                        Label("Theme", systemImage: "chevron.left")
                            .frame(minHeight: 44)
                    }
                    .foregroundStyle(theme.accent)
                    .accessibilityIdentifier("onboarding.back")
                    Spacer()
                    Text("2 of 2").font(.subheadline).foregroundStyle(theme.muted)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Set up Ainsi")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Connections are optional. You can log food manually and connect later in Settings.")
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
                Link("Privacy Policy", destination: .ainsiPrivacyPolicy)
                    .foregroundStyle(theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("onboarding.privacyPolicy")
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .clipped()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SetupAction(title: "Open diary", action: onFinish)
                .accessibilityIdentifier("onboarding.finish")
        }
        .foregroundStyle(theme.ink)
        .background(theme.bg.ignoresSafeArea())
        .sheet(item: $connection) { destination in
            switch destination {
            case .chatGPT: LoginScreen()
            case .health: HealthScreen()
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
    var busy = false
    let action: () -> Void
    @Environment(\.ainsiTheme) private var theme

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .opacity(busy ? 0 : 1)
                .frame(maxWidth: .infinity, minHeight: 48)
                .overlay { if busy { ProgressView().tint(theme.bg) } }
                .foregroundStyle(theme.bg)
                .background(theme.accent, in: Capsule())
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
