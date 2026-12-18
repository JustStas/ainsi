import SwiftUI

/// Only the draft changes while the user explores multi-device sharing.
/// Keep a separate snapshot of the options that this switch overrides.
struct HealthSharingDraft {
    private var beforeSharing: HealthSettings?
    private var lastLabelChoice: Bool?
    private var resumeSharing = false

    mutating func setSharing(_ value: Bool, in draft: inout HealthSettings) {
        guard value != draft.syncAinsi else { return }
        if value {
            beforeSharing = draft
            draft.readWeight = true
            draft.readNutrition = true
            draft.writeWeight = true
            draft.writeNutrition = true
            draft.syncAinsi = true
            if let lastLabelChoice { draft.shareDayLabels = lastLabelChoice }
        } else {
            lastLabelChoice = draft.shareDayLabels
            draft.syncAinsi = false
            if let previous = beforeSharing {
                draft.readWeight = previous.readWeight
                draft.readNutrition = previous.readNutrition
                draft.writeWeight = previous.writeWeight
                draft.writeNutrition = previous.writeNutrition
                beforeSharing = nil
            }
        }
    }

    mutating func setOption(_ path: WritableKeyPath<HealthSettings, Bool>, to value: Bool, in draft: inout HealthSettings) {
        guard draft[keyPath: path] != value else { return }
        if path == \.syncAinsi {
            setSharing(value, in: &draft)
            return
        }
        if path == \.enabled {
            if !value { resumeSharing = draft.syncAinsi }
            setSharing(value && resumeSharing, in: &draft)
        } else if !value && path != \.shareDayLabels {
            // Restore the original choices before applying the explicit edit.
            setSharing(false, in: &draft)
        }
        draft[keyPath: path] = value
    }
}

enum HealthConnectionStatus: String {
    case unavailable = "Unavailable"
    case disconnected = "Not connected"
    case chooseSource = "Choose source"
    case checkAccess = "Check access"
    case syncing = "Syncing…"
    case checkSync = "Check sync"
    case connected = "Connected"

    var title: String { rawValue }
    var needsAttention: Bool { self == .chooseSource || self == .checkAccess || self == .checkSync }
}

extension HealthService {
    func connectionStatus(for diary: Diary) -> HealthConnectionStatus {
        if !available { return .unavailable }
        if !diary.healthSettings.enabled { return .disconnected }
        if diary.needsHealthNutritionSource { return .chooseSource }
        if needsWriteAccess { return .checkAccess }
        if isSyncing { return .syncing }
        if error != nil { return .checkSync }
        return .connected
    }
}

struct HealthScreen: View {
    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var store: Diary
    @EnvironmentObject private var health: HealthService
    @Environment(\.dismiss) private var dismiss
    @State private var draft = HealthSettings()
    @State private var sharing = HealthSharingDraft()
    @State private var loaded = false
    @State private var applying = false
    @State private var confirmSharing = false
    @State private var discardChanges = false
    @State private var showSharing = false
    @State private var saveError: String?

    var embedded = false
    var closeAfterSetup = false

    private var changed: Bool { loaded && draft != store.healthSettings }
    private var connected: Bool { store.healthSettings.enabled }
    private var busy: Bool { applying || health.isSyncing }
    private var hasSelection: Bool {
        draft.readWeight || draft.readNutrition || draft.writeWeight || draft.writeNutrition
    }

    // Keep the section in its original place while picking an app.
    private var sourceFirst: Bool {
        store.healthSettings.readNutrition && store.healthSettings.resolvedNutritionSource(in: store.healthSources) == nil
    }

    private var missingSource: Bool {
        connected && draft.enabled && draft.readNutrition && store.healthSources.count > 1 &&
            draft.resolvedNutritionSource(in: store.healthSources) == nil
    }

    private var onlySourceChanged: Bool {
        var saved = store.healthSettings
        saved.nutritionSourceID = draft.nutritionSourceID
        return changed && saved == draft
    }

    private var canSave: Bool {
        guard !busy, changed else { return false }
        if !draft.enabled { return true }
        // Missing nutrition data must not block changing other sharing options.
        return hasSelection && (health.available || onlySourceChanged)
    }

    var body: some View {
        if embedded {
            settings
        } else {
            NavigationStack { settings }
        }
    }

    private var settings: some View {
        Form {
            if sourceFirst { sources }
            connection
            if !sourceFirst { sources }
            if !connected || draft.enabled {
                dataOptions
                deviceSync
            }
            if connected {
                if draft.enabled { syncStatus }
            } else {
                backupNotice
                action("Connect Apple Health", id: "health.connect", perform: requestSave)
                    .disabled(!health.available || !hasSelection)
            }
        }
        .disabled(busy)
        .listSectionSpacing(.custom(16))
        .contentMargins(.top, 10, for: .scrollContent)
        .settingsPage("Apple Health", theme: theme)
        .navigationBarBackButtonHidden(embedded && (changed || applying))
        .toolbar {
            if !embedded || changed || applying {
                ToolbarItem(placement: .cancellationAction) {
                    Button(changed ? "Cancel" : "Done") {
                        if changed { discardChanges = true } else { dismiss() }
                    }
                    .accessibilityIdentifier("health.close")
                    .disabled(applying)
                }
            }
            if connected {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: requestSave)
                        .disabled(!canSave)
                        .accessibilityIdentifier("health.apply")
                }
            }
        }
        .interactiveDismissDisabled(changed || applying)
        .onAppear {
            guard !loaded else { return }
            draft = store.healthSettings
            loaded = true
        }
        .confirmationDialog("Discard Health changes?", isPresented: $discardChanges, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
        .navigationDestination(isPresented: $confirmSharing) {
            review
        }
    }

    private func summary(_ title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            OnboardingIcon(icon: "heart.fill", color: theme.protein)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(theme.muted)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var connection: some View {
        Section {
            if connected {
                Toggle(isOn: setting(\.enabled)) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Sync with Apple Health")
                        if let date = store.healthLastSync {
                            Text("Last sync \(date.formatted(date: .abbreviated, time: .shortened))")
                                .font(.footnote).foregroundStyle(theme.muted)
                        }
                    }
                }
                .accessibilityIdentifier("health.enabled")
            } else {
                summary("Connect Apple Health", detail: "Choose what Ainsi can import and share. You’ll confirm access in Health.")
                    .accessibilityIdentifier("health.notConnected")
            }
            if !health.available {
                Text("Apple Health is unavailable on this device.").foregroundStyle(theme.muted)
            } else if connected && draft.enabled && health.needsWriteAccess {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Check Health access", systemImage: "exclamationmark.triangle")
                        .font(.headline).foregroundStyle(theme.warning)
                        .accessibilityIdentifier("health.checkAccess")
                    Text("Some writes are blocked. Allow access in Health → Profile → Apps → Ainsi. Pending entries will retry when access returns.")
                        .font(.subheadline)
                }
            }
            if busy {
                HStack { ProgressView(); Text(health.isSyncing ? "Syncing…" : "Applying settings…") }
            }
            if let error = saveError ?? health.error {
                Text(error).foregroundStyle(.red).accessibilityIdentifier("health.error")
            }
        } footer: {
            if connected && !draft.enabled {
                Text("Previously shared records will stay in Health. Your entire diary stays excluded from device backups even after you turn off sync.")
                    .accessibilityIdentifier("health.backupNotice")
            }
        }
        .listRowBackground(theme.panel)
    }

    @ViewBuilder private var sources: some View {
        let available = store.healthSources
        if connected && draft.enabled && draft.readNutrition && !available.isEmpty {
            Section {
                if available.count > 1 {
                    // An inline Picker checks its nil placeholder. Here no row
                    // should appear selected until the user chooses an app.
                    ForEach(available) { source in
                        let selected = draft.nutritionSourceID == source.id
                        Button {
                            draft.nutritionSourceID = source.id
                        } label: {
                            HStack {
                                Text(source.name).foregroundStyle(theme.ink)
                                Spacer()
                                if selected {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(theme.accent)
                                        .accessibilityHidden(true)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("health.source")
                    }
                } else if let source = available.first {
                    Label(source.name, systemImage: "checkmark").accessibilityIdentifier("health.source")
                }
            } header: {
                Text("Nutrition source")
            } footer: {
                if available.count > 1 {
                    Text(missingSource ? "Choose one app to avoid counting meals twice." : "Only the selected app’s nutrition totals will count.")
                        .foregroundStyle(missingSource ? theme.warning : theme.muted)
                }
            }
            .listRowBackground(theme.panel)
        }
    }

    @ViewBuilder private var dataOptions: some View {
        Section {
            Toggle("Weight", isOn: setting(\.readWeight)).accessibilityIdentifier("health.readWeight")
            Toggle("Calories, macros and fibre", isOn: setting(\.readNutrition))
                .accessibilityIdentifier("health.readNutrition")
        } header: {
            Text("Import from Health")
        } footer: {
            Text("Import all available history. Meals logged in Ainsi take priority over daily totals from other apps.")
        }
        .listRowBackground(theme.panel)

        Section {
            Toggle("Weight", isOn: setting(\.writeWeight)).accessibilityIdentifier("health.writeWeight")
            Toggle("Nutrition", isOn: setting(\.writeNutrition)).accessibilityIdentifier("health.writeNutrition")
        } header: {
            Text("Share with Health")
        } footer: {
            Text("Includes existing entries. Ainsi edits and deletes only its own records. Share each meal from one app to avoid duplicates.")
        }
        .listRowBackground(theme.panel)
    }

    private var deviceSync: some View {
        Section {
            DisclosureGroup(isExpanded: $showSharing) {
                Toggle("Share via Health", isOn: setting(\.syncAinsi))
                    .accessibilityIdentifier("health.syncAinsi")
                if draft.syncAinsi {
                    Toggle("Share day labels on Ainsi meals", isOn: setting(\.shareDayLabels))
                        .accessibilityIdentifier("health.shareDayLabels")
                }
            } label: {
                LabeledContent("Health sync via iCloud", value: draft.syncAinsi ? "Sharing on" : "Sharing off")
                    .accessibilityIdentifier("health.sharingOptions")
            }
        } footer: {
            if showSharing {
                Text("Share via Health turns on all four options above. To sync Health data, use the same Apple Account on each iPhone, turn on Health in iCloud and grant Ainsi access. Diary sync is separate.")
                if draft.syncAinsi { sharingDetails }
            }
        }
        .listRowBackground(theme.panel)
    }

    private var sharingDetails: some View {
        Text(draft.shareDayLabels
             ? "Other apps with access can read meal names, portions, diet quality and day labels on Ainsi meals."
             : "Other apps with access can read meal names, portions and diet quality. Day labels stay out of Health.")
    }

    private var syncStatus: some View {
        Section {
            DisclosureGroup("Sync details") {
                LabeledContent("Days imported", value: String(store.healthImportedDays))
                LabeledContent("Pending writes", value: String(store.healthPendingWrites.count))
                if !health.writeStatus.isEmpty {
                    Text("Permission to write to Health").font(.subheadline.weight(.medium))
                    ForEach(HealthMetric.allCases, id: \.self) { metric in
                        if let status = health.writeStatus[metric] {
                            LabeledContent(metric.displayName, value: status)
                                .font(.subheadline).foregroundStyle(theme.muted)
                        }
                    }
                }
            }
            if !changed && health.available {
                Button("Manage access") { apply() }
            }
        } footer: {
            Text("iOS keeps read permissions private. Your entire diary stays excluded from device backups even after you turn off sync.")
                .accessibilityIdentifier("health.backupNotice")
        }
        .listRowBackground(theme.panel)
    }

    private var backupNotice: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label("Device backups", systemImage: "exclamationmark.triangle")
                    .font(.headline).foregroundStyle(theme.warning)
                Text("Saving these settings excludes your entire diary from device backups, even after you turn off sync. Health can’t restore your full diary.")
                    .font(.subheadline)
                    .accessibilityIdentifier("health.backupNotice")
            }
            .padding(.vertical, 4)
        }
        .listRowBackground(theme.panel)
    }

    private var review: some View {
        Form {
            Section {
                summary("Share with Apple Health?", detail: "You decide what to allow when iOS requests access.")
            }
            .listRowBackground(theme.panel)
            Section {
                LabeledContent("Import all history", value: dataTypes(weight: draft.readWeight, nutrition: draft.readNutrition))
                LabeledContent("Share existing & new", value: dataTypes(weight: draft.writeWeight, nutrition: draft.writeNutrition))
                if draft.syncAinsi { sharingDetails.font(.subheadline) }
            } footer: {
                Text("Health won’t receive photos, notes, goals or labels for empty days.")
            }
            .listRowBackground(theme.panel)
            backupNotice
            action("Continue to Health", id: "health.confirm", perform: apply)
        }
        .disabled(busy)
        .listSectionSpacing(.custom(16))
        .contentMargins(.top, 10, for: .scrollContent)
        .settingsPage("Confirm sharing", theme: theme)
        .interactiveDismissDisabled(changed || applying)
    }

    private func dataTypes(weight: Bool, nutrition: Bool) -> String {
        switch (weight, nutrition) {
        case (true, true): "Weight and nutrition"
        case (true, false): "Weight"
        case (false, true): "Nutrition"
        case (false, false): "Off"
        }
    }

    private func action(_ title: String, id: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title).frame(maxWidth: .infinity, minHeight: 34)
        }
        .modifier(ProminentAction(palette: .positive))
        .accessibilityIdentifier(id)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private func requestSave() {
        if !connected || (draft.syncAinsi && !store.healthSettings.syncAinsi) ||
            (draft.shareDayLabels && !store.healthSettings.shareDayLabels) {
            confirmSharing = true
        } else {
            apply()
        }
    }

    private func apply() {
        guard !busy else { return }
        saveError = nil
        confirmSharing = false
        // Selecting the app only changes which local daily totals the diary uses.
        if connected && (!draft.enabled || onlySourceChanged) {
            store.setHealthSettings(draft)
            guard store.healthSettings == draft else {
                saveError = store.error ?? "Could not save Apple Health settings."
                return
            }
            sharing = HealthSharingDraft()
            if embedded || closeAfterSetup { dismiss() }
            return
        }
        let managingAccess = connected && !changed
        applying = true
        Task { @MainActor in
            defer { applying = false }
            var proposed = draft
            proposed.enabled = true
            await health.requestPermissions(store, applying: proposed)
            // A history backfill can restore the previously unambiguous source.
            if proposed.nutritionSourceID == nil { proposed.nutritionSourceID = store.healthSettings.nutritionSourceID }
            if store.healthSettings == proposed {
                draft = store.healthSettings
                sharing = HealthSharingDraft()
                if (embedded || closeAfterSetup) && !managingAccess && !missingSource && !health.needsWriteAccess && health.error == nil {
                    dismiss()
                }
            }
        }
    }

    private func setting(_ path: WritableKeyPath<HealthSettings, Bool>) -> Binding<Bool> {
        Binding(get: { draft[keyPath: path] }, set: { sharing.setOption(path, to: $0, in: &draft) })
    }
}

extension HealthMetric {
    var displayName: String {
        switch self {
        case .weight: return "Weight"
        case .energy: return "Calories"
        case .protein: return "Protein"
        case .fat: return "Fat"
        case .carbs: return "Carbs"
        case .fiber: return "Fibre"
        }
    }
}
