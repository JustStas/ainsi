import SwiftUI

struct LoginScreen: View {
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
                            .font(.system(size: 38))
                            .foregroundStyle(Theme.accent)
                        Text(auth.connected ? "ChatGPT подключён" : "Распознавание еды")
                            .font(.title2.bold())
                        Text("Анализ фото и поиск в интернете используют лимит вашего плана ChatGPT или баланс кредитов.")
                            .foregroundStyle(Theme.muted)
                        if auth.connected, let current = auth.active {
                            Text(label(current)).font(.subheadline.weight(.medium))
                            HStack {
                                Button("Войти заново") { signIn(current) }
                                Spacer()
                                Button("Выйти", role: .destructive) {
                                    act { try await auth.signOut() }
                                }
                            }
                        } else {
                            if let current = auth.active { Text(label(current)).font(.subheadline) }
                            Button { signIn(auth.active) } label: {
                                Text("Continue with ChatGPT")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 15)
                                    .background(.black, in: Capsule())
                                    .foregroundStyle(.white)
                            }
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
                                Button("Продолжить незавершённый вход") { signIn(nil) }
                            }
                            Button("Добавить аккаунт ChatGPT") { signIn(nil, startNew: true) }
                        }.frame(maxWidth: .infinity, alignment: .leading).panel().disabled(auth.busy)
                    }
                    if auth.busy { ProgressView("Подождите…") }
                    if let error { Text(error).foregroundStyle(.red).font(.subheadline) }
                    Text("При анализе в OpenAI отправятся выбранное изображение, ваш комментарий и сведения о ресторане и регионе. Дневник остаётся на устройстве и общий для всех подключённых аккаунтов.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                    Link("Лимиты и настройки ChatGPT", destination: URL(string: "https://chatgpt.com/#settings/Usage")!)
                        .font(.subheadline)
                }
                .padding(20)
            }
            .foregroundStyle(Theme.ink)
            .background(Theme.bg)
            .tint(Theme.accent)
            .navigationTitle("Аккаунт")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }.disabled(auth.busy)
                }
            }
            .alert("ChatGPT подключён", isPresented: $welcome) {
                Button("Продолжить") { dismiss() }
            } message: {
                Text("Запросы ИИ используют ваш план ChatGPT. Управлять лимитами можно в настройках ChatGPT.")
            }
        }
        .interactiveDismissDisabled(auth.busy)
    }

    #if targetEnvironment(simulator)
    @ViewBuilder
    private var macSignIn: some View {
        if let url = auth.macSignInURL {
            VStack(alignment: .leading, spacing: 12) {
                Text("Вход на Mac").font(.headline)
                Text("Откройте ссылку в браузере на этом Mac. Не пересылайте её. Оставьте Ритм на экране до завершения входа.")
                    .font(.subheadline)
                Button(copied ? "Скопировать ещё раз" : "Скопировать ссылку") {
                    UIPasteboard.general.setItems([["public.utf8-plain-text": url.absoluteString]],
                                                  options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                    copied = true
                }
                .accessibilityIdentifier("copy-mac-login")
                Button("Отменить вход", role: .cancel) { auth.cancelMacSignIn() }
            }.panel()
        } else {
            Button("Войти через браузер Mac") {
                copied = false
                signIn(auth.hasPendingRegistration ? nil : auth.active, onMac: true)
            }
            .accessibilityIdentifier("mac-login")
            .disabled(auth.busy)
        }
    }
    #endif

    private func label(_ account: Registration) -> String {
        (account.email ?? "Аккаунт") + " · " + String(account.client.suffix(6))
    }

    private func act(_ work: @escaping @MainActor () async throws -> Void) {
        error = nil
        Task { @MainActor in
            do { try await work() }
            catch is CancellationError { }
            catch let failure as AuthFailure { error = failure.message }
            catch { self.error = "Не удалось подключиться к ChatGPT. Проверьте соединение и повторите попытку." }
        }
    }

    private func signIn(_ previous: Registration?, startNew: Bool = false, onMac: Bool = false) {
        act {
            welcome = try await auth.signIn(previous: previous, startNew: startNew, onMac: onMac)
            if !welcome { dismiss() }
        }
    }
}
