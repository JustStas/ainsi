import SwiftUI

struct HealthScreen: View {
    @EnvironmentObject private var store: Diary
    @EnvironmentObject private var health: HealthService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Вес и питание в одном месте", systemImage: "heart.fill")
                        .font(.headline).foregroundStyle(Theme.accent)
                    Text("Ритм читает вес и питание за последние 90 дней. Импорт из Health не отправляется в ChatGPT.")
                    Text("После сохранения настроек Apple Health весь дневник исключается из резервных копий устройства. Это действует и после отключения синхронизации.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("health.backupNotice")
                    if !health.available {
                        Text("Apple Health недоступен на этом устройстве.").foregroundStyle(.secondary)
                    }
                }

                Section {
                    Toggle("Вес", isOn: setting(\.readWeight))
                        .accessibilityIdentifier("health.readWeight")
                    Toggle("Калории, БЖУ и клетчатка", isOn: setting(\.readNutrition))
                        .accessibilityIdentifier("health.readNutrition")
                } header: { Text("Читать из Health") }
                footer: {
                    Text("Ваш вес, введённый в Ритме, имеет приоритет. Если за день есть блюда в Ритме, используем их вместо импортированного итога питания.")
                }

                if store.healthSettings.readNutrition && store.healthSettings.enabled {
                    Section {
                        Picker("Источник питания", selection: Binding(
                            get: { store.healthSettings.nutritionSourceID ?? "" },
                            set: { value in
                                var settings = store.healthSettings
                                settings.nutritionSourceID = value.isEmpty ? nil : value
                                store.setHealthSettings(settings)
                            })) {
                            Text("Авто · если источник один").tag("")
                            ForEach(store.healthSources) { source in
                                Text(source.name).tag(source.id)
                            }
                            if let selected = store.healthSettings.nutritionSourceID,
                               !store.healthSources.contains(where: { $0.id == selected }) {
                                Text("Ранее выбранный · нет данных").tag(selected)
                            }
                        }
                        .accessibilityIdentifier("health.source")
                        if store.healthSources.count > 1 && store.healthSettings.nutritionSourceID == nil {
                            Text("Выберите одно приложение. Так один рацион не будет учтён несколько раз.")
                                .foregroundStyle(.orange)
                        } else if store.healthSources.isEmpty {
                            Text("Нет доступных данных питания. Проверьте разрешения в приложении «Здоровье» и экспорт из источника.")
                                .foregroundStyle(.secondary)
                        }
                    } footer: {
                        Text("Из Health приходят суточные суммы нутриентов. Названия блюд могут быть недоступны.")
                    }
                }

                Section {
                    Toggle("Вес из Ритма", isOn: setting(\.writeWeight))
                        .accessibilityIdentifier("health.writeWeight")
                    Toggle("Питание из Ритма", isOn: setting(\.writeNutrition))
                        .accessibilityIdentifier("health.writeNutrition")
                } header: { Text("Записывать в Health") }
                footer: {
                    Text("Записываются ваши записи Ритма, включая уже добавленные. Правки и удаления обновляют только записи Ритма в Health. Если ведёте один рацион в двух приложениях, включите экспорт питания только в одном.")
                }

                Section {
                    if store.healthSettings.enabled {
                        Toggle("Синхронизация включена", isOn: Binding(
                            get: { store.healthSettings.enabled },
                            set: { value in
                                var settings = store.healthSettings
                                settings.enabled = value
                                store.setHealthSettings(settings)
                            }))
                        Button { Task { await health.synchronize(store) } } label: {
                            Label("Синхронизировать сейчас", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .accessibilityIdentifier("health.sync")
                        Button("Настроить доступ") { Task { await health.requestPermissions(store) } }
                        if let date = store.healthLastSync {
                            LabeledContent("Последнее обновление") {
                                Text(date.formatted(date: .abbreviated, time: .shortened))
                            }
                        }
                        LabeledContent("Получено измерений", value: String(store.healthSamples.count))
                        if !store.healthPendingWrites.isEmpty {
                            LabeledContent("Ожидают записи в Health", value: String(store.healthPendingWrites.count))
                        }
                    } else {
                        Button { Task { await health.connect(store) } } label: {
                            Label("Подключить Apple Health", systemImage: "heart.text.clipboard")
                        }
                        .accessibilityIdentifier("health.connect")
                        .disabled(!health.available)
                    }
                    if health.isSyncing {
                        HStack { ProgressView(); Text("Синхронизация…") }
                    }
                    if let error = health.error {
                        Text(error).foregroundStyle(.red).accessibilityIdentifier("health.error")
                    }
                } footer: {
                    Text("Обновление происходит при открытии Ритма и изменении дневника. iOS не сообщает, разрешено ли чтение. Если данные не появились, проверьте доступ в «Здоровье» → профиль → приложения → Ритм. Отключение синхронизации сохраняет ваши записи в Health.")
                }

                if !health.writeStatus.isEmpty {
                    Section("Разрешение iOS на запись") {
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
                    Button("Готово") { dismiss() }.accessibilityIdentifier("health.close")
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
        case .weight: return "Вес"
        case .energy: return "Калории"
        case .protein: return "Белки"
        case .fat: return "Жиры"
        case .carbs: return "Углеводы"
        case .fiber: return "Клетчатка"
        }
    }
}
