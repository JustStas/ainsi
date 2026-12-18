import SwiftUI

extension URL {
    static let ainsiCalculations = URL(string: "https://github.com/JustStas/ainsi/blob/main/CALCULATIONS.md")!
    static let ainsiPrivacyPolicy = URL(string: "https://github.com/JustStas/ainsi/blob/main/PRIVACY.md")!
}

struct AnalysisConsentSheet: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var background = false
    var analyzing = true
    let onAllow: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Send meal details to OpenAI?")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text("I agree to send my meal details to OpenAI for nutrition estimates, including any health information these details reveal.")
                Text("This can include text, selected photos, food labels, restaurant and region, saved instructions, product details and corrections with earlier comments. Analysis may use web search.")
                Text("AI can get ingredients or portions wrong. Check results before saving. Requests use your ChatGPT allowance or eligible credits.")
                    .font(.subheadline.weight(.medium))
                Toggle("Finish analyses in the background using my ChatGPT plan", isOn: $background)
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("consent.background")
                VStack(alignment: .leading, spacing: 0) {
                    Text("This also covers future analyses. Withdraw permission anytime in Settings → ChatGPT.")
                        .font(.footnote).foregroundStyle(theme.muted)
                    Link("OpenAI Privacy Policy", destination: URL(string: "https://openai.com/policies/privacy-policy/")!)
                        .font(.subheadline.weight(.medium)).foregroundStyle(theme.accent)
                        .frame(minHeight: 44)
                    Link("Ainsi Privacy Policy", destination: .ainsiPrivacyPolicy)
                        .font(.subheadline.weight(.medium)).foregroundStyle(theme.accent)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("consent.privacyPolicy")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.top, 28)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 12) {
                Button("Cancel", role: .cancel) { dismiss() }
                    .ainsiActionStyle()
                    .accessibilityIdentifier("consent.cancel")
                Button {
                    AnalysisConsent.shared.allow(background: background)
                    dismiss()
                    onAllow()
                } label: {
                    Text(analyzing ? "Allow and analyze" : "Allow")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                }
                .ainsiActionStyle(prominent: true)
                .accessibilityIdentifier("consent.allow")
            }
            .controlSize(.large)
            .frame(maxWidth: 520)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(theme.bg)
        }
        .background(theme.bg)
        .foregroundStyle(theme.ink)
        .tint(theme.accent)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(670), .large])
        .presentationDragIndicator(.visible)
    }
}

private struct AnalysisConsentSettings: View {
    let connected: Bool
    @Environment(\.ainsiTheme) private var theme
    @ObservedObject private var consent = AnalysisConsent.shared
    @State private var requesting = false

    var body: some View {
        Section {
            Toggle("Send meal details to OpenAI", isOn: Binding(
                get: { consent.allowed },
                set: { enabled in
                    if enabled { requesting = true }
                    else { consent.revoke() }
                }
            ))
            .disabled(!connected && !consent.allowed)
            .accessibilityIdentifier("settings.consent")
            Toggle("Finish analyses in the background", isOn: Binding(
                get: { consent.background },
                set: { consent.setBackground($0) }
            ))
            .disabled(!consent.allowed)
            .accessibilityIdentifier("settings.background")
        } header: {
            Text("Analysis permissions")
        } footer: {
            Text("Background analysis uses your ChatGPT plan even after you leave Ainsi. You can always log food manually.")
        }
        .listRowBackground(theme.panel)
        .sheet(isPresented: $requesting) { AnalysisConsentSheet(analyzing: false) {} }
    }
}

struct LoginScreen: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var auth = Auth.shared
    @State private var error: String?
    @State private var welcome = false
    #if targetEnvironment(simulator)
    @State private var copied = false
    #endif

    var embedded = false
    @State private var confirmingSignOut = false

    var body: some View {
        Group {
            if embedded {
                account.navigationBarBackButtonHidden(auth.busy)
            } else {
                NavigationStack {
                    account.toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }.disabled(auth.busy)
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled(auth.busy)
        .alert("ChatGPT connected", isPresented: $welcome) {
            Button("Continue") { dismiss() }
        } message: {
            Text("AI requests use your ChatGPT plan. Manage your usage limits in ChatGPT settings.")
        }
        .confirmationDialog("Sign out of ChatGPT?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { act { try await auth.signOut() } }
        } message: {
            Text("Your diary stays on this iPhone. Meal analysis will pause until you sign in again.")
        }
    }

    private var account: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: auth.connected ? "checkmark.seal.fill" : "person.crop.circle")
                        .font(.largeTitle)
                        .foregroundStyle(theme.accent)
                        .accessibilityHidden(true)
                    Text(auth.connected ? "ChatGPT connected" : "Connect ChatGPT").font(.title2.bold())
                    Text("Analysis and web searches use your ChatGPT plan or credits.")
                        .font(.subheadline).foregroundStyle(theme.muted)
                    Text("Ainsi stores sign-in tokens in this iPhone’s Keychain. Account identifiers and email stay here after sign-out for easier sign-in.")
                        .font(.footnote).foregroundStyle(theme.muted)
                    Link("Privacy Policy", destination: .ainsiPrivacyPolicy)
                        .frame(minHeight: 44)
                        .foregroundStyle(theme.accent)
                        .accessibilityIdentifier("chatgpt.privacyPolicy")
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                if let current = auth.active {
                    Text(label(current)).font(.subheadline.weight(.medium))
                }
                if auth.connected, let current = auth.active {
                    Button("Sign in again") { signIn(current) }
                    Button("Sign out", role: .destructive) { confirmingSignOut = true }
                } else {
                    Button { signIn(auth.active) } label: {
                        Text("Continue with ChatGPT")
                            .font(.headline)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(.black)
                    .accessibilityIdentifier("chatgpt-login")
                }
            } footer: {
                Text("Analysis sends your description, selected photos, restaurant details and region to OpenAI. Switching accounts keeps the same diary.")
            }
            .disabled(auth.busy)
            .listRowBackground(theme.panel)

            if auth.busy { ProgressView("Please wait…").listRowBackground(theme.panel) }
            if let error {
                Text(error).foregroundStyle(.red).font(.subheadline)
                    .listRowBackground(theme.panel)
            }
            if embedded {
                AnalysisConsentSettings(connected: auth.connected)
                ChatGPTConnectionTest()
            }
            if !auth.accounts.isEmpty || auth.hasPendingRegistration {
                Section("Accounts") {
                    ForEach(auth.accounts.filter { $0.id != auth.active?.id }) { item in
                        Button(label(item)) { signIn(item) }
                    }
                    if auth.hasPendingRegistration && auth.active != nil {
                        Button("Resume sign-in") { signIn(nil) }
                    }
                    Button("Add a ChatGPT account") { signIn(nil, startNew: true) }
                }
                .listRowBackground(theme.panel)
                .disabled(auth.busy)
            }
            #if targetEnvironment(simulator)
            if embedded { macSignIn.listRowBackground(theme.panel) }
            #endif
            Link("ChatGPT usage and settings", destination: URL(string: "https://chatgpt.com/#settings/Usage")!)
                .listRowBackground(theme.panel)
        }
        .settingsPage(embedded ? "ChatGPT" : "Account", theme: theme)
    }

    #if targetEnvironment(simulator)
    @ViewBuilder
    private var macSignIn: some View {
        if let url = auth.macSignInURL {
            VStack(alignment: .leading, spacing: 12) {
                Text("Sign in on Mac").font(.headline)
                Text("Open the link in a browser on this Mac. Keep the link private and leave Ainsi open until sign-in is complete.")
                    .font(.subheadline)
                Button(copied ? "Copy again" : "Copy link") {
                    UIPasteboard.general.setItems([["public.utf8-plain-text": url.absoluteString]],
                                                  options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                    copied = true
                }
                .accessibilityIdentifier("copy-mac-login")
                Button("Cancel sign-in", role: .cancel) { auth.cancelMacSignIn() }
            }
        } else {
            Button("Sign in using a Mac browser") {
                copied = false
                signIn(auth.hasPendingRegistration ? nil : auth.active, onMac: true)
            }
            .accessibilityIdentifier("mac-login")
            .disabled(auth.busy)
        }
    }
    #endif

    private func label(_ account: Registration) -> String {
        (account.email ?? "Account") + " · " + String(account.client.suffix(6))
    }

    private func act(_ work: @escaping @MainActor () async throws -> Void) {
        error = nil
        Task { @MainActor in
            do { try await work() }
            catch is CancellationError { }
            catch let failure as AuthFailure { error = failure.message }
            catch { self.error = "Could not connect to ChatGPT. Check your internet connection and try again." }
        }
    }

    private func signIn(_ previous: Registration?, startNew: Bool = false, onMac: Bool = false) {
        act {
            welcome = try await auth.signIn(previous: previous, startNew: startNew, onMac: onMac)
            if !welcome { dismiss() }
        }
    }
}
