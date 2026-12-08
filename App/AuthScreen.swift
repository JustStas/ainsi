import SwiftUI

struct LoginScreen: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var auth = Auth.shared
    @State private var error: String?
    @State private var welcome = false
    #if targetEnvironment(simulator)
    @State private var copied = false
    #endif

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 14) {
                        Image(systemName: auth.connected ? "checkmark.seal.fill" : "viewfinder.circle.fill")
                            .font(.largeTitle).accessibilityHidden(true)
                            .foregroundStyle(theme.accent)
                        Text(auth.connected ? "ChatGPT connected" : "Food analysis")
                            .font(.title2.bold())
                        Text("Analysis and web searches use your ChatGPT plan or credits.")
                            .foregroundStyle(theme.muted)
                        if auth.connected, let current = auth.active {
                            Text(label(current)).font(.subheadline.weight(.medium))
                            CardPair {
                                Button("Sign in again") { signIn(current) }
                            } trailing: {
                                Button("Sign out", role: .destructive) {
                                    act { try await auth.signOut() }
                                }
                            }
                        } else {
                            if let current = auth.active { Text(label(current)).font(.subheadline) }
                            Button { signIn(auth.active) } label: {
                                Text("Continue with ChatGPT")
                                    .font(.headline)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity)
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.roundedRectangle(radius: 18))
                            .controlSize(.large)
                            .tint(.black)
                            .accessibilityIdentifier("chatgpt-login")
                        }
                    }
                    .panel()
                    .disabled(auth.busy)
                    #if targetEnvironment(simulator)
                    macSignIn
                    #endif
                    if !auth.accounts.isEmpty || auth.hasPendingRegistration {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(auth.accounts.filter { $0.id != auth.active?.id }) { item in
                                Button(label(item)) { signIn(item) }
                            }
                            if auth.hasPendingRegistration && auth.active != nil {
                                Button("Resume sign-in") { signIn(nil) }
                            }
                            Button("Add a ChatGPT account") { signIn(nil, startNew: true) }
                        }.frame(maxWidth: .infinity, alignment: .leading).panel().disabled(auth.busy)
                    }
                    if auth.busy { ProgressView("Please wait…") }
                    if let error { Text(error).foregroundStyle(.red).font(.subheadline) }
                    Text("Analysis sends your description, selected photos, restaurant details and region to OpenAI. Switching accounts keeps the same diary.")
                        .font(.footnote).foregroundStyle(theme.muted)
                    Link("ChatGPT usage and settings", destination: URL(string: "https://chatgpt.com/#settings/Usage")!)
                        .font(.subheadline)
                }
                .padding(20)
            }
            .foregroundStyle(theme.ink)
            .background(theme.bg)
            .tint(theme.accent)
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.disabled(auth.busy)
                }
            }
            .alert("ChatGPT connected", isPresented: $welcome) {
                Button("Continue") { dismiss() }
            } message: {
                Text("AI requests use your ChatGPT plan. Manage your usage limits in ChatGPT settings.")
            }
        }
        .interactiveDismissDisabled(auth.busy)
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
            }.panel()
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
