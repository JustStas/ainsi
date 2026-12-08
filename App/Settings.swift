import SwiftUI

struct SettingsScreen: View {
    @Binding var selection: AinsiTheme
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @EnvironmentObject private var store: Diary
    @EnvironmentObject private var health: HealthService
    @ObservedObject private var auth = Auth.shared
    @AppStorage("foodRegion") private var country = "GB"
    @State private var detail: Detail?

    private enum Detail: String, Identifiable {
        case health, account, country
        var id: Self { self }
    }

    private var healthStatus: String {
        if !health.available { return "Unavailable" }
        if !store.healthSettings.enabled { return "Not connected" }
        return health.needsWriteAccess ? "Check access" : "Connected"
    }

    var body: some View {
        List {
            Section("Appearance") {
                NavigationLink {
                    ThemeGallery(appliedTheme: $selection)
                } label: {
                    row("Theme", icon: "paintpalette", value: selection.name)
                }
                .accessibilityIdentifier("settings.theme")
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
            }

            Section {
                Button { detail = .country } label: {
                    row("Preferred country", icon: "globe", value: RegionPicker.name(country))
                }
                .accessibilityIdentifier("settings.country")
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
            } header: {
                Text("Feedback")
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
            .preferredColorScheme(selection.appearance)
        }
    }

    private var telegramTitle: some View {
        Text("Join Ainsi Beta on Telegram")
            .foregroundStyle(theme.ink)
            .fixedSize(horizontal: false, vertical: true)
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

private struct ThemeGallery: View {
    @Binding private var appliedTheme: AinsiTheme
    @State private var previewTheme: AinsiTheme
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let options = AinsiTheme.allCases

    init(appliedTheme: Binding<AinsiTheme>) {
        _appliedTheme = appliedTheme
        _previewTheme = State(initialValue: appliedTheme.wrappedValue)
    }

    private var index: Int { options.firstIndex(of: previewTheme) ?? 0 }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                HStack(spacing: 8) {
                    navigationButton("Previous theme", icon: "chevron.backward", offset: -1,
                                     identifier: "settings.theme.previous")

                    VStack(spacing: 4) {
                        Text(previewTheme.name)
                            .font(.title3.bold())
                            .accessibilityIdentifier("settings.theme.selection")
                            .accessibilityValue(previewTheme == appliedTheme ? Text("Current theme") : Text("Preview"))
                        Text("\(index + 1) of \(options.count)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(theme.muted)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)

                    navigationButton("Next theme", icon: "chevron.forward", offset: 1,
                                     identifier: "settings.theme.next")
                }

                // The preview determines the pager's height at the current text size.
                ThemeSample(palette: appliedTheme.palette)
                    .hidden()
                    .accessibilityHidden(true)
                    .overlay {
                        TabView(selection: $previewTheme) {
                            ForEach(options) { option in
                                ThemeSample(palette: option.palette)
                                    .environment(\.colorScheme, option.appearance)
                                    .accessibilityHidden(true)
                                    .tag(option)
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                        .accessibilityIdentifier("settings.theme.carousel")
                        .accessibilityLabel("Theme previews")
                        .accessibilityValue(previewTheme.name)
                        .accessibilityAdjustableAction { direction in
                            switch direction {
                            case .increment: select(offset: 1)
                            case .decrement: select(offset: -1)
                            @unknown default: break
                            }
                        }
                    }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 18)
            .frame(maxWidth: 500)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(theme.ink)
        .background(theme.bg)
        .navigationTitle("Theme")
        .navigationBarTitleDisplayMode(.inline)
        .tint(theme.accent)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    appliedTheme = previewTheme
                } label: {
                    Label("Apply theme", systemImage: "checkmark")
                        .labelStyle(.iconOnly)
                }
                .disabled(previewTheme == appliedTheme)
                .accessibilityIdentifier("settings.theme.apply")
            }
        }
    }

    private func navigationButton(_ title: LocalizedStringKey, icon: String, offset: Int, identifier: String) -> some View {
        Button {
            select(offset: offset)
        } label: {
            Label(title, systemImage: icon)
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.accent)
        .disabled(!options.indices.contains(index + offset))
        .accessibilityIdentifier(identifier)
    }

    private func select(offset: Int) {
        let next = index + offset
        guard options.indices.contains(next) else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            previewTheme = options[next]
        }
    }
}

private struct ThemeSample: View {
    let palette: Theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Overview", systemImage: "chart.bar.xaxis")
                .font(.headline)

            VStack(alignment: .leading, spacing: 12) {
                Text("Calories").font(.subheadline)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        calories
                        goal
                    }.fixedSize()
                    VStack(alignment: .leading, spacing: 4) {
                        calories
                        goal
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading),
                                         count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 10) {
                    nutrient("Protein", value: 115, target: 160, color: palette.lime)
                    nutrient("Fat", value: 73, target: 80, color: palette.fat)
                    nutrient("Carbs", value: 151, target: 260, color: palette.carbs)
                    nutrient("Fibre", value: 25, target: 30, color: palette.fibre)
                }
            }
            .foregroundStyle(palette.heroInk)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [palette.hero, palette.heroEnd],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 20))

            Label("My goal", systemImage: "scope")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accent)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.panel, in: RoundedRectangle(cornerRadius: 16))
        }
        .padding(14)
        .foregroundStyle(palette.ink)
        .background(palette.bg, in: RoundedRectangle(cornerRadius: 26))
        .overlay {
            RoundedRectangle(cornerRadius: 26)
                .strokeBorder(palette.ink.opacity(0.16))
        }
    }

    private var calories: some View {
        Text(1721, format: .number)
            .font(.system(.title, design: .rounded, weight: .bold))
            .monospacedDigit()
    }

    private var goal: some View {
        Text("of \(2400.formatted()) kcal")
            .font(.subheadline)
    }

    private func nutrient(_ title: LocalizedStringKey, value: Int, target: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.medium))
            Text("\(value) of \(target) g").font(.caption.monospacedDigit())
            ProgressView(value: Double(value), total: Double(target)).tint(color)
        }
    }
}
