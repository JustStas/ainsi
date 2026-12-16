import SwiftUI
import UIKit

struct SettingsScreen: View {
    @Binding var selection: ThemeSelection
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject private var store: Diary
    @EnvironmentObject private var health: HealthService
    @ObservedObject private var auth = Auth.shared
    @AppStorage(FoodAnalysisPreferences.modelKey) private var analysisModel = ""
    @AppStorage("foodRegion") private var country = "GB"
    @AppStorage("progressChangesFirst") private var changesFirst = false
    @AppStorage("barcodeAutoFill") private var autoFill: Bool?

    private var healthStatus: (text: String, warning: Bool) {
        if !health.available { return ("Unavailable", false) }
        if !store.healthSettings.enabled { return ("Not connected", false) }
        if store.needsHealthNutritionSource { return ("Choose source", true) }
        if health.needsWriteAccess { return ("Check access", true) }
        if health.isSyncing { return ("Syncing…", false) }
        if health.error != nil { return ("Check sync", true) }
        return ("Connected", false)
    }

    private var barcodeStatus: String {
        guard autoFill == true else { return "Labels only" }
        return auth.connected ? "Auto-fill" : "Sign in to fill"
    }

    var body: some View {
        List {
            Section("Data & sync") {
                CloudSettingsLink()
                NavigationLink {
                    HealthScreen(embedded: true)
                } label: {
                    SettingsRow("Apple Health", "heart.fill", .pink, healthStatus.text, warning: healthStatus.warning)
                }
                .accessibilityIdentifier("settings.health")
            }
            .listRowBackground(theme.panel)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            Section("Food analysis") {
                NavigationLink {
                    LoginScreen(embedded: true)
                } label: {
                    SettingsRow("ChatGPT", "person.crop.circle", .mint, auth.connected ? "Connected" : "Sign in")
                }
                .accessibilityIdentifier("settings.account")

                NavigationLink {
                    FoodModelSettings()
                } label: {
                    SettingsRow("Model & instructions", "sparkles", .purple,
                                analysisModel.isEmpty ? "Automatic" : FoodAnalysisPreferences.modelName(analysisModel))
                }
                .accessibilityIdentifier("settings.model")

                NavigationLink {
                    RegionPicker(preferredCountry: country) { country = $0 }
                } label: {
                    SettingsRow("Preferred country", "globe", .blue, RegionPicker.name(country))
                }
                .accessibilityIdentifier("settings.country")

                NavigationLink {
                    BarcodeSettings()
                } label: {
                    SettingsRow("Barcode scans", "barcode", theme.muted, barcodeStatus, warning: autoFill == true && !auth.connected)
                }
                .accessibilityIdentifier("settings.barcode")
            }
            .listRowBackground(theme.panel)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            Section("Personalisation") {
                NavigationLink {
                    ThemeGallery(appliedTheme: $selection)
                } label: {
                    SettingsRow("Appearance", "paintpalette", .orange, selection.surfaceName(system: scheme))
                }
                .accessibilityIdentifier("settings.theme")

                NavigationLink {
                    ProgressLayoutSettings(changesFirst: $changesFirst)
                } label: {
                    SettingsRow("Progress layout", "chart.xyaxis.line", .orange,
                                changesFirst ? "Weight → Changes" : "Weight → Energy")
                }
                .accessibilityIdentifier("settings.progress.order")
            }
            .listRowBackground(theme.panel)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            Section("Support") {
                NavigationLink {
                    FeedbackSettings()
                } label: {
                    SettingsRow("Feedback & diagnostics", "bubble.left.and.bubble.right", .blue)
                }
                .accessibilityIdentifier("settings.feedback")

                NavigationLink {
                    AboutSettings()
                } label: {
                    SettingsRow("About Ainsi", "info.circle", theme.muted, AboutSettings.version)
                }
                .accessibilityIdentifier("settings.about")
            }
            .listRowBackground(theme.panel)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.custom(10))
        .contentMargins(.top, 4, for: .scrollContent)
        .environment(\.defaultMinListRowHeight, 50)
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
    }
}

struct SettingsIcon: View {
    let symbol: String
    let color: Color
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 29

    var body: some View {
        Image(systemName: symbol)
            .font(.body.weight(.medium))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.29))
            .accessibilityHidden(true)
    }
}

struct SettingsRow: View {
    @Environment(\.ainsiTheme) private var theme
    let title: String
    let symbol: String
    let color: Color
    let value: String
    let warning: Bool

    init(_ title: String, _ symbol: String, _ color: Color, _ value: String = "", warning: Bool = false) {
        self.title = title
        self.symbol = symbol
        self.color = color
        self.value = value
        self.warning = warning
    }

    var body: some View {
        HStack(spacing: 10) {
            SettingsIcon(symbol: symbol, color: color)
            CardPair(alignment: .center, spacing: 2) {
                Text(title).foregroundStyle(theme.ink)
            } trailing: {
                if !value.isEmpty {
                    Text(value)
                        .font(.subheadline.weight(warning ? .medium : .regular))
                        .foregroundStyle(warning ? theme.warning : theme.muted)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(value))
    }
}

private struct ProgressLayoutSettings: View {
    @Binding var changesFirst: Bool
    @Environment(\.ainsiTheme) private var theme

    private enum SectionKind: String {
        case weight = "Weight", energy = "Energy balance", change = "Weight changes"

        var details: (symbol: String, color: Color, description: String) {
            switch self {
            case .weight: ("scalemass", .green, "Weigh-ins, trend and goal")
            case .energy: ("chart.bar.fill", .orange, "Intake, estimated burn and balance")
            case .change: ("chart.xyaxis.line", .green, "Change over time and per week")
            }
        }
    }

    private var order: [SectionKind] {
        changesFirst ? [.weight, .change, .energy] : [.weight, .energy, .change]
    }

    var body: some View {
        Form {
            Section {
                Picker("Show below Weight", selection: $changesFirst) {
                    Text("Energy balance").tag(false)
                    Text("Weight changes").tag(true)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .listRowBackground(theme.panel)
            } header: {
                Text("Show below Weight")
            } footer: {
                Text("Weight always appears first.")
            }
            Section("Preview") {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(order.enumerated()), id: \.element) { index, item in
                        let details = item.details
                        HStack(spacing: 12) {
                            Text("\(index + 1)").font(.subheadline.monospacedDigit()).foregroundStyle(theme.muted)
                            SettingsIcon(symbol: details.symbol, color: details.color)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.rawValue)
                                Text(details.description).font(.footnote).foregroundStyle(theme.muted)
                            }
                        }
                    }
                }
                .animation(.default, value: changesFirst)
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("settings.progress.preview")
                .accessibilityLabel("Preview")
                .accessibilityValue(Text(order.map(\.rawValue).joined(separator: ", ")))
                .listRowBackground(theme.panel)
            }
        }
        .settingsPage("Progress layout", theme: theme)
    }
}

private struct BarcodeSettings: View {
    @Environment(\.ainsiTheme) private var theme
    @ObservedObject private var auth = Auth.shared
    @AppStorage("barcodeAutoFill") private var autoFill: Bool?

    var body: some View {
        Form {
            Section {
                BarcodeAnalysisPreference(showsPanel: false)
                    .listRowBackground(theme.panel)
                if autoFill == true && !auth.connected {
                    NavigationLink("Sign in to ChatGPT") { LoginScreen(embedded: true) }
                        .listRowBackground(theme.panel)
                }
            } header: {
                Text("Product labels")
            } footer: {
                Text("Scans start with the nutrition label. Automatic estimates use a separate model and skip web search and your additional instructions.")
            }
        }
        .settingsPage("Barcode scans", theme: theme)
    }
}

extension View {
    func settingsPage(_ title: String, theme: Theme) -> some View {
        self.foregroundStyle(theme.ink)
            .scrollContentBackground(.hidden)
            .background(theme.bg)
            .tint(theme.accent)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct FeedbackSettings: View {
    @Environment(\.ainsiTheme) private var theme

    var body: some View {
        Form {
            Section("Feedback") {
                Link(destination: URL(string: "https://t.me/+2U5n1B-C5NBiZWQy")!) {
                    HStack(spacing: 12) {
                        Image("TelegramLogo").accessibilityHidden(true)
                        Text("Join Ainsi Beta on Telegram")
                            .foregroundStyle(theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").font(.subheadline)
                            .foregroundStyle(theme.muted).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("settings.telegram")
                .listRowBackground(theme.panel)
            }
            Section {
                ShareDiagnosticsButton()
                    .accessibilityIdentifier("settings.diagnostics")
                    .listRowBackground(theme.panel)
            } header: {
                Text("Diagnostics")
            } footer: {
                Text("Diagnostics for the last 20 analysis attempts and connection tests stay on this iPhone until you share them. They exclude meal and account details.")
            }
        }
        .settingsPage("Feedback & diagnostics", theme: theme)
    }
}

private struct AboutSettings: View {
    @Environment(\.ainsiTheme) private var theme

    static var version: String {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else { return "" }
        return "\(version) (\(build))"
    }

    var body: some View {
        Form {
            Section {
                externalLink("Privacy Policy", destination: URL(string: "https://github.com/JustStas/ainsi/blob/main/PRIVACY.md")!) {
                    Image(systemName: "hand.raised").foregroundStyle(theme.accent)
                }
                .accessibilityIdentifier("settings.privacyPolicy")

                externalLink("GitHub", destination: URL(string: "https://github.com/JustStas/ainsi")!) {
                    Image("GitHubLogo").resizable().scaledToFit().frame(width: 22, height: 22)
                }
                .accessibilityIdentifier("settings.github")
            } header: {
                Text(verbatim: "Ainsi \(Self.version)")
                    .accessibilityIdentifier("settings.version")
            }
            Section("Credits") {
                Text("[Food Icon Pack Classic](https://foodiconpack.com) by Michael Bollin · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Ainsi resizes and tints the original icons and has expanded the set with 27 new illustrations.")
                    .font(.footnote).foregroundStyle(theme.muted)
                    .listRowBackground(theme.panel)
            }
        }
        .settingsPage("About Ainsi", theme: theme)
    }

    private func externalLink<Icon: View>(_ title: LocalizedStringKey, destination: URL, @ViewBuilder icon: () -> Icon) -> some View {
        Link(destination: destination) {
            HStack {
                Label { Text(title).foregroundStyle(theme.ink) } icon: { icon().accessibilityHidden(true) }
                Spacer()
                Image(systemName: "arrow.up.right").font(.subheadline)
                    .foregroundStyle(theme.muted).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .listRowBackground(theme.panel)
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
                .navigationTitle("Appearance")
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
                } else {
                    modePicker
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
                if onContinue != nil {
                    VStack(alignment: .leading, spacing: compact ? 6 : 10) {
                        Text("Appearance").font(.headline)
                        modePicker
                    }
                } else {
                    Text("The app icon sets the accent and nutrient colours. Tap the tick to apply your changes.")
                        .font(.footnote).foregroundStyle(palette.muted)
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

    private var modePicker: some View {
        Picker("Appearance", selection: $draft.mode) {
            ForEach(ThemeMode.allCases) { mode in Text(mode.name).tag(mode) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("settings.theme.mode")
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

    private struct CatalogRequest: Equatable {
        let account: String?
        let refresh: Int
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

    var body: some View {
        Form {
            if !auth.connected {
                Section {
                    NavigationLink {
                        LoginScreen(embedded: true)
                    } label: {
                        Label("Sign in to ChatGPT", systemImage: "person.crop.circle")
                    }
                    .accessibilityIdentifier("modelSettings.signIn")
                    .listRowBackground(theme.panel)
                } footer: {
                    Text("Sign in to see models available on your plan.")
                }
            }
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
                .disabled(!auth.connected)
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
                .disabled(!auth.connected || efforts.isEmpty)
                .listRowBackground(theme.panel)
            } footer: {
                if let catalog, let automatic = Analyzer.automaticModel(in: catalog) {
                    if !model.isEmpty && !catalog.contains(model) {
                        Text("Your selected model is unavailable. Choose another model or Automatic.")
                    } else {
                        Text("Automatic currently uses \(FoodAnalysisPreferences.modelName(automatic)) for photos. Higher reasoning effort can take longer.")
                    }
                } else if catalog?.isEmpty == true {
                    Text("Your account has no models available for photo analysis.")
                }
                Text("Applies to meal analysis and corrections. Barcode estimates use a separate model.")
            }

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
                    Text("Off").tag("off")
                }
                .accessibilityIdentifier("modelSettings.search")
                .listRowBackground(theme.panel)
            } header: {
                Text("Advanced")
            } footer: {
                switch search {
                case "off":
                    Text("Meals and corrections still use ChatGPT. Without web search, values missing from photos and notes are estimated.")
                case "always":
                    Text("Requests a web search for each meal analysis or correction.")
                default:
                    Text("Searches when needed, including for menus and branded products.")
                }
            }
        }
        .settingsPage("Model & instructions", theme: theme)
        .scrollDismissesKeyboard(.interactively)
        .task(id: CatalogRequest(account: auth.connected ? auth.active?.id : nil, refresh: refresh)) {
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

struct ChatGPTConnectionTest: View {
    @Environment(\.ainsiTheme) private var theme
    @ObservedObject private var auth = Auth.shared
    @AppStorage(FoodAnalysisPreferences.modelKey) private var model = ""
    @State private var testID: UUID?
    @State private var testResult: TestResult?

    private enum TestResult {
        case success(String)
        case failure(String)
    }

    var body: some View {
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
            .disabled(!auth.connected || auth.busy || testID != nil)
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
                Text("Sign in to test the connection.")
            }
        }
        .onChange(of: model) { _, _ in resetTest() }
        .onChange(of: auth.connected ? auth.active?.id : nil) { _, _ in resetTest() }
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
    }

    private func resetTest() {
        testID = nil
        testResult = nil
    }
}
