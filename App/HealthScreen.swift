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

    private var changed: Bool { loaded && draft != store.healthSettings }
    private var connected: Bool { store.healthSettings.enabled }
    private var busy: Bool { applying || health.isSyncing }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if connected {
                        Toggle("Sync enabled", isOn: setting(\.enabled))
                            .accessibilityIdentifier("health.enabled")
                    } else {
                        Label("Not connected", systemImage: "heart")
                            .font(.headline)
                            .accessibilityIdentifier("health.notConnected")
                        Text("Apple Health is optional. Ainsi only reads or shares Health data after you connect and grant access.")
                    }
                    if !health.available {
                        Text("Apple Health is unavailable on this device.").foregroundStyle(.secondary)
                    }
                    if connected && health.needsWriteAccess {
                        Label("Check Health access", systemImage: "exclamationmark.triangle")
                            .font(.headline).accessibilityIdentifier("health.checkAccess")
                        Text("Some writes are blocked. Allow access in Health → Profile → Apps → Ainsi. Pending entries will retry when access returns.")
                            .font(.footnote)
                    }
                }
                if !connected || draft.enabled {
                    Section {
                        Toggle("Weight", isOn: setting(\.readWeight)).accessibilityIdentifier("health.readWeight")
                        Toggle("Calories, macros and fibre", isOn: setting(\.readNutrition))
                            .accessibilityIdentifier("health.readNutrition")
                    } header: { Text("Read from Health") }
                    footer: { Text("Import all available history for the data you select. Your Ainsi meals take priority over other apps’ daily totals.") }

                    if draft.readNutrition && connected { sources }

                    Section {
                        Toggle("Weight from Ainsi", isOn: setting(\.writeWeight))
                            .accessibilityIdentifier("health.writeWeight")
                        Toggle("Nutrition from Ainsi", isOn: setting(\.writeNutrition))
                            .accessibilityIdentifier("health.writeNutrition")
                    } header: { Text("Write to Health") }
                    footer: {
                        Text("Includes existing entries. Edits and deletions affect only Ainsi records. Export each meal from one app to prevent duplicates.")
                    }
                    deviceSync
                }
                Section("iCloud") {
                    Label(store.cloudStatus, systemImage: "icloud")
                    Text("iCloud syncs meals, weight, goals, favourites, products, draft text and analysis results. Photos, Health imports and sign-in details are excluded.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Device backups", systemImage: "exclamationmark.triangle").font(.headline)
                        Text("Saving these settings excludes your entire diary from device backups, even after you turn off sync.")
                            .font(.body.weight(.medium))
                            .accessibilityIdentifier("health.backupNotice")
                        Text(draft.syncAinsi && (draft.enabled || !connected)
                             ? "Health shares meals and weight. Your Ainsi diary syncs separately through iCloud."
                             : "Health keeps only the records you share. It can’t restore your full diary, goals, notes or photos.")
                            .font(.subheadline)
                    }
                    .padding(.vertical, 6)
                    if connected {
                        Button("Save changes", action: requestSave)
                            .disabled(!changed || (draft.enabled && !hasSelection))
                            .accessibilityIdentifier("health.apply")
                        if !changed {
                            Button("Manage access") { apply() }
                        }
                    } else {
                        Button(action: requestSave) {
                            Label("Connect Apple Health", systemImage: "heart.text.clipboard")
                        }
                        .accessibilityIdentifier("health.connect")
                        .disabled(!health.available || !hasSelection)
                    }
                    if busy { HStack { ProgressView(); Text(applying ? "Applying settings…" : "Syncing…") } }
                    if let error = health.error {
                        Text(error).foregroundStyle(.red).accessibilityIdentifier("health.error")
                    }
                } footer: {
                    Text("Turning off sync keeps existing Health records. iOS keeps read permissions private.")
                }
                if connected { syncStatus }
            }
            .disabled(busy)
            .scrollContentBackground(.hidden)
            .background(theme.bg)
            .navigationTitle("Apple Health")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(changed ? "Cancel" : "Done") {
                        if changed { discardChanges = true } else { dismiss() }
                    }.accessibilityIdentifier("health.close").disabled(applying)
                }
                if connected && changed {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: requestSave).disabled(busy || (draft.enabled && !hasSelection))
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
            .alert("Share with Apple Health?", isPresented: $confirmSharing) {
                Button("Apply settings") { apply() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(sharingSummary)
            }
        }
        .tint(theme.accent)
    }

    private var hasSelection: Bool {
        draft.readWeight || draft.readNutrition || draft.writeWeight || draft.writeNutrition
    }

    private var sharingSummary: String {
        var parts = [String]()
        if draft.readWeight || draft.readNutrition {
            let types = [draft.readWeight ? "weight" : nil, draft.readNutrition ? "nutrition" : nil].compactMap { $0 }
            parts.append("Read " + types.joined(separator: " and ") + " for all available dates from Health.")
        }
        if draft.writeWeight || draft.writeNutrition {
            let types = [draft.writeWeight ? "weigh-ins" : nil, draft.writeNutrition ? "nutrition" : nil].compactMap { $0 }
            parts.append("Share existing and new " + types.joined(separator: " and ") + " with Health.")
        }
        if draft.syncAinsi {
            parts.append("Other apps with access can read meal names, portions and diet quality.")
            if draft.shareDayLabels { parts.append("This includes day labels attached to meals.") }
        }
        parts.append("Health does not receive photos, notes, goals or labels on empty days. The entire diary will be excluded from device backups, even after you disconnect.")
        return parts.joined(separator: " ")
    }

    @ViewBuilder private var sources: some View {
        let available = store.healthSources
        if available.count > 1 {
            Section {
                Picker("Nutrition source", selection: Binding(
                    get: { draft.resolvedNutritionSource(in: available) },
                    set: { draft.nutritionSourceID = $0 })) {
                    Text("Choose an app").tag(String?.none).disabled(true)
                    ForEach(available) { source in Text(source.name).tag(Optional(source.id)) }
                }.accessibilityIdentifier("health.source")
            } footer: {
                if draft.resolvedNutritionSource(in: available) == nil {
                    Text("Choose one app to avoid counting the same meals twice.")
                }
            }
        }
    }

    private var deviceSync: some View {
        Section {
            Toggle(isOn: setting(\.syncAinsi)) {
                Label("Share meals and weight via Health", systemImage: "arrow.triangle.2.circlepath.icloud")
            }.accessibilityIdentifier("health.syncAinsi")
            if draft.syncAinsi {
                Toggle("Share day labels on Ainsi meals", isOn: setting(\.shareDayLabels))
                    .accessibilityIdentifier("health.shareDayLabels")
            }
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Use the same Apple Account and enable Health in iCloud on both phones. Requires all four options above.")
                if draft.syncAinsi {
                    Text("Ainsi shares meal names, portions and diet quality. Other apps with access can read these details.")
                    if draft.shareDayLabels {
                        Text("Day labels travel with Ainsi meals and are visible to apps with access.")
                    } else {
                        Text("Day labels are not shared with Health.")
                    }
                    Text("Health permissions are specific to each iPhone.")
                }
            }
        }
    }

    @ViewBuilder private var syncStatus: some View {
        Section("Current connection") {
            if let date = store.healthLastSync {
                LabeledContent("Last sync with Health") {
                    Text(date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale(identifier: "en_GB"))))
                }
            }
            LabeledContent("Days imported", value: String(store.healthImportedDays))
            LabeledContent("Pending writes", value: String(store.healthPendingWrites.count))
        }
        if !health.writeStatus.isEmpty {
            Section("Permission to write to Health") {
                ForEach(HealthMetric.allCases, id: \.self) { metric in
                    if let status = health.writeStatus[metric] {
                        LabeledContent(metric.displayName, value: status)
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func requestSave() {
        if !connected || (draft.syncAinsi && !store.healthSettings.syncAinsi) ||
            (draft.shareDayLabels && !store.healthSettings.shareDayLabels) { confirmSharing = true }
        else { apply() }
    }

    private func apply() {
        guard !busy else { return }
        if connected && !draft.enabled {
            store.setHealthSettings(draft)
            if store.healthSettings == draft { sharing = HealthSharingDraft() }
            return
        }
        applying = true
        Task { @MainActor in
            defer { applying = false }
            var proposed = draft
            proposed.enabled = true
            await health.requestPermissions(store, applying: proposed)
            if store.healthSettings == proposed {
                draft = proposed
                sharing = HealthSharingDraft()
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
