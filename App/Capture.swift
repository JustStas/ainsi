import Foundation
import AVFoundation
import SwiftUI
import PhotosUI
import ImageIO

struct Capture: View {
    let day: String
    let manual: Bool
    let editing: Food?
    let embedded: Bool
    let onSaved: (() -> Void)?

    @EnvironmentObject private var store: Diary
    @ObservedObject private var auth = Auth.shared
    @Environment(\.dismiss) private var dismiss
    @State private var drafts: [FoodDraft]
    @State private var summary = ""
    private struct Photo: Identifiable {
        let id = UUID()
        let image: UIImage
    }
    @State private var photos: [Photo] = []
    @State private var cameraImage: UIImage?
    @State private var selected: [PhotosPickerItem] = []
    @State private var loadingPhotos = false
    @State private var photoLoadID = UUID()
    @State private var analysisID = UUID()
    @State private var restaurant = ""
    @State private var city = ""
    @State private var website = ""
    @State private var note = ""
    @AppStorage("foodRegion") private var country = "GB"
    @State private var pickingRegion = false
    @State private var pickingPlace = false
    @State private var showingCamera = false
    @State private var showingLogin = false
    @State private var showingManual = false
    @State private var showingRestaurant = false
    @State private var confirmingDelete = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    init(day: String, manual: Bool, editing: Food? = nil, embedded: Bool = false, onSaved: (() -> Void)? = nil) {
        self.day = day
        self.manual = manual
        self.editing = editing
        self.embedded = embedded
        self.onSaved = onSaved
        _drafts = State(initialValue: manual || editing != nil ? [FoodDraft(editing ?? Food())] : [])
    }

    private var reviewing: Bool { !drafts.isEmpty }
    private var title: String {
        if editing != nil { return "Редактировать" }
        if manual { return "Новое блюдо" }
        return reviewing ? "Проверка блюд" : "Добавить еду"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if embedded {
                        Label("В дневник за " + Day.date(day).formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "ru_RU"))), systemImage: "calendar")
                            .font(.subheadline).foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("scan.day")
                    }
                    if reviewing { review } else { choosePhoto }
                }.padding()
            }
            .id(reviewing)
            .scrollDismissesKeyboard(.interactively)
            .disabled(task != nil)
            .background(Theme.bg)
            .foregroundStyle(Theme.ink)
            .captureActionBar { footer }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !embedded { Button("Закрыть") { dismiss() } }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if embedded && (!photos.isEmpty || !note.isEmpty || reviewing) {
                        Button("Очистить", action: resetDraft).accessibilityIdentifier("scan.clear")
                    }
                }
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
            .sheet(isPresented: $showingManual) {
                Capture(day: day, manual: true, onSaved: {
                    showingManual = false
                    onSaved?()
                })
            }
            .fullScreenCover(isPresented: $showingCamera) { CameraView(image: $cameraImage).ignoresSafeArea() }
            .onChange(of: cameraImage) { _, image in
                if let image, photos.count < Analyzer.maximumImages { photos.append(Photo(image: image)) }
                cameraImage = nil
            }
            .task(id: selected) { await loadPhotos() }
            .onDisappear {
                if !embedded { stopAnalysis() }
            }
            .alert("Не удалось продолжить", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) {
                Button("Закрыть", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
        .tint(Theme.accent)
    }

    @ViewBuilder private var choosePhoto: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Что вы съели?", systemImage: "text.bubble").font(.headline)
            TextField("Например: два яйца, тост и кофе с молоком", text: $note, axis: .vertical)
                .lineLimit(3...7).accessibilityIdentifier("scan.note")
            Text("Можно описать еду, приложить фото или сделать и то и другое.")
                .font(.footnote).foregroundStyle(Theme.muted)
        }.panel()

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Фотографии").font(.headline)
                Spacer()
                Text("\(photos.count) из \(Analyzer.maximumImages)").font(.caption).foregroundStyle(Theme.muted)
            }
            if !photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(photos) { photo in
                            Image(uiImage: photo.image).resizable().scaledToFill()
                                .frame(width: 128, height: 145).clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                                .accessibilityLabel("Выбранный снимок")
                                .overlay(alignment: .topTrailing) {
                                    Button { photos.removeAll { $0.id == photo.id } } label: {
                                        Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, Theme.ink.opacity(0.75)).font(.title2)
                                            .padding(6)
                                    }.accessibilityLabel("Убрать фото").accessibilityIdentifier("scan.removePhoto")
                                }
                        }
                    }
                }
                Text("Несколько ракурсов одного блюда или меню вместе с заказом будут разобраны одним запросом.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            HStack {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button {
                        Task {
                            if await AVCaptureDevice.requestAccess(for: .video) { showingCamera = true }
                            else { error = "Разрешите доступ к камере в настройках iPhone или выберите снимок из Фото." }
                        }
                    } label: {
                        Label("Камера", systemImage: "camera.fill").frame(maxWidth: .infinity)
                    }.accessibilityIdentifier("scan.camera")
                }
                PhotosPicker(selection: $selected, maxSelectionCount: max(1, Analyzer.maximumImages - photos.count), matching: .images) {
                    Label("Из Фото", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                }.accessibilityIdentifier("scan.photos")
            }
            .font(.subheadline.bold()).ritmActionStyle().controlSize(.large)
            .disabled(photos.count >= Analyzer.maximumImages || loadingPhotos)
            if loadingPhotos { ProgressView("Загружаем снимки…").font(.subheadline) }
            #if targetEnvironment(simulator)
            Button("Пример заказа McDonald’s") {
                if let image = UIImage(named: "order") { photos = [Photo(image: image)] }
                restaurant = "McDonald's"
                country = "GB"
                website = "https://www.mcdonalds.com/gb/en-gb.html"
                city = ""
                note = ""
            }.font(.subheadline).accessibilityIdentifier("scan.sample")
            #endif
        }.panel()

        DisclosureGroup(isExpanded: $showingRestaurant) {
            VStack(alignment: .leading, spacing: 13) {
                Button { pickingPlace = true } label: {
                    Label("Рестораны рядом", systemImage: "location.fill").font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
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
            }.padding(.top, 12)
        } label: {
            Label(restaurant.isEmpty ? "Ресторан и страна" : restaurant, systemImage: "mappin.and.ellipse").font(.headline)
                .accessibilityIdentifier("scan.restaurantOptions")
        }.panel()
        Button { showingManual = true } label: {
            Label("Ввести вручную", systemImage: "square.and.pencil").font(.headline)
                .frame(maxWidth: .infinity)
        }.ritmActionStyle().controlSize(.large).accessibilityIdentifier("scan.manual")
        Text("OpenAI получит описание, выбранные снимки, страну и сведения о ресторане. Геопозицию для поиска мест используют Карты Apple.")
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
            Button("Вернуться к описанию и фото") {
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
                    Text("Анализируем еду и ищем данные…").font(.subheadline)
                    Spacer()
                    Button {
                        stopAnalysis()
                    } label: { Image(systemName: "stop.circle").font(.title2) }
                        .accessibilityLabel("Остановить")
                }.padding(.vertical, 12)
            } else if !auth.connected {
                primaryButton("Войти через ChatGPT") { showingLogin = true }
                    .accessibilityIdentifier("scan.login")
            } else {
                primaryButton("Распознать с ChatGPT", enabled: (!photos.isEmpty || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) && !loadingPhotos) {
                    hideKeyboard()
                    let id = UUID()
                    analysisID = id
                    task = Task { await analyze(id: id) }
                }.accessibilityIdentifier("scan.analyze")
            }
        }
        .padding(.horizontal).padding(.vertical, 10)
    }

    private func primaryButton(_ title: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 28)
        }.ritmActionStyle(prominent: true).controlSize(.large).disabled(!enabled)
    }

    private func finishWrite() {
        if let problem = store.error {
            // Surface the diary error on the active sheet and keep unsaved edits.
            store.error = nil
            error = problem
        } else {
            if embedded { resetDraft() } else { dismiss() }
            onSaved?()
        }
    }

    private func stopAnalysis() {
        analysisID = UUID()
        task?.cancel()
        task = nil
    }

    private func resetDraft() {
        stopAnalysis()
        photoLoadID = UUID()
        loadingPhotos = false
        selected = []
        drafts = []
        photos = []
        note = ""
        summary = ""
        restaurant = ""
        city = ""
        website = ""
        showingRestaurant = false
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func loadPhotos() async {
        let selection = selected
        guard !selection.isEmpty else { return }
        let id = UUID()
        photoLoadID = id
        loadingPhotos = true
        defer {
            if photoLoadID == id {
                loadingPhotos = false
                if !Task.isCancelled { selected = [] }
            }
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048
        ]
        var loaded = [Photo]()
        var failed = false
        for selection in selection.prefix(Analyzer.maximumImages - photos.count) {
            let data = try? await selection.loadTransferable(type: Data.self)
            guard !Task.isCancelled, photoLoadID == id else { return }
            if let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
               let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                loaded.append(Photo(image: UIImage(cgImage: thumb)))
            } else { failed = true }
        }
        photos.append(contentsOf: loaded.prefix(max(0, Analyzer.maximumImages - photos.count)))
        if failed { error = "Некоторые фото не открылись. Остальные загружены; попробуйте добавить недостающие снимки ещё раз." }
    }

    private func jpeg(_ image: UIImage) -> Data {
        // Render only pixels so EXIF and GPS metadata never reach the analyzer.
        let scale = min(image.scale, 2048 / max(image.size.width, image.size.height))
        let rect = CGRect(origin: .zero, size: CGSize(width: image.size.width * scale, height: image.size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: rect.size, format: format).jpegData(withCompressionQuality: 0.86) {
            UIColor.white.setFill()
            $0.fill(rect)
            image.draw(in: rect)
        }
    }

    private func analyze(id: UUID) async {
        defer { if analysisID == id { task = nil } }
        let images = photos.map { jpeg($0.image) }
        do {
            let result = try await Analyzer.analyze(images: images, note: note, restaurant: restaurant,
                                                    country: country, city: city, website: website)
            guard !Task.isCancelled, analysisID == id else { return }
            guard !result.items.isEmpty else {
                error = result.summary.isEmpty ? "Блюдо не найдено. Уточните описание или выберите другие фото." : result.summary
                return
            }
            summary = result.summary
            drafts = result.items.map { raw in
                var item = raw
                if item.restaurant.isEmpty { item.restaurant = restaurant }
                return FoodDraft(item)
            }
        } catch {
            if !Task.isCancelled, analysisID == id { self.error = error.localizedDescription }
        }
    }
}

private extension View {
    @ViewBuilder func captureActionBar<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if #available(iOS 26, *) {
            safeAreaBar(edge: .bottom, spacing: 0, content: content)
        } else {
            safeAreaInset(edge: .bottom, spacing: 0) { content().background(Theme.bg) }
        }
    }
}

private struct FoodEditor: View {
    @Binding var draft: FoodDraft
    @State private var copied = false
    @State private var editingNutrition = false
    @State private var editingMeasurements = false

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
            TextField("Описание порции", text: $draft.portion)
                .font(.subheadline).accessibilityIdentifier("food.portion")
            if !item.restaurant.isEmpty {
                Label(item.restaurant, systemImage: "mappin").font(.caption).foregroundStyle(Theme.muted)
            }
            Divider()
            portionControls
            consumedNutrition
            DisclosureGroup(isExpanded: $editingNutrition) {
                nutritionEditor.padding(.top, 12)
            } label: {
                Text("Пищевая ценность · на " + FoodDraft.format(draft.original.servingCount ?? 1) + " порц.")
                    .font(.subheadline.bold())
                    .accessibilityIdentifier("food.nutritionEditor")
            }
            if item.hasEstimatedNutrition {
                Text("Знак ≈ отмечает оценочные значения.")
                    .font(.footnote).foregroundStyle(Theme.muted)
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
        .onAppear { if draft.original.kcal == nil { editingNutrition = true } }
    }

    private var portionControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Количество").font(.headline)
                Spacer()
                TextField("1", text: $draft.quantity)
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    .font(.system(.title2, design: .rounded, weight: .bold)).monospacedDigit()
                    .frame(maxWidth: 140)
                    .accessibilityLabel("Количество еды").accessibilityIdentifier("food.quantity")
                Text(draft.unit.title).font(.subheadline).foregroundStyle(Theme.muted)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(draft.availableUnits) { unit in
                        Button { _ = draft.selectUnit(unit) } label: {
                            Text(unit.title).font(.subheadline.bold())
                                .frame(minHeight: 28)
                        }.ritmActionStyle(prominent: draft.unit == unit)
                            .accessibilityIdentifier("food.unit." + unit.rawValue)
                            .accessibilityAddTraits(draft.unit == unit ? .isSelected : [])
                    }
                }
            }
            HStack(spacing: 8) {
                Button {
                    if draft.selectUnit(.serving) { draft.quantity = "0,5" }
                } label: { Text("½ порции").font(.caption.bold()).frame(minHeight: 22) }
                    .accessibilityIdentifier("food.half")
                Button { draft.percent = "100" } label: {
                    Text("Всё").font(.caption.bold()).frame(minHeight: 22)
                }.accessibilityIdentifier("food.full")
                Spacer()
            }.ritmActionStyle()
            if !draft.gramsPerServing.isEmpty || !draft.millilitresPerServing.isEmpty {
                let approximate = item.portionWeightEstimated == true ? "≈" : ""
                let size = [draft.gramsPerServing.isEmpty ? "" : approximate + draft.gramsPerServing + " г",
                            draft.millilitresPerServing.isEmpty ? "" : approximate + draft.millilitresPerServing + " мл"]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                Text("1 порция = " + size).font(.footnote).foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("food.referenceSize")
            }
            DisclosureGroup(isExpanded: $editingMeasurements) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Вес 1 порции").font(.subheadline)
                        Spacer()
                        TextField("Неизвестен", text: $draft.gramsPerServing)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 130)
                            .accessibilityLabel("Вес одной порции, граммы").accessibilityIdentifier("food.servingGrams")
                        Text("г").foregroundStyle(Theme.muted)
                    }
                    HStack {
                        Text("Объём 1 порции").font(.subheadline)
                        Spacer()
                        TextField("Неизвестен", text: $draft.millilitresPerServing)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 130)
                            .accessibilityLabel("Объём одной порции, миллилитры").accessibilityIdentifier("food.servingMillilitres")
                        Text("мл").foregroundStyle(Theme.muted)
                    }
                    Text("Укажите известный вес или объём — появятся соответствующие единицы. Граммы и миллилитры не считаются равными.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }.padding(.top, 12)
            } label: {
                Text("Вес и объём порции").font(.subheadline)
                    .accessibilityIdentifier("food.measurements")
            }
        }
    }

    private var consumedNutrition: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("НА ВЫБРАННОЕ КОЛИЧЕСТВО").font(.caption2.bold()).tracking(1).foregroundStyle(Theme.muted)
            Text(total(draft.kcal, field: "kcal") + " ккал")
                .font(.system(.title, design: .rounded, weight: .bold))
                .accessibilityIdentifier("food.consumedCalories")
            HStack {
                totalMetric("Белки", draft.protein, "protein")
                totalMetric("Жиры", draft.fat, "fat")
                totalMetric("Углеводы", draft.carbs, "carbs")
                totalMetric("Клетчатка", draft.fiber, "fiber")
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.bg, in: RoundedRectangle(cornerRadius: 18))
    }

    private func total(_ value: String, field: String) -> String {
        guard let value = Double(value.replacingOccurrences(of: ",", with: ".")), value.isFinite, value >= 0,
              let multiplier = draft.consumedMultiplier, (value * multiplier).isFinite else { return "—" }
        return (item.isEstimated(field) ? "≈" : "") + (value * multiplier).formatted(.number.locale(Locale(identifier: "ru_RU")).grouping(.never).precision(.fractionLength(0...1)))
    }

    private func totalMetric(_ label: String, _ value: String, _ field: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption2).foregroundStyle(Theme.muted)
            Text(total(value, field: field) + " г").font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var nutritionEditor: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Калории").font(.subheadline.bold())
                Spacer()
                numberField("Калории", "kcal", $draft.kcal)
                    .multilineTextAlignment(.trailing).font(.title3.bold()).frame(maxWidth: 110)
                Text("ккал").font(.subheadline).foregroundStyle(Theme.muted)
            }
            HStack {
                grams("Белки", "protein", $draft.protein)
                grams("Жиры", "fat", $draft.fat)
            }
            HStack {
                grams("Углеводы", "carbs", $draft.carbs)
                grams("Клетчатка", "fiber", $draft.fiber)
            }
            Text("Исходные данные пересчитываются под выбранное количество. Неизвестные значения оставьте пустыми.")
                .font(.footnote).foregroundStyle(Theme.muted)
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
