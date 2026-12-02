import Foundation
import AVFoundation
import SwiftUI
import PhotosUI
import ImageIO

struct FoodDraft: Identifiable {
    let original: Food
    var id: UUID { original.id }
    var name: String
    var portion: String
    var kcal: String
    var protein: String
    var fat: String
    var carbs: String
    var fiber: String
    var percent: String

    init(_ item: Food) {
        original = item
        name = item.name
        portion = item.portion
        kcal = Self.format(item.kcal)
        protein = Self.format(item.protein)
        fat = Self.format(item.fat)
        carbs = Self.format(item.carbs)
        fiber = Self.format(item.fiber)
        percent = Self.format(100 * item.multiplier)
    }

    static func format(_ value: Double?) -> String {
        value?.formatted(.number.locale(Locale(identifier: "ru_RU"))
            .grouping(.never).precision(.fractionLength(0...6))) ?? ""
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func number(_ text: String, limit: Double, preserving original: Double? = nil) -> Double? {
        let displayed = trimmed(text)
        let input = displayed.replacingOccurrences(of: ",", with: ".")
        guard input.allSatisfy({ $0.isNumber || $0 == "." }),
              let number = Double(input), number.isFinite, (0...limit).contains(number) else { return nil }
        if let original, (0...limit).contains(original), displayed == Self.format(original) { return original }
        return number
    }

    var problem: String? {
        guard !trimmed(name).isEmpty else { return "Введите название блюда" }
        guard number(kcal, limit: 50_000) != nil else { return "Укажите калорийность от 0 до 50 000 ккал" }
        guard [protein, fat, carbs, fiber].allSatisfy({
            trimmed($0).isEmpty || number($0, limit: 10_000) != nil
        }) else { return "Укажите от 0 до 10 000 г или оставьте поле пустым" }
        guard let amount = number(percent, limit: 1000), amount >= 0.01 else {
            return "Укажите от 0,01 до 1000 % порции"
        }
        return nil
    }

    var food: Food? {
        guard problem == nil else { return nil }
        var item = original
        item.name = trimmed(name)
        item.portion = trimmed(portion)
        item.kcal = number(kcal, limit: 50_000, preserving: original.kcal)
        item.protein = number(protein, limit: 10_000, preserving: original.protein)
        item.fat = number(fat, limit: 10_000, preserving: original.fat)
        item.carbs = number(carbs, limit: 10_000, preserving: original.carbs)
        item.fiber = number(fiber, limit: 10_000, preserving: original.fiber)
        if item != original {
            item.sourceType = "manual"
            item.estimatedFields = original.unchangedEstimatedFields(in: item)
            if original.sourceType != "manual" && !original.note.isEmpty {
                item.note = "До правки. " + original.note
            }
        }
        item.multiplier = (number(percent, limit: 1000) ?? 100) / 100
        return item
    }
}

struct Capture: View {
    let day: String
    let manual: Bool
    let editing: Food?

    @EnvironmentObject private var store: Diary
    @ObservedObject private var auth = Auth.shared
    @Environment(\.dismiss) private var dismiss
    @State private var drafts: [FoodDraft]
    @State private var summary = ""
    @State private var image: UIImage?
    @State private var selected: PhotosPickerItem?
    @State private var restaurant = ""
    @State private var city = ""
    @State private var website = ""
    @State private var note = ""
    @AppStorage("foodRegion") private var country = "GB"
    @State private var pickingRegion = false
    @State private var pickingPlace = false
    @State private var showingCamera = false
    @State private var showingLogin = false
    @State private var confirmingDelete = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    init(day: String, manual: Bool, editing: Food? = nil) {
        self.day = day
        self.manual = manual
        self.editing = editing
        _drafts = State(initialValue: manual || editing != nil ? [FoodDraft(editing ?? Food())] : [])
    }

    private var reviewing: Bool { !drafts.isEmpty }
    private var title: String {
        if editing != nil { return "Редактировать" }
        if manual { return "Новое блюдо" }
        return reviewing ? "Проверка блюд" : "Анализ фото"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if reviewing { review } else { choosePhoto }
                }.padding()
            }
            .id(reviewing)
            .scrollDismissesKeyboard(.interactively)
            .disabled(task != nil)
            .background(Theme.bg)
            .foregroundStyle(Theme.ink)
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Готово", action: hideKeyboard)
                }
            }
            .sheet(isPresented: $pickingPlace) {
                Nearby { place in
                    restaurant = place.name
                    city = place.city
                    website = place.website
                    if !place.country.isEmpty { country = place.country.uppercased() }
                }
            }
            .sheet(isPresented: $pickingRegion) {
                RegionPicker { code in
                    if country != code {
                        city = ""
                        website = ""
                        country = code
                    }
                }
            }
            .sheet(isPresented: $showingLogin) { LoginScreen() }
            .fullScreenCover(isPresented: $showingCamera) { CameraView(image: $image).ignoresSafeArea() }
            .task(id: selected) { await loadPhoto() }
            .onDisappear { task?.cancel() }
            .alert("Не удалось продолжить", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) {
                Button("Закрыть", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
        .tint(Theme.accent)
    }

    @ViewBuilder private var choosePhoto: some View {
        VStack(spacing: 14) {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity).frame(height: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .accessibilityLabel("Выбранный снимок")
            } else {
                Image(systemName: "viewfinder.circle.fill").font(.system(size: 42)).foregroundStyle(Theme.accent)
                Text("Блюдо или скриншот заказа")
                    .font(.headline).multilineTextAlignment(.center)
            }
            HStack {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button {
                        Task {
                            if await AVCaptureDevice.requestAccess(for: .video) {
                                showingCamera = true
                            } else {
                                error = "Разрешите доступ к камере в настройках iPhone или выберите снимок из Фото."
                            }
                        }
                    } label: {
                        Label("Камера", systemImage: "camera.fill").frame(maxWidth: .infinity)
                    }.accessibilityIdentifier("scan.camera")
                }
                PhotosPicker(selection: $selected, matching: .images) {
                    Label("Из Фото", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                }.accessibilityIdentifier("scan.photos")
            }
            .font(.subheadline.bold()).buttonStyle(.bordered).controlSize(.large)
            #if targetEnvironment(simulator)
            Button("Пример заказа McDonald’s") {
                image = UIImage(named: "order")
                restaurant = "McDonald's"
                country = "GB"
                website = "https://www.mcdonalds.com/gb/en-gb.html"
                city = ""
                note = ""
            }.font(.subheadline).accessibilityIdentifier("scan.sample")
            #endif
        }
        .disabled(selected != nil)
        .overlay { if selected != nil { ProgressView().padding().background(.regularMaterial, in: Circle()) } }
        .panel()

        VStack(alignment: .leading, spacing: 13) {
            Button { pickingPlace = true } label: {
                HStack {
                    Label("Рестораны рядом", systemImage: "location.fill").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold())
                }
            }.accessibilityIdentifier("scan.nearby")
            Divider()
            Button { pickingRegion = true } label: {
                HStack {
                    Text("Страна меню").foregroundStyle(Theme.muted)
                    Spacer()
                    Text(RegionPicker.name(country)).multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.down").font(.caption.bold())
                }.font(.subheadline)
            }.accessibilityIdentifier("scan.country")
            TextField("Название ресторана", text: placeField($restaurant))
                .accessibilityIdentifier("scan.restaurant")
            TextField("Город", text: placeField($city)).accessibilityIdentifier("scan.city")
            if let host = URL(string: website)?.host {
                Label(host, systemImage: "link").font(.caption).foregroundStyle(Theme.muted)
            }
        }.panel()
        VStack(alignment: .leading, spacing: 10) {
            Text("Детали для анализа").font(.headline)
            TextField("Вес порции, соус или состав", text: $note, axis: .vertical)
                .lineLimit(2...6).accessibilityIdentifier("scan.note")
        }.panel()
        Text("OpenAI получит снимок, комментарий, страну и данные выбранного ресторана. Для поиска мест геопозицию используют Карты Apple.")
            .font(.footnote).foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
    }

    private func placeField(_ field: Binding<String>) -> Binding<String> {
        Binding(get: { field.wrappedValue }, set: { value in
            if field.wrappedValue != value { website = "" }
            field.wrappedValue = value
        })
    }

    @ViewBuilder private var review: some View {
        if !summary.isEmpty {
            Text(summary).font(.subheadline).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        ForEach($drafts) { $draft in
            VStack(spacing: 12) {
                FoodEditor(draft: $draft)
                if drafts.count > 1 {
                    Button("Убрать из заказа", role: .destructive) {
                        let id = draft.id
                        drafts.removeAll { $0.id == id }
                    }.font(.subheadline)
                }
            }.panel()
        }
        if let editing {
            Button("Удалить запись", role: .destructive) { confirmingDelete = true }
                .accessibilityIdentifier("food.delete")
                .confirmationDialog("Удалить блюдо?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                    Button("Удалить", role: .destructive) {
                        store.delete(editing, day: day)
                        finishWrite()
                    }.accessibilityIdentifier("food.confirmDelete")
                }
        } else if !manual {
            Button("Вернуться к снимку") {
                drafts.removeAll()
                summary = ""
            }.font(.subheadline)
        }
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if reviewing {
                let foods = drafts.compactMap(\.food)
                let total = foods.reduce(0.0) { $0 + ($1.kcal ?? 0) * $1.multiplier }
                if let problem = drafts.compactMap(\.problem).first {
                    Text(problem).foregroundStyle(Theme.muted).font(.footnote)
                }
                let action = editing == nil ? "В дневник" : "Сохранить"
                let approximation = foods.contains { $0.isEstimated("kcal") } ? "≈" : ""
                primaryButton(foods.count == drafts.count ? "\(action) · \(approximation)\(Int(total.rounded())) ккал" : action,
                              enabled: foods.count == drafts.count) {
                    store.save(foods, day: day)
                    finishWrite()
                }.accessibilityIdentifier("food.save")
            } else if task != nil {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Анализируем снимок и ищем данные…").font(.subheadline)
                    Spacer()
                    Button {
                        task?.cancel()
                        task = nil
                    } label: { Image(systemName: "stop.circle").font(.title2) }
                        .accessibilityLabel("Остановить")
                }.padding(.vertical, 12)
            } else if !auth.connected {
                primaryButton("Войти через ChatGPT") { showingLogin = true }
                    .accessibilityIdentifier("scan.login")
            } else {
                primaryButton("Распознать с ChatGPT", enabled: image != nil && selected == nil) {
                    hideKeyboard()
                    task = Task { await analyze() }
                }.accessibilityIdentifier("scan.analyze")
            }
        }
        .padding(.horizontal).padding(.vertical, 10).background(Theme.bg)
    }

    private func primaryButton(_ title: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).foregroundStyle(enabled ? Color.white : Theme.muted)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(enabled ? Theme.accent : Theme.ink.opacity(0.08), in: Capsule())
        }.buttonStyle(.plain).disabled(!enabled)
    }

    private func finishWrite() {
        if let problem = store.error {
            // Surface the diary error on the active sheet and keep unsaved edits.
            store.error = nil
            error = problem
        } else {
            dismiss()
        }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func loadPhoto() async {
        guard let selected else { return }
        defer { if !Task.isCancelled { self.selected = nil } }
        let data = try? await selected.loadTransferable(type: Data.self)
        guard !Task.isCancelled else { return }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048
        ]
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            error = "Не получилось открыть фото. Выберите другой снимок."
            return
        }
        image = UIImage(cgImage: thumb)
    }

    private func analyze() async {
        defer { if !Task.isCancelled { task = nil } }
        guard let image else { return }
        // Render only pixels so EXIF and GPS metadata never reach the analyzer.
        let scale = min(image.scale, 2048 / max(image.size.width, image.size.height))
        let rect = CGRect(origin: .zero, size: CGSize(width: image.size.width * scale, height: image.size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let jpeg = UIGraphicsImageRenderer(size: rect.size, format: format).jpegData(withCompressionQuality: 0.86) {
            UIColor.white.setFill()
            $0.fill(rect)
            image.draw(in: rect)
        }
        do {
            let result = try await Analyzer.analyze(image: jpeg, note: note, restaurant: restaurant,
                                                    country: country, city: city, website: website)
            guard !Task.isCancelled else { return }
            guard !result.items.isEmpty else {
                error = result.summary.isEmpty ? "Блюдо не найдено. Добавьте описание или смените фото." : result.summary
                return
            }
            summary = result.summary
            drafts = result.items.map { raw in
                var item = raw
                if item.restaurant.isEmpty { item.restaurant = restaurant }
                return FoodDraft(item)
            }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

private struct FoodEditor: View {
    @Binding var draft: FoodDraft
    @State private var copied = false

    private var item: Food { draft.food ?? draft.original }

    private var source: (title: String, icon: String) {
        switch item.sourceType {
        case "verified":
            return (item.hasEstimatedNutrition ? "Сайт + оценка" : "Сверено с сайтом", "checkmark.seal.fill")
        case "official": return ("Данные с сайта по версии ИИ", "link.circle.fill")
        case "label": return (item.hasEstimatedNutrition ? "Снимок + оценка" : "Данные со снимка по версии ИИ", "text.viewfinder")
        case "menu":
            return (item.hasMixedMenuNutrition ? "Данные меню + оценка" : "Оценка по меню", "doc.text")
        case "estimate": return ("Приблизительная оценка", "sparkles")
        case "manual":
            return (item.hasEstimatedNutrition ? "Ручная правка + оценка" : "Ручной ввод", "pencil")
        default: return ("Нужны данные", "questionmark.circle")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(source.title, systemImage: source.icon)
                .font(.caption.bold()).foregroundStyle(Theme.accent)
                .accessibilityIdentifier("food.source")
            TextField("Название блюда", text: $draft.name)
                .font(.title3.bold()).accessibilityIdentifier("food.name")
            TextField("Размер порции, например 250 г", text: $draft.portion)
                .font(.subheadline).accessibilityIdentifier("food.portion")
            if !item.restaurant.isEmpty {
                Label(item.restaurant, systemImage: "mappin").font(.caption).foregroundStyle(Theme.muted)
            }
            Divider()
            HStack {
                Text("На всю порцию").font(.subheadline.bold())
                Spacer()
                numberField("Калории", "kcal", $draft.kcal)
                    .multilineTextAlignment(.trailing).font(.title3.bold()).frame(maxWidth: 100)
                Text("ккал").font(.subheadline).foregroundStyle(Theme.muted)
            }
            VStack(spacing: 8) {
                HStack {
                    grams("Белки", "protein", $draft.protein)
                    grams("Жиры", "fat", $draft.fat)
                }
                HStack {
                    grams("Углеводы", "carbs", $draft.carbs)
                    grams("Клетчатка", "fiber", $draft.fiber)
                }
            }
            if item.hasEstimatedNutrition {
                Text("Знак ≈ отмечает оценочные значения.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            Text("Неизвестные значения оставьте пустыми.")
                .font(.footnote).foregroundStyle(Theme.muted)
            Divider()
            HStack {
                Text("Съедено").font(.subheadline.bold())
                Spacer()
                fraction("½", "50", "half")
                fraction("Всё", "100", "full")
                numberField("Процент порции", "percent", $draft.percent)
                    .multilineTextAlignment(.trailing).frame(maxWidth: 60)
                Text("%").foregroundStyle(Theme.muted)
            }
            if let food = draft.food, food.multiplier != 1, let kcal = food.kcal {
                let approximation = food.isEstimated("kcal") ? "≈" : ""
                Text("В дневник попадёт \(approximation)\(Int((kcal * food.multiplier).rounded())) ккал. БЖУ и клетчатка также пересчитаются.")
                    .font(.footnote).foregroundStyle(Theme.accent)
            }
            if !item.note.isEmpty {
                Text(verbatim: item.note).font(.footnote).foregroundStyle(Theme.muted)
            }
            if let raw = item.sourceURL, let url = URL(string: raw), let host = url.host,
               url.scheme == "https", url.user == nil, url.password == nil {
                Link(destination: url) {
                    Label(host, systemImage: "arrow.up.right.square")
                        .font(.subheadline.bold()).foregroundStyle(Theme.accent)
                }.accessibilityIdentifier("food.citation")
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(verbatim: raw).font(.caption).textSelection(.enabled)
                        Button(copied ? "Ссылка скопирована" : "Скопировать ссылку") {
                            UIPasteboard.general.string = raw
                            copied = true
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                } label: {
                    Text("Полная ссылка")
                }
                .font(.footnote)
            }
        }
    }

    private func numberField(_ name: String, _ id: String, _ value: Binding<String>) -> some View {
        let estimated = item.isEstimated(id)
        return HStack(spacing: 4) {
            if estimated {
                Text("≈").foregroundStyle(Theme.muted).accessibilityHidden(true)
            }
            TextField("—", text: value)
                .keyboardType(.decimalPad).monospacedDigit()
                .accessibilityLabel(estimated ? "\(name), приблизительно" : name)
                .accessibilityIdentifier("food." + id)
        }
    }

    private func grams(_ name: String, _ id: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name + ", г").font(.caption).foregroundStyle(Theme.muted)
            numberField(name, id, value).font(.body.bold())
        }
        .padding(.horizontal, 13).padding(.vertical, 10)
        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 14))
    }

    private func fraction(_ label: String, _ value: String, _ id: String) -> some View {
        Button { draft.percent = value } label: {
            Text(label).font(.subheadline.bold()).foregroundStyle(Theme.ink)
                .frame(minWidth: 43, minHeight: 36)
                .background(draft.percent == value ? Theme.lime : Theme.bg, in: Capsule())
        }
        .buttonStyle(.plain).accessibilityIdentifier("food." + id)
    }
}

private struct RegionPicker: View {
    var select: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    static func name(_ code: String) -> String {
        Locale(identifier: "ru").localizedString(forRegionCode: code) ?? code
    }

    private static let countries = Locale.Region.isoRegions.map(\.identifier).filter { $0.count == 2 }
        .sorted { name($0).localizedCompare(name($1)) == .orderedAscending }

    private func matches(_ code: String) -> Bool {
        if query.isEmpty || code.localizedCaseInsensitiveContains(query) { return true }
        let english = Locale(identifier: "en").localizedString(forRegionCode: code) ?? ""
        return Self.name(code).localizedCaseInsensitiveContains(query) || english.localizedCaseInsensitiveContains(query)
    }

    var body: some View {
        NavigationStack {
            List(Self.countries.filter(matches), id: \.self) { code in
                Button {
                    select(code)
                    dismiss()
                } label: {
                    HStack {
                        Text(Self.name(code)).foregroundStyle(Theme.ink)
                        Spacer()
                        Text(code).foregroundStyle(Theme.muted)
                    }
                }
            }.navigationTitle("Страна меню")
                .searchable(text: $query, prompt: "Страна или код")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
    }
}

private struct CameraView: UIViewControllerRepresentable {
    @Binding var image: UIImage?
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ camera: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let view: CameraView
        init(_ view: CameraView) { self.view = view }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            view.image = info[.originalImage] as? UIImage
            view.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { view.dismiss() }
    }
}
