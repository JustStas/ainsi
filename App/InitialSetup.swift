import SwiftUI

struct InitialSetupScreen: View {
    let onFinish: () -> Void

    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var health: HealthService
    @ObservedObject private var auth = Auth.shared
    @State private var connection: Connection?

    private enum Connection: String, Identifiable {
        case chatGPT, health
        var id: Self { self }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Set up Ainsi")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Choose what to connect. You can also do this later in Settings.")
                        .foregroundStyle(theme.muted)
                }

                connectionCard("ChatGPT", icon: "viewfinder.circle",
                               detail: "Analyze food from a photo or description using your ChatGPT plan or credits.",
                               action: auth.connected ? "Manage ChatGPT" : "Connect ChatGPT",
                               identifier: "onboarding.chatgpt", destination: .chatGPT)

                if health.available {
                    connectionCard("Apple Health", icon: "heart",
                                   detail: "Import weight and nutrition and choose what to share with Apple Health.",
                                   action: "Configure Apple Health",
                                   identifier: "onboarding.health", destination: .health)
                }
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: onFinish) {
                Text("Open diary")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .ainsiActionStyle(prominent: true)
            .accessibilityIdentifier("onboarding.finish")
            .frame(maxWidth: 520)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(theme.bg)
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
