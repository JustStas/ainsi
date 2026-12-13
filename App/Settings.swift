import SwiftUI
import UIKit

struct SettingsScreen: View {
    @Binding var selection: ThemeSelection
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @EnvironmentObject private var store: Diary
    @EnvironmentObject private var health: HealthService
    @ObservedObject private var auth = Auth.shared
    @AppStorage(FoodAnalysisPreferences.modelKey) private var analysisModel = ""
    @AppStorage("foodRegion") private var country = "GB"
    @AppStorage("progressChangesFirst") private var changesFirst = false
    @State private var detail: Detail?
    @Environment(\.colorScheme) private var scheme

    private enum Detail: String, Identifiable {
        case health, account, country
        var id: Self { self }
    }

    private var healthStatus: String {
        if !health.available { return "Unavailable" }
        if !store.healthSettings.enabled { return "Not connected" }
        if store.needsHealthNutritionSource { return "Choose source" }
        return health.needsWriteAccess ? "Check access" : "Connected"
    }

    var body: some View {
        List {
            Section("Appearance") {
                NavigationLink {
                    ThemeGallery(appliedTheme: $selection)
                } label: {
                    row("Theme", icon: "paintpalette", value: selection.surfaceName(system: scheme))
                }
                .accessibilityIdentifier("settings.theme")
                .listRowBackground(theme.panel)

                Picker("Below weight in Progress", selection: $changesFirst) {
                    Text("Energy balance").tag(false)
                    Text("Weight changes").tag(true)
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("settings.progress.order")
                .listRowBackground(theme.panel)
            }

            Section("Connections") {
                Button { detail = .health } label: {
                    row("Apple Health", icon: "heart", value: healthStatus)
                }
                .accessibilityIdentifier("settings.health")
                .listRowBackground(theme.panel)

                Button { detail = .account } label: {
                    row("Account", icon: "person.crop.circle", value: auth.connected ? "Connected" : "Signed out")
                }
                .accessibilityIdentifier("settings.account")
                .listRowBackground(theme.panel)

                Label(store.cloudStatus, systemImage: "icloud")
                    .font(.subheadline)
                    .foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.icloud")
                    .listRowBackground(theme.panel)
            }

            Section {
                Button { detail = .country } label: {
                    row("Preferred country", icon: "globe", value: RegionPicker.name(country))
                }
                .accessibilityIdentifier("settings.country")
                .listRowBackground(theme.panel)

                NavigationLink {
                    FoodModelSettings()
                } label: {
                    row("Model settings", icon: "sparkles",
                        value: analysisModel.isEmpty ? "Automatic" : FoodAnalysisPreferences.modelName(analysisModel))
                }
                .accessibilityIdentifier("settings.model")
                .listRowBackground(theme.panel)

                BarcodeAnalysisPreference(showsPanel: false)
                    .foregroundStyle(theme.ink)
                    .listRowBackground(theme.panel)
            } header: {
                Text("Food analysis")
            }

            Section {
                Link(destination: URL(string: "https://t.me/+2U5n1B-C5NBiZWQy")!) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            Image("TelegramLogo")
                                .accessibilityHidden(true)
                            if !textSize.isAccessibilitySize { telegramTitle }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right")
                                .font(.subheadline)
                                .foregroundStyle(theme.muted)
                                .accessibilityHidden(true)
                        }
                        if textSize.isAccessibilitySize { telegramTitle }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("settings.telegram")
                .listRowBackground(theme.panel)

                ShareDiagnosticsButton()
                    .accessibilityIdentifier("settings.diagnostics")
                    .listRowBackground(theme.panel)
            } header: {
                Text("Feedback")
            } footer: {
                Text("Diagnostics for the last 20 analysis attempts and connection tests stay on this iPhone until you share them. They exclude meal and account details.")
            }

            Section {
                externalLink("GitHub", destination: URL(string: "https://github.com/JustStas/ainsi")!) {
                    Image("GitHubLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 22, height: 22)
                }
                .accessibilityIdentifier("settings.github")

                externalLink("Privacy Policy", destination: URL(string: "https://github.com/JustStas/ainsi/blob/main/PRIVACY.md")!) {
                    Image(systemName: "hand.raised").foregroundStyle(theme.accent)
                }
                .accessibilityIdentifier("settings.privacyPolicy")

                Text("[Food Icon Pack Classic](https://foodiconpack.com) by Michael Bollin · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Icons resized and tinted for Ainsi.")
                    .font(.footnote).foregroundStyle(theme.muted)
                    .listRowBackground(theme.panel)
            } header: {
                Text("About")
            } footer: {
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                   let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                    Text(verbatim: "Ainsi \(version) (\(build))")
                        .accessibilityIdentifier("settings.version")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .tint(theme.accent)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
                    .accessibilityIdentifier("settings.close")
            }
        }
        .sheet(item: $detail) { detail in
            Group {
                switch detail {
                case .health: HealthScreen()
                case .account: LoginScreen()
                case .country: RegionPicker { country = $0 }
                }
            }
            .preferredColorScheme(selection.mode.override)
        }
    }

    private var telegramTitle: some View {
        Text("Join Ainsi Beta on Telegram")
            .foregroundStyle(theme.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func externalLink<Icon: View>(_ title: LocalizedStringKey, destination: URL, @ViewBuilder icon: () -> Icon) -> some View {
        Link(destination: destination) {
            HStack {
                Label {
                    Text(title).foregroundStyle(theme.ink)
                } icon: {
                    icon().accessibilityHidden(true)
                }
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.subheadline)
                    .foregroundStyle(theme.muted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .listRowBackground(theme.panel)
    }

    private func row(_ title: LocalizedStringKey, icon: String, value: String) -> some View {
        LabeledContent {
            Text(value).foregroundStyle(theme.muted)
        } label: {
            Label {
                Text(title).foregroundStyle(theme.ink)
            } icon: {
                Image(systemName: icon).foregroundStyle(theme.accent)
            }
        }
        .frame(minHeight: 44)
    }
}

private struct ShareDiagnosticsButton: View {
    @Environment(\.ainsiTheme) private var theme
    @State private var diagnostics: DiagnosticReport?

    var body: some View {
        Button { diagnostics = DiagnosticReport() } label: {
            Label {
                Text("Share diagnostics").foregroundStyle(theme.ink)
            } icon: {
                Image(systemName: "square.and.arrow.up").foregroundStyle(theme.accent)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .sheet(item: $diagnostics) { DiagnosticShareSheet(report: $0) }
    }
}

struct ThemeGallery: View {
    private let onContinue: (() -> Void)?
    @Binding var appliedTheme: ThemeSelection
    @State private var draft: ThemeSelection
    @State private var applying = false
    @State private var failure: String?
    @Environment(\.colorScheme) private var scheme

    init(appliedTheme: Binding<ThemeSelection>, onContinue: (() -> Void)? = nil) {
        self.onContinue = onContinue
        _appliedTheme = appliedTheme
        _draft = State(initialValue: appliedTheme.wrappedValue)
    }

    // A forced window appearance can differ from the system style being previewed.
    private var systemScheme: ColorScheme {
        guard appliedTheme.mode != .system,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) else { return scheme }
        return scene.traitCollection.userInterfaceStyle == .dark ? .dark : .light
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10), count: 4)
    }

    var body: some View {
        let palette = draft.palette(system: systemScheme)
        if onContinue != nil {
            GeometryReader { bounds in
                editor(palette, compact: bounds.size.height < 670)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                SetupAction(title: "Continue", busy: applying, action: apply)
                    .accessibilityIdentifier("onboarding.continue")
                    .disabled(applying)
                    .environment(\.ainsiTheme, palette)
            }
            .preferredColorScheme(draft.mode.override)
        } else {
            editor(palette)
                .toolbarBackground(palette.bg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarColorScheme(palette.heroAppearance, for: .navigationBar)
                .navigationTitle("Theme")
                .navigationBarTitleDisplayMode(.inline)
                .navigationBarBackButtonHidden(applying)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(action: apply) {
                            if applying { ProgressView() }
                            else { Image(systemName: "checkmark") }
                        }
                        .accessibilityLabel("Apply theme")
                        .accessibilityIdentifier("settings.theme.apply")
                        .disabled(applying || draft == appliedTheme)
                    }
                }
                .tint(palette.accent)
        }
    }

    private func editor(_ palette: Theme, compact: Bool = false) -> some View {
        let sectionSpacing: CGFloat = onContinue == nil ? 22 : (compact ? 10 : 16)
        return ScrollView {
            VStack(alignment: .leading, spacing: sectionSpacing) {
                if onContinue != nil {
                    HStack {
                        Text("Choose your theme").font(.title2.bold())
                        Spacer()
                        Text("1 of 2").font(.subheadline).foregroundStyle(palette.muted)
                    }
                }
                ThemeSample(palette: palette, compact: compact)
                VStack(alignment: .leading, spacing: compact ? 7 : 12) {
                    CardPair {
                        Text("Background").font(.headline)
                    } trailing: {
                        Text("\(draft.background.lightName) / \(draft.background.darkName)")
                            .font(.subheadline).foregroundStyle(palette.muted)
                    }
                    LazyVGrid(columns: columns, spacing: compact ? 6 : 10) {
                        ForEach(ThemeBackground.allCases) { pair in
                            option(pair.name, selected: draft.background == pair, palette: palette, compact: compact) {
                                draft.background = pair
                            } artwork: {
                                HStack(spacing: 0) {
                                    pair.palette(for: .light, accent: draft.icon).bg
                                    pair.palette(for: .dark, accent: draft.icon).bg
                                }
                                .frame(width: 36, height: 36)
                                .clipShape(Circle())
                                .overlay { Circle().strokeBorder(palette.ink.opacity(0.18)) }
                            }
                            .accessibilityIdentifier("settings.theme.background." + pair.rawValue)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: compact ? 7 : 12) {
                    Text("Accents & App Icon").font(.headline)
                    LazyVGrid(columns: columns, spacing: compact ? 6 : 10) {
                        ForEach(AppIconChoice.allCases) { choice in
                            option(choice.rawValue, selected: draft.icon == choice, palette: palette, compact: compact) {
                                draft.icon = choice
                            } artwork: {
                                Image(choice.previewName).resizable().scaledToFit()
                                    .frame(width: 44, height: 44)
                            }
                            .disabled(!UIApplication.shared.supportsAlternateIcons && choice != appliedTheme.icon)
                            .accessibilityIdentifier("settings.appIcon." + choice.rawValue.lowercased())
                        }
                    }
                }
                VStack(alignment: .leading, spacing: compact ? 6 : 10) {
                    Text("Appearance").font(.headline)
                    Picker("Appearance", selection: $draft.mode) {
                        ForEach(ThemeMode.allCases) { mode in Text(mode.name).tag(mode) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.theme.mode")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, compact ? 6 : 14)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .foregroundStyle(palette.ink)
            .environment(\.colorScheme, palette.heroAppearance)
        }
        .clipped()
        .background(palette.bg.ignoresSafeArea())
        .disabled(applying)
        .interactiveDismissDisabled(applying)
        .alert("Couldn’t change the app icon", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func option<Artwork: View>(_ name: String, selected: Bool, palette: Theme, compact: Bool,
                                       action: @escaping () -> Void, @ViewBuilder artwork: () -> Artwork) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                artwork()
                    .overlay(alignment: .bottomTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 16, weight: .bold))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(palette.bg, palette.accent)
                                .background(palette.bg, in: Circle())
                                .offset(x: 5, y: 2)
                        }
                    }
                Text(name).font(.caption.weight(.medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, compact ? 5 : 9)
            .background(palette.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 16).strokeBorder(palette.accent, lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(name))
        .accessibilityValue(selected ? Text("Selected") : Text(""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func apply() {
        guard !applying else { return }
        let requested = draft
        guard requested.icon != .current else {
            appliedTheme = requested
            onContinue?()
            return
        }
        applying = true
        UIApplication.shared.setAlternateIconName(requested.icon.alternateName) { error in
            Task { @MainActor in
                // The icon can change even when iOS fails to display its confirmation.
                let actual = AppIconChoice.current
                if actual == requested.icon {
                    appliedTheme = requested
                    onContinue?()
                } else {
                    draft.icon = actual
                    appliedTheme.icon = actual
                    let error = error as NSError?
                    let busy = error?.domain == NSPOSIXErrorDomain && error?.code == Int(POSIXErrorCode.EAGAIN.rawValue)
                    failure = busy ? "iOS is busy changing the icon. Try again in a moment." : "Please try again."
                }
                applying = false
            }
        }
    }
}

private struct ThemeSample: View {
    let palette: Theme
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(1910, format: .number).font(.system(.title, design: .rounded, weight: .bold))
                Text("of \(2400.formatted()) kcal").font(.subheadline).foregroundStyle(palette.accent)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                nutrient("Protein", value: 136, target: 155, role: \.protein)
                nutrient("Fat", value: 72, target: 85, role: \.fat)
                nutrient("Carbs", value: 177, target: 240, role: \.carbs)
                nutrient("Fibre", value: 27, target: 30, role: \.fibre)
            }
        }
        .foregroundStyle(palette.heroInk)
        .padding(compact ? 12 : 16)
        .background(LinearGradient(colors: [palette.hero, palette.heroEnd],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: Theme.panelShape)
        .overlay { Theme.panelShape.strokeBorder(palette.cardOutline) }
    }

    private func nutrient(_ title: LocalizedStringKey, value: Int, target: Int, role: KeyPath<Theme, Color>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(title).font(.caption.weight(.medium))
                Spacer(minLength: 0)
                Text("\(value) / \(target) g").font(.caption.monospacedDigit())
            }
            ProgressView(value: Double(value), total: Double(target)).tint(palette[keyPath: role])
        }
        .padding(9)
        .background(palette.macroFill(for: role), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct FoodModelSettings: View {
    @Environment(\.ainsiTheme) private var theme
    @ObservedObject private var auth = Auth.shared
    @AppStorage(FoodAnalysisPreferences.modelKey) private var model = ""
    @AppStorage(FoodAnalysisPreferences.effortKey) private var effort = ""
    @AppStorage(FoodAnalysisPreferences.instructionsKey) private var instructions = ""
    @AppStorage(FoodAnalysisPreferences.searchKey) private var search = "auto"
    @State private var catalog: [String]?
    @State private var loading = false
    @State private var loadFailed = false
    @State private var refresh = 0
    @State private var testID: UUID?
    @State private var testResult: TestResult?

    private enum TestResult {
        case success(String)
        case failure(String)
    }

    private var effectiveModel: String? {
        if !model.isEmpty { return model }
        return Analyzer.automaticModel(in: catalog ?? [])
    }

    private var efforts: [String] {
        effectiveModel.map(FoodAnalysisPreferences.efforts(for:)) ?? []
    }

    private var effortSelection: Binding<String> {
        Binding(get: { efforts.contains(effort) ? effort : "" }, set: { effort = $0 })
    }

    private var connectionTest: some View {
        Section {
            Button {
                guard testID == nil, auth.connected else { return }
                testResult = nil
                testID = UUID()
            } label: {
                HStack {
                    Label(testID == nil ? "Test connection" : "Testing connection…", systemImage: "network")
                    Spacer()
                    if testID != nil { ProgressView().accessibilityHidden(true) }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .disabled(!auth.connected || testID != nil)
            .accessibilityIdentifier("modelSettings.testConnection")
            .listRowBackground(theme.panel)

            if let testResult {
                switch testResult {
                case .success(let name):
                    Label("\(name) replied “OK”.", systemImage: "checkmark.circle")
                        .font(.subheadline)
                        .accessibilityIdentifier("modelSettings.connectionResult")
                        .listRowBackground(theme.panel)
                case .failure(let message):
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("modelSettings.connectionResult")
                        .listRowBackground(theme.panel)
                    ShareDiagnosticsButton()
                        .accessibilityIdentifier("modelSettings.diagnostics")
                        .listRowBackground(theme.panel)
                }
            }
        } footer: {
            if auth.connected {
                Text("Asks the model to reply “OK”. This uses your ChatGPT plan and sends no meal data or additional instructions.")
            } else {
                Text("Sign in to ChatGPT in Settings → Account to test the connection.")
            }
        }
    }

    private func resetTest() {
        testID = nil
        testResult = nil
    }

    var body: some View {
        Form {
            Section {
                Picker("Model", selection: $model) {
                    Text("Automatic").tag("")
                    if !model.isEmpty && !(catalog ?? []).contains(model) {
                        Text(FoodAnalysisPreferences.modelName(model)).tag(model)
                    }
                    ForEach(catalog ?? [], id: \.self) { slug in
                        Text(FoodAnalysisPreferences.modelName(slug)).tag(slug)
                    }
                }
                .accessibilityIdentifier("modelSettings.model")
                .listRowBackground(theme.panel)
                if loading {
                    ProgressView("Loading models…").listRowBackground(theme.panel)
                } else if loadFailed {
                    Button("Retry loading models") { refresh += 1 }.listRowBackground(theme.panel)
                }
                Picker("Reasoning effort", selection: effortSelection) {
                    Text("Model default").tag("")
                    ForEach(efforts, id: \.self) { value in
                        Text(value == "xhigh" ? "Extra high" : value.capitalized).tag(value)
                    }
                }
                .accessibilityIdentifier("modelSettings.effort")
                .disabled(efforts.isEmpty)
                .listRowBackground(theme.panel)
            } footer: {
                if !auth.connected {
                    Text("Connect your ChatGPT account to see available models.")
                } else if let catalog, let automatic = Analyzer.automaticModel(in: catalog) {
                    if !model.isEmpty && !catalog.contains(model) {
                        Text("Your selected model is unavailable. Choose another model or Automatic.")
                    } else {
                        Text("Automatic currently uses \(FoodAnalysisPreferences.modelName(automatic)) for photos. Higher reasoning effort can take longer.")
                    }
                } else if catalog?.isEmpty == true {
                    Text("Your account has no models available for photo analysis.")
                }
                Text("These settings apply to meal analysis and corrections. “Fill missing nutrients” selects its own model and skips web search and additional instructions.")
            }

            connectionTest

            Section {
                TextEditor(text: $instructions)
                    .accessibilityLabel("Additional instructions")
                    .accessibilityIdentifier("modelSettings.instructions")
                    .frame(minHeight: 110)
                    .scrollContentBackground(.hidden)
                    .listRowBackground(theme.panel)
            } header: {
                Text("Additional instructions")
            } footer: {
                Text("For example, “My usual coffee is a flat white with oat milk.” Saved on this device and sent with food analyses. Notes for the current meal take priority.")
            }

            Section {
                Picker("Web search", selection: $search) {
                    Text("Automatic").tag("auto")
                    Text("Always").tag("always")
                }
                .accessibilityIdentifier("modelSettings.search")
                .listRowBackground(theme.panel)
            } header: {
                Text("Advanced")
            } footer: {
                Text("Automatic searches when needed, including for menus and branded products. Always requests a search for each meal analysis or correction.")
            }
        }
        .foregroundStyle(theme.ink)
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .tint(theme.accent)
        .navigationTitle("Model settings")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: model) { _, _ in resetTest() }
        .onChange(of: auth.active?.id) { _, _ in resetTest() }
        .task(id: testID) {
            guard let id = testID else { return }
            defer { if testID == id { testID = nil } }
            do {
                let slug = try await Analyzer.testConnection(preferred: model)
                guard !Task.isCancelled, testID == id else { return }
                testResult = .success(FoodAnalysisPreferences.modelName(slug))
            } catch {
                guard !Task.isCancelled, testID == id, !(error is CancellationError) else { return }
                testResult = .failure(error.localizedDescription)
            }
        }
        .task(id: "\(auth.connected)-\(refresh)") {
            catalog = nil
            loadFailed = false
            loading = false
            guard auth.connected else { return }
            loading = true
            do {
                let models = try await Analyzer.foodAnalysisModels()
                try Task.checkCancellation()
                catalog = models
            } catch {
                if !Task.isCancelled { loadFailed = true }
            }
            if !Task.isCancelled { loading = false }
        }
    }
}
