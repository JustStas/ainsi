import SwiftUI

struct HealthScreen: View {
    @EnvironmentObject private var store: Diary
    @EnvironmentObject private var health: HealthService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Weight and nutrition in one place", systemImage: "heart.fill")
                        .font(.headline).foregroundStyle(Theme.accent)
                    Text("Ritm reads weight and nutrition from the past 90 days. Data imported from Health is never sent to ChatGPT.")
                    Text("Saving Apple Health settings excludes your entire diary from device backups, even after you turn off sync.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("health.backupNotice")
                    if !health.available {
                        Text("Apple Health is unavailable on this device.").foregroundStyle(.secondary)
                    }
                }

                Section {
                    Toggle("Weight", isOn: setting(\.readWeight))
                        .accessibilityIdentifier("health.readWeight")
                    Toggle("Calories, macros and fibre", isOn: setting(\.readNutrition))
                        .accessibilityIdentifier("health.readNutrition")
                } header: { Text("Read from Health") }
                footer: {
                    Text("Weight entries in Ritm take priority. On days with food entries in Ritm, only those entries count towards your nutrition totals.")
                }

                if store.healthSettings.readNutrition && store.healthSettings.enabled {
                    Section {
                        Picker("Nutrition source", selection: Binding(
                            get: { store.healthSettings.nutritionSourceID ?? "" },
                            set: { value in
                                var settings = store.healthSettings
                                settings.nutritionSourceID = value.isEmpty ? nil : value
                                store.setHealthSettings(settings)
                            })) {
                            Text("Automatic for a single source").tag("")
                            ForEach(store.healthSources) { source in
                                Text(source.name).tag(source.id)
                            }
                            if let selected = store.healthSettings.nutritionSourceID,
                               !store.healthSources.contains(where: { $0.id == selected }) {
                                Text("Previous source · no data").tag(selected)
                            }
                        }
                        .accessibilityIdentifier("health.source")
                        if store.healthSources.count > 1 && store.healthSettings.nutritionSourceID == nil {
                            Text("Choose one app to avoid counting the same meals twice.")
                                .foregroundStyle(.orange)
                        } else if store.healthSources.isEmpty {
                            Text("No nutrition data available. Check permissions in Health and the export settings in the source app.")
                                .foregroundStyle(.secondary)
                        }
                    } footer: {
                        Text("Health provides daily nutrient totals. Food names may be unavailable.")
                    }
                }

                Section {
                    Toggle("Weight from Ritm", isOn: setting(\.writeWeight))
                        .accessibilityIdentifier("health.writeWeight")
                    Toggle("Nutrition from Ritm", isOn: setting(\.writeNutrition))
                        .accessibilityIdentifier("health.writeNutrition")
                } header: { Text("Write to Health") }
                footer: {
                    Text("Ritm sends entries you’ve logged, including existing ones. Edits and deletions affect only Ritm’s entries in Health. If you log meals in two apps, export nutrition from just one.")
                }

                Section {
                    if store.healthSettings.enabled {
                        Toggle("Sync enabled", isOn: Binding(
                            get: { store.healthSettings.enabled },
                            set: { value in
                                var settings = store.healthSettings
                                settings.enabled = value
                                store.setHealthSettings(settings)
                            }))
                        Button { Task { await health.synchronize(store) } } label: {
                            Label("Sync now", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .accessibilityIdentifier("health.sync")
                        Button("Manage access") { Task { await health.requestPermissions(store) } }
                        if let date = store.healthLastSync {
                            LabeledContent("Last sync") {
                                Text(date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale(identifier: "en_GB"))))
                            }
                        }
                        LabeledContent("Samples imported", value: String(store.healthSamples.count))
                        if !store.healthPendingWrites.isEmpty {
                            LabeledContent("Pending writes to Health", value: String(store.healthPendingWrites.count))
                        }
                    } else {
                        Button { Task { await health.connect(store) } } label: {
                            Label("Connect Apple Health", systemImage: "heart.text.clipboard")
                        }
                        .accessibilityIdentifier("health.connect")
                        .disabled(!health.available)
                    }
                    if health.isSyncing {
                        HStack { ProgressView(); Text("Syncing…") }
                    }
                    if let error = health.error {
                        Text(error).foregroundStyle(.red).accessibilityIdentifier("health.error")
                    }
                } footer: {
                    Text("Ritm syncs when you open the app or edit your diary. iOS keeps read permissions private. If data is missing, check Health → Profile → Apps → Ritm. Turning off sync keeps your entries in Health.")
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
            .disabled(health.isSyncing)
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Apple Health")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("health.close")
                }
            }
        }
        .tint(Theme.accent)
    }

    private func setting(_ path: WritableKeyPath<HealthSettings, Bool>) -> Binding<Bool> {
        Binding(get: { store.healthSettings[keyPath: path] }, set: { value in
            var settings = store.healthSettings
            settings[keyPath: path] = value
            store.setHealthSettings(settings)
            if value && settings.enabled {
                Task { await health.requestPermissions(store) }
            }
        })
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
