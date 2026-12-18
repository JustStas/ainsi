import SwiftUI

struct OnboardingIcon: View {
    let icon: String
    let color: Color
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: icon)
            .font(size >= 44 ? .title2.weight(.semibold) : .body.weight(.semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.12), in: Circle())
            .accessibilityHidden(true)
    }
}

struct OnboardingLabel: View {
    let title: String
    let icon: String
    let color: Color
    @Environment(\.ainsiTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            OnboardingIcon(icon: icon, color: color, size: 36)
            Text(title).font(.headline).foregroundStyle(theme.ink)
        }
    }
}

struct OnboardingChoice: View {
    enum State {
        case next, pending, working, done, attention

        static func chatGPT(connected: Bool, signingIn: Bool) -> Self {
            if signingIn { return .working }
            return connected ? .done : .pending
        }

        static func appleHealth(_ status: HealthConnectionStatus) -> Self {
            switch status {
            case .connected: .done
            case .syncing: .working
            case .disconnected, .unavailable: .pending
            case .chooseSource, .checkAccess, .checkSync: .attention
            }
        }

        static func iCloud(_ status: CloudSync.Status, syncing: Bool) -> Self {
            if syncing { return .working }
            switch status {
            case .checking: return .working
            case .synced, .empty: return .done
            case .accountChanged, .signedOut, .retrying: return .attention
            }
        }
    }
    let title: String
    let detail: String
    let icon: String
    let color: Color
    let id: String
    let state: State
    let action: () -> Void
    @Environment(\.ainsiTheme) private var theme

    init(_ title: String, detail: String, icon: String, color: Color, id: String,
         state: State = .next, action: @escaping () -> Void) {
        self.title = title
        self.detail = detail
        self.icon = icon
        self.color = color
        self.id = id
        self.state = state
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                OnboardingIcon(icon: icon, color: color)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).foregroundStyle(theme.ink)
                    Text(detail).font(.subheadline).foregroundStyle(theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                mark.font(.title2.weight(.medium)).accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.panel, in: Theme.panelShape)
            .contentShape(Theme.panelShape)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("onboarding." + id)
        .accessibilityAddTraits(state == .done ? .isSelected : [])
    }

    @ViewBuilder private var mark: some View {
        switch state {
        case .next: Image(systemName: "chevron.right").font(.subheadline.bold()).foregroundStyle(theme.muted)
        case .pending: Image(systemName: "circle").foregroundStyle(theme.muted.opacity(0.55))
        case .working: ProgressView().tint(theme.accent)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.positive)
        case .attention: Image(systemName: "exclamationmark.circle").foregroundStyle(theme.accent)
        }
    }
}

struct InitialSetupScreen: View {
    @Binding var themeSelection: ThemeSelection
    let onFinish: (Bool) -> Void

    @Environment(\.ainsiTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var store: Diary
    @EnvironmentObject private var cloud: CloudSync
    @ObservedObject private var auth = Auth.shared
    @State private var connection: Connection?
    @State private var signingIn = false
    @State private var signInError: String?

    private enum Connection: String, Identifiable {
        case account, health, cloud, appearance, privacy
        var id: Self { self }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Make Ainsi yours")
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("You can skip this step and come back to it in Settings.")
                        .foregroundStyle(theme.muted)
                }
                VStack(spacing: 12) {
                    chatGPT
                    if health.available { appleHealth }
                    iCloud
                    OnboardingChoice("Appearance", detail: themeSelection.surfaceName(system: scheme),
                                     icon: "paintpalette.fill", color: theme.accent, id: "appearance") {
                        connection = .appearance
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text("ChatGPT uses your plan or credits. Sharing meals or photos requires separate permission. Account details stay in Keychain after sign-out.")
                        .font(.footnote).foregroundStyle(theme.muted)
                    Button { connection = .privacy } label: {
                        Label("Privacy Policy", systemImage: "lock.shield")
                            .font(.footnote.weight(.semibold)).frame(minHeight: 44)
                    }
                    .foregroundStyle(theme.accent)
                    .accessibilityIdentifier("chatgpt.privacyPolicy")
                }
                .padding(.horizontal, 4)
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                SetupAction(title: "Open diary") { onFinish(false) }
                    .accessibilityIdentifier("onboarding.finish")
                Button { onFinish(true) } label: {
                    Label("Show me around · 3 tips", systemImage: "map")
                        .font(.body.weight(.medium)).foregroundStyle(theme.accent).frame(minHeight: 44)
                }
                .accessibilityIdentifier("onboarding.tour")
            }
            .background(theme.bg)
        }
        .foregroundStyle(theme.ink)
        .background(theme.bg.ignoresSafeArea())
        .sheet(item: $connection) { destination in
            switch destination {
            case .account: LoginScreen()
            case .health: HealthScreen(closeAfterSetup: true)
            case .privacy: NoticeReader(notice: .privacy)
            case .cloud:
                NavigationStack {
                    CloudSettings()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { connection = nil }.accessibilityIdentifier("onboarding.closeCloud")
                            }
                        }
                }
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

    private var chatGPT: some View {
        let detail = signingIn ? "Signing in…" : auth.connected ? "Connected · Manage account" : "Log meals by photo or text."
        return OnboardingChoice(auth.connected ? "ChatGPT" : "Connect ChatGPT", detail: detail,
                                icon: "bubble.left.and.text.bubble.right.fill", color: theme.positive, id: "chatgpt",
                                state: .chatGPT(connected: auth.connected, signingIn: signingIn)) {
            if auth.connected { connection = .account } else { connectChatGPT() }
        }
        .disabled(auth.busy || signingIn)
        .sensoryFeedback(.success, trigger: auth.connected) { _, connected in connected }
        .alert("Couldn’t connect ChatGPT", isPresented: Binding(
            get: { signInError != nil }, set: { if !$0 { signInError = nil } }
        )) {
            Button("Try again") { connectChatGPT() }
            if !auth.accounts.isEmpty || auth.hasPendingRegistration {
                Button("Choose account") { connection = .account }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(signInError ?? "")
        }
    }

    private func connectChatGPT() {
        guard !signingIn, !auth.busy, !auth.connected else { return }
        signingIn = true
        signInError = nil
        Task { @MainActor in
            defer { signingIn = false }
            do {
                // The result controls the legacy welcome alert. Credentials in
                // Auth, not the alert flag, determine whether the row is checked.
                _ = try await auth.signIn(previous: auth.active)
            } catch is CancellationError {
                return
            } catch let failure as AuthFailure {
                signInError = failure.message
            } catch {
                signInError = "Check your internet connection and try again."
            }
        }
    }

    private var appleHealth: some View {
        let status = health.connectionStatus(for: store)
        return OnboardingChoice(status == .disconnected ? "Set up Apple Health" : "Apple Health",
                                detail: status == .disconnected ? "Choose what to import and share." : status.title,
                                icon: "heart.fill", color: theme.protein, id: "health",
                                state: .appleHealth(status)) {
            connection = .health
        }
    }

    private var iCloud: some View {
        let detail = cloud.isSyncing ? "Syncing…" : cloud.status.description.title
        return OnboardingChoice("Sync via iCloud", detail: detail, icon: "icloud.fill",
                                color: .blue, id: "icloud",
                                state: .iCloud(cloud.status, syncing: cloud.isSyncing)) {
            connection = .cloud
        }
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
