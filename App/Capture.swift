import Foundation
import AVFoundation
import SwiftUI
import PhotosUI
import ImageIO

struct Capture: View {
    let day: String
    let manual: Bool
    let editing: Food?
    let reusing: Food?
    let embedded: Bool
    let onLoggedDay: ((String) -> Void)?
    let onSaved: (() -> Void)?

    @EnvironmentObject private var store: Diary
    @ObservedObject private var auth = Auth.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drafts: [FoodDraft]
    @State private var expandedFood: UUID?
    @State private var correcting: FoodDraft?
    @State private var summary = ""
    @State private var photos: [CapturePhoto] = []
    @State private var cameraImage: UIImage?
    @State private var selected: [PhotosPickerItem] = []
    @State private var loadingPhotos = false
    @State private var photoLoadID = UUID()
    @State private var analysisID = UUID()
    @State private var analysisProgress = ""
    @State private var previewPhoto: CapturePhoto?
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
    @State private var showingRecents = false
    @State private var showingPrivacy = false
    @State private var showingRestaurant = false
    @State private var confirmingDelete = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    private enum Recovery { case unchecked, ready, offered, unreadable }
    @State private var recovery = Recovery.unchecked
    @State private var lastStored: CaptureDraft?
    @State private var draftDay: String?
    @State private var pickingDay = false
    @State private var confirmingDiscard = false
    @State private var confirmingBack = false
    @State private var confirmingClose = false
    @State private var pendingWrite: Task<Void, Never>?
    @State private var draftWriteFailed = false

    init(day: String, manual: Bool, editing: Food? = nil, reusing: Food? = nil, embedded: Bool = false,
         onLoggedDay: ((String) -> Void)? = nil, onSaved: (() -> Void)? = nil) {
        self.day = day
        self.manual = manual
        self.editing = editing
        self.reusing = reusing
        self.embedded = embedded
        self.onLoggedDay = onLoggedDay
        self.onSaved = onSaved
        let initialFood = editing ?? reusing.map(RecentFoods.repeatFood)
        let draft = manual || initialFood != nil ? FoodDraft(initialFood ?? Food()) : nil
        _initialDraft = State(initialValue: draft)
        _drafts = State(initialValue: draft.map { [$0] } ?? [])
    }

    private var reviewing: Bool { !drafts.isEmpty }
    private var orderReview: Bool { embedded && drafts.usesOrderReview }
    private var reviewAnimation: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.22) }
    private var loggingDay: String { draftDay ?? day }
    private var hasSheetChanges: Bool {
        guard !embedded, let first = drafts.first else { return false }
        return loggingDay != day || drafts.count > 1 || first != initialDraft
    }
    @State private var initialDraft: FoodDraft?
    private var needsRecovery: Bool { embedded && recovery != .ready }
    private var title: String {
        if editing != nil { return "Edit food" }
        if drafts.count > 1 { return "Review foods" }
        if reusing != nil { return "Review food" }
        if manual { return "New food" }
        return reviewing ? "Review foods" : "Add food"
    }

    var body: some View {
        NavigationStack {
            // Keep controls out of the save button's hit area, including
            // while the keyboard moves. The action itself retains its glass style.
            VStack(spacing: 0) {
                content
                    .scrollDismissesKeyboard(.interactively)
                    .disabled(task != nil)
                    .clipped()
                    .contentShape(Rectangle())
                if !needsRecovery { footer }
            }
            .background(Theme.bg)
            .foregroundStyle(Theme.ink)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !embedded {
                        Button("Close") {
                            if hasSheetChanges { confirmingClose = true } else { dismiss() }
                        }
                        .accessibilityIdentifier("food.close")
                        .alert("Discard unsaved changes?", isPresented: $confirmingClose) {
                            Button("Discard changes", role: .destructive) { dismiss() }
                            Button("Keep editing", role: .cancel) {}
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if embedded && !needsRecovery && !snapshot.isEmpty {
                        Button("Clear") { confirmingDiscard = true }
                            .accessibilityIdentifier("scan.clear")
                            .confirmationDialog("Discard the entire draft?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                                Button("Discard draft", role: .destructive, action: resetDraft)
                            }
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { hideKeyboard(); checkpoint() }
                }
            }
            .sheet(isPresented: $pickingDay) {
                JournalCalendarPicker(date: Binding(get: { Day.date(reviewing ? loggingDay : day) }, set: { date in
                    let key = Day.key(date)
                    draftDay = snapshot.isEmpty ? nil : key
                    if embedded { onLoggedDay?(key) }
                }), today: Day.calendar.startOfDay(for: Date()), identifier: "scan.picker",
                   onClose: { pickingDay = false })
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
                Capture(day: day, manual: true, onLoggedDay: onLoggedDay, onSaved: {
                    showingManual = false
                    onSaved?()
                })
            }
            .sheet(isPresented: $showingRecents) {
                RecentFoodsSheet(day: day, onLoggedDay: onLoggedDay, onSaved: {
                    showingRecents = false
                    onSaved?()
                })
            }
            .sheet(item: $correcting) { draft in
                CorrectionSheet(draft: draft, summary: summary) { request in
                    try await correct(request)
                }
            }
            .sheet(item: $previewPhoto) { AnalysisPhotoPreview(photo: $0) }
            .fullScreenCover(isPresented: $showingCamera) { CameraView(image: $cameraImage).ignoresSafeArea() }
            .onChange(of: cameraImage) { _, image in
                if let image, photos.count < Analyzer.maximumImages {
                    let id = UUID()
                    photoLoadID = id
                    loadingPhotos = true
                    Task {
                        let photo = await Task.detached(priority: .userInitiated) { CapturePhoto(image: image) }.value
                        guard photoLoadID == id else { return }
                        loadingPhotos = false
                        photos.append(photo)
                    }
                }
                cameraImage = nil
            }
            .task(id: selected) { await loadPhotos() }
            .alert("Unable to continue", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) {
                Button("Close", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
        .tint(Theme.accent)
        .interactiveDismissDisabled(hasSheetChanges)
        .onAppear {
            if embedded && recovery == .unchecked { checkForDraft() }
            if draftWriteFailed { checkpoint() }
        }
        .onChange(of: snapshot) { _, draft in scheduleWrite(draft) }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active || draftWriteFailed { checkpoint() }
        }
        .onDisappear {
            if embedded { checkpoint() } else { stopAnalysis() }
        }
    }

    private var content: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 14) {
                    if !needsRecovery || recovery == .offered { dateField }
                    if needsRecovery { recoveryPanel }
                    else if reviewing { review }
                    else { choosePhoto }
                }.padding()
            }
            .id(reviewing)
            .onChange(of: drafts.count) { previous, count in
                if !orderReview, previous > 0, count > previous, let id = drafts.last?.id {
                    reader.scrollTo(id, anchor: .top)
                }
            }
            .onChange(of: expandedFood) { _, id in
                if orderReview, let id {
                    withAnimation(reviewAnimation) { reader.scrollTo(id, anchor: .top) }
                }
            }
        }
    }

    @ViewBuilder private var dateField: some View {
        let key = recovery == .offered ? lastStored?.day ?? day : reviewing ? loggingDay : day
        let date = Day.date(key).formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "en_GB")))
        let label = Label("Logging for " + date, systemImage: "calendar")
            .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
        Button { pickingDay = true } label: {
            HStack {
                label
                if !needsRecovery { Image(systemName: "chevron.down").font(.caption.bold()).accessibilityHidden(true) }
            }.frame(minHeight: 44)
        }
        .disabled(needsRecovery)
        .accessibilityIdentifier(embedded || editing != nil ? "scan.day" : "food.day")
        if embedded, !needsRecovery, reviewing, loggingDay != day { draftDateNotice }
    }

    private var draftDateNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("This draft is for " + Day.date(loggingDay).formatted(.dateTime.day().month(.abbreviated).year().locale(journalLocale)))
                .font(.subheadline.weight(.medium))
            Button("Move draft to " + Day.date(day).formatted(.dateTime.day().month(.abbreviated).year().locale(journalLocale))) {
                draftDay = day
                checkpoint()
            }
            .ritmActionStyle().accessibilityIdentifier("scan.useSelectedDay")
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var choosePhoto: some View {
        HStack(spacing: 10) {
            Button { showingManual = true } label: {
                Label("Enter manually", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity, minHeight: 28)
            }.accessibilityIdentifier("scan.manual")
            Button { showingRecents = true } label: {
                Label("Recent foods", systemImage: "clock.arrow.circlepath")
                    .frame(maxWidth: .infinity, minHeight: 28)
            }.accessibilityIdentifier("scan.recent")
        }.font(.subheadline.bold()).ritmActionStyle().controlSize(.large)

        QuickRepeats(day: day, onLoggedDay: onLoggedDay) { onSaved?() }

        VStack(alignment: .leading, spacing: 12) {
            if loggingDay != day { draftDateNotice }
            Label("What did you eat?", systemImage: "text.bubble").font(.headline)
            TextField("Two eggs, toast and coffee with milk", text: $note, axis: .vertical)
                .lineLimit(3...7).accessibilityIdentifier("scan.note")
            Text("Describe your meal, add photos or do both.")
                .font(.footnote).foregroundStyle(Theme.muted)
        }.panel()

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Photos").font(.headline)
                Spacer()
                Text("\(photos.count) of \(Analyzer.maximumImages)").font(.caption).foregroundStyle(Theme.muted)
            }
            if !photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(photos) { photo in
                            Button { previewPhoto = photo } label: {
                                Image(uiImage: photo.image).resizable().scaledToFill()
                                    .frame(width: 128, height: 145).clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 16))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Preview photo for analysis")
                            .accessibilityIdentifier("scan.previewPhoto")
                            .overlay(alignment: .topTrailing) {
                                    Button { photos.removeAll { $0.id == photo.id } } label: {
                                        Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, Theme.ink.opacity(0.75)).font(.title2)
                                            .padding(6)
                                    }.accessibilityLabel("Remove photo").accessibilityIdentifier("scan.removePhoto")
                                }
                        }
                    }
                }
                Text("Tap a photo to preview what will be sent. All photos are analysed together.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            HStack {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button {
                        Task {
                            if await AVCaptureDevice.requestAccess(for: .video) { showingCamera = true }
                            else { error = "Allow camera access in iPhone Settings or choose a photo from your library." }
                        }
                    } label: {
                        Label("Camera", systemImage: "camera.fill").frame(maxWidth: .infinity)
                    }.accessibilityIdentifier("scan.camera")
                }
                PhotosPicker(selection: $selected, maxSelectionCount: max(1, Analyzer.maximumImages - photos.count), matching: .images) {
                    Label("Library", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                }.accessibilityIdentifier("scan.photos")
            }
            .font(.subheadline.bold()).ritmActionStyle().controlSize(.large)
            .disabled(photos.count >= Analyzer.maximumImages || loadingPhotos)
            if loadingPhotos { ProgressView("Loading photos…").font(.subheadline) }
            #if targetEnvironment(simulator)
            Button("Sample McDonald’s order") {
                if let image = UIImage(named: "order") { photos = [CapturePhoto(image: image)] }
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
                    Label("Nearby restaurants", systemImage: "location.fill").font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                }.accessibilityIdentifier("scan.nearby")
                Divider()
                Button { pickingRegion = true } label: {
                    HStack {
                        Text("Menu country").foregroundStyle(Theme.muted)
                        Spacer()
                        Text(RegionPicker.name(country)).multilineTextAlignment(.trailing)
                        Image(systemName: "chevron.down").font(.caption.bold())
                    }.font(.subheadline)
                }.accessibilityIdentifier("scan.country")
                TextField("Restaurant name", text: placeField($restaurant))
                    .accessibilityIdentifier("scan.restaurant")
                TextField("City", text: placeField($city)).accessibilityIdentifier("scan.city")
                if let host = URL(string: website)?.host {
                    Label(host, systemImage: "link").font(.caption).foregroundStyle(Theme.muted)
                }
            }.padding(.top, 12)
        } label: {
            Label(restaurant.isEmpty ? "Restaurant and country" : restaurant, systemImage: "mappin.and.ellipse").font(.headline)
                .accessibilityIdentifier("scan.restaurantOptions")
        }.panel()
    }

    private func placeField(_ field: Binding<String>) -> Binding<String> {
        Binding(get: { field.wrappedValue }, set: { value in
            if field.wrappedValue != value { website = "" }
            field.wrappedValue = value
        })
    }

    @ViewBuilder private var review: some View {
        if orderReview {
            orderHeader
        } else if !summary.isEmpty {
            Text(summary).font(.subheadline).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        ForEach($drafts) { $draft in
            reviewRow($draft).id(draft.id)
        }
        if editing == nil {
            Button {
                hideKeyboard()
                let draft = FoodDraft(Food())
                drafts.append(draft)
                if orderReview { expandedFood = draft.id }
            } label: {
                Label("Add another food", systemImage: "plus")
                    .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 28)
            }.ritmActionStyle().accessibilityIdentifier("food.addAnother")
        }
        if let editing, loggingDay == day {
            Button("Delete entry", role: .destructive) { confirmingDelete = true }
                .accessibilityIdentifier("food.delete")
                .confirmationDialog("Delete this food?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) {
                        store.delete(editing, day: day)
                        finishWrite()
                    }.accessibilityIdentifier("food.confirmDelete")
                }
        } else if !manual && reusing == nil {
            Button("Back to description and photos") { confirmingBack = true }
                .font(.subheadline)
                .confirmationDialog("Discard these results and edits? Your description and photos will stay.",
                                    isPresented: $confirmingBack, titleVisibility: .visible) {
                    Button("Discard results", role: .destructive) {
                        drafts.removeAll()
                        expandedFood = nil
                        summary = ""
                        checkpoint()
                    }
                }
        }
    }

    private var orderHeader: some View {
        let allSelected = drafts.allSatisfy { $0.isExcluded != true }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("What did you eat?").font(.headline)
                Spacer(minLength: 8)
                Button(allSelected ? "Deselect all" : "Select all") {
                    for index in drafts.indices { drafts[index].isExcluded = allSelected }
                }
                .font(.subheadline.bold())
                .frame(minHeight: 44)
                .accessibilityIdentifier("food.selectAll")
            }
            Text("Select foods to log. Tap a name to adjust the portion or check the source.")
                .font(.subheadline).foregroundStyle(Theme.muted)
            if !summary.isEmpty {
                DisclosureGroup("Analysis notes") {
                    Text(summary).font(.subheadline).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                }.font(.subheadline).accessibilityIdentifier("food.summary")
            }
        }
    }

    private func reviewRow(_ binding: Binding<FoodDraft>) -> some View {
        let draft = binding.wrappedValue
        let expanded = expandedFood == draft.id
        return VStack(spacing: 12) {
            if orderReview {
                OrderFoodRow(draft: binding, expanded: expanded) {
                    hideKeyboard()
                    withAnimation(reviewAnimation) { expandedFood = expanded ? nil : draft.id }
                }
            }
            if !orderReview || expanded {
                if orderReview { Divider() }
                let canCorrect = embedded && (draft.correctionComments != nil || draft.original.sourceType != "manual")
                    && (!photos.isEmpty || !note.isEmpty)
                FoodEditor(draft: binding, onCorrect: canCorrect ? {
                    hideKeyboard()
                    correcting = draft
                } : nil)
                if orderReview && draft.isExcluded == true {
                    Button("Include this food") { binding.wrappedValue.isExcluded = false }
                        .ritmActionStyle()
                        .accessibilityIdentifier("food.includeExpanded")
                }
                if drafts.count > 1 {
                    Button("Remove food", role: .destructive) {
                        expandedFood = nil
                        drafts.removeAll { $0.id == draft.id }
                    }.font(.subheadline)
                        .accessibilityLabel(draft.name.isEmpty ? "Remove food" : "Remove " + draft.name)
                        .accessibilityIdentifier("food.remove")
                }
            }
        }
        .padding(orderReview && !expanded ? 10 : 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: orderReview ? 20 : 26))
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if draftWriteFailed {
                Text("Your latest changes may be lost if the app closes. Check your available storage.")
                    .font(.footnote).foregroundStyle(Theme.ink)
            }
            if reviewing {
                let selected = drafts.selectedDrafts
                let foods = selected.compactMap(\.food)
                let ready = !selected.isEmpty && foods.count == selected.count
                let total = foods.reduce(0.0) { $0 + ($1.kcal ?? 0) * $1.multiplier }
                if let invalid = selected.first(where: { $0.problem != nil }), let problem = invalid.problem {
                    if orderReview {
                        Button {
                            withAnimation(reviewAnimation) { expandedFood = invalid.id }
                        } label: {
                            Text((invalid.name.isEmpty ? "" : invalid.name + " · ") + problem)
                                .font(.footnote.bold())
                        }.accessibilityIdentifier("food.fixSelected")
                    } else {
                        Text(problem).foregroundStyle(Theme.muted).font(.footnote)
                    }
                } else if ready {
                    MealBudgetPreview(day: loggingDay, foods: foods)
                }
                let moving = editing != nil && loggingDay != day
                let count = "\(selected.count) of \(drafts.count)"
                let action = orderReview ? (selected.isEmpty ? "Select foods · " : "Add ") + count :
                    moving ? "Move to " + Day.date(loggingDay).formatted(.dateTime.day().month(.abbreviated).locale(journalLocale)) :
                    editing == nil ? "Add to diary" : "Save"
                let approximation = foods.contains { $0.isEstimated("kcal") } ? "≈" : ""
                primaryButton(ready ? "\(action) · \(approximation)\(Int(total.rounded())) kcal" : action,
                              enabled: ready) {
                    checkpoint()
                    store.save(foods, day: loggingDay, movingFrom: moving ? day : nil)
                    if !embedded && store.error == nil { onLoggedDay?(loggingDay) }
                    finishWrite()
                }.accessibilityIdentifier("food.save")
            } else if task != nil {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(analysisProgress).font(.subheadline)
                    Spacer()
                    Button {
                        stopAnalysis()
                    } label: { Image(systemName: "stop.circle").font(.title2) }
                        .accessibilityLabel("Stop")
                }.padding(.vertical, 12)
            } else {
                DisclosureGroup(isExpanded: $showingPrivacy) {
                    Text("Ritm keeps this draft and resized photos on this device until you save or clear it. When you analyse, OpenAI receives your description, photos and restaurant details. Ritm tries to trim order numbers, payment and delivery details on recognised English Deliveroo receipts. Other images may be sent in full. Crop private details before adding photos. Apple Maps uses your location for nearby search.")
                        .font(.caption).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } label: {
                    Label("How analysis uses your data", systemImage: "info.circle")
                        .font(.caption).foregroundStyle(Theme.muted)
                }.accessibilityIdentifier("scan.privacy")
                primaryButton("Analyse with ChatGPT", enabled: (!photos.isEmpty || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) && !loadingPhotos) {
                    hideKeyboard()
                    guard auth.connected else {
                        checkpoint()
                        showingLogin = true
                        return
                    }
                    let id = UUID()
                    analysisID = id
                    analysisProgress = photos.isEmpty ? "Reading your description…" : "Preparing photos…"
                    task = Task { await analyze(id: id) }
                    checkpoint()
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
            if embedded {
                onLoggedDay?(loggingDay)
                resetDraft()
            } else { dismiss() }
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
        pendingWrite?.cancel()
        pendingWrite = nil
        photoLoadID = UUID()
        loadingPhotos = false
        selected = []
        drafts = []
        expandedFood = nil
        photos = []
        note = ""
        summary = ""
        restaurant = ""
        city = ""
        website = ""
        showingRestaurant = false
        draftDay = nil
        do {
            try store.captureDraftStore.clear()
            lastStored = nil
            recovery = .ready
            draftWriteFailed = false
        } catch {
            recovery = .unreadable
            self.error = "The local draft couldn't be removed. Try again."
        }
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
        var loaded = [CapturePhoto]()
        var failed = false
        for selection in selection.prefix(Analyzer.maximumImages - photos.count) {
            let data = try? await selection.loadTransferable(type: Data.self)
            guard !Task.isCancelled, photoLoadID == id else { return }
            guard let data else { failed = true; continue }
            let photo = await CapturePhoto.imported(data)
            guard !Task.isCancelled, photoLoadID == id else { return }
            if let photo { loaded.append(photo) } else { failed = true }
        }
        photos.append(contentsOf: loaded.prefix(max(0, Analyzer.maximumImages - photos.count)))
        if failed { error = "Some photos could not be opened. The others are ready. Try adding the missing photos again." }
    }

    @MainActor private func correct(_ request: FoodCorrection) async throws {
        let result: Analysis
        #if DEBUG
        if CorrectionFixture.enabled {
            result = Analysis(items: [CorrectionFixture.wrap(corrected: true)], summary: "Updated the tortilla.")
        } else {
            result = try await correctedAnalysis(request)
        }
        #else
        result = try await correctedAnalysis(request)
        #endif
        try Task.checkCancellation()
        guard correcting?.id == request.current.id,
              let index = drafts.firstIndex(where: { $0.id == request.current.id }),
              result.items.count == 1, let item = result.items.first,
              let updated = drafts[index].corrected(with: item, request: request) else {
            throw CorrectionError()
        }
        drafts[index] = updated
        // A one-item response cannot summarise the other items in a shared order.
        summary = drafts.count == 1 ? result.summary : ""
        checkpoint()
        correcting = nil
    }

    private func correctedAnalysis(_ request: FoodCorrection) async throws -> Analysis {
        try await Analyzer.analyze(images: photos.map(\.jpeg), note: note, restaurant: restaurant,
                                   country: country, city: city, website: website, correction: request)
    }

    private func analyze(id: UUID) async {
        guard !Task.isCancelled, analysisID == id else { return }
        defer {
            if analysisID == id {
                task = nil
                checkpoint()
            }
        }
        let images = photos.map(\.jpeg)
        do {
            let result = try await Analyzer.analyze(images: images, note: note, restaurant: restaurant,
                                                    country: country, city: city, website: website) { progress in
                if analysisID == id { analysisProgress = progress }
            }
            guard !Task.isCancelled, analysisID == id else { return }
            guard !result.items.isEmpty else {
                error = result.summary.isEmpty ? "No food found. Add more detail or choose different photos." : result.summary
                return
            }
            summary = result.summary
            drafts = FoodDraft.recognized(result.items, restaurant: restaurant)
        } catch {
            if !Task.isCancelled, analysisID == id { self.error = error.localizedDescription }
        }
    }
}

private extension Capture {
    var snapshot: CaptureDraft {
        CaptureDraft(day: loggingDay, note: note, restaurant: restaurant, city: city, website: website,
                     country: country, summary: summary, foods: drafts, photoIDs: photos.map(\.id),
                     analysing: task != nil)
    }

    @ViewBuilder var recoveryPanel: some View {
        if recovery == .unchecked {
            ProgressView()
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Label("Unfinished meal", systemImage: "square.and.pencil").font(.headline)
                if recovery == .offered, let draft = lastStored {
                    if draft.analysing {
                        Text("Analysis was interrupted. Resume to check your draft before sending it again.")
                    } else if !draft.foods.isEmpty {
                        Text("Your foods are ready to review. Nothing was added to your diary.")
                    } else {
                        Text("You can pick up where you left off. Nothing will be sent or added to your diary when you resume.")
                    }
                    primaryButton("Resume draft") { resume(draft) }
                        .accessibilityIdentifier("scan.resume")
                } else {
                    Text("This draft couldn't be opened. Try again or discard it to start a new meal.")
                    primaryButton("Try again", action: checkForDraft)
                }
                Button(role: .destructive) { confirmingDiscard = true } label: {
                    Text("Discard draft").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("scan.discard")
                .confirmationDialog("Delete this draft and its local photos?", isPresented: $confirmingDiscard,
                                    titleVisibility: .visible) {
                    Button("Discard draft", role: .destructive, action: resetDraft)
                        .accessibilityIdentifier("scan.confirmDiscard")
                }
            }.font(.subheadline).panel()
        }
    }

    func checkForDraft() {
        do {
            lastStored = try store.captureDraftStore.load()
            if let draft = lastStored {
                if draft.alreadyLogged(store.foods(draft.day)) {
                    resetDraft()
                } else {
                    recovery = .offered
                }
            } else {
                recovery = .ready
            }
        } catch {
            recovery = .unreadable
        }
    }

    func resume(_ draft: CaptureDraft) {
        do {
            photos = try store.captureDraftStore.photos(for: draft)
        } catch {
            self.error = "The photos couldn't be opened. Your draft is still here. Try again."
            return
        }
        draftDay = draft.day
        onLoggedDay?(draft.day)
        note = draft.note
        restaurant = draft.restaurant
        city = draft.city
        website = draft.website
        country = draft.country
        summary = draft.summary
        drafts = draft.foods
        recovery = .ready
        if photos.count != draft.photoIDs.count {
            error = "Some photos are missing. Check your meal and add them again if needed."
        }
        checkpoint()
    }

    func scheduleWrite(_ draft: CaptureDraft) {
        guard embedded, recovery == .ready else { return }
        pendingWrite?.cancel()
        draftDay = draft.isEmpty ? nil : draft.day
        guard !draft.isEmpty || lastStored != nil || draftWriteFailed else { return }
        guard draft != lastStored || draftWriteFailed else { return }
        if draft.isEmpty || lastStored == nil || draft.photoIDs != lastStored?.photoIDs ||
            draft.day != lastStored?.day || scenePhase != .active {
            checkpoint()
        } else {
            pendingWrite = Task {
                do { try await Task.sleep(for: .milliseconds(350)) }
                catch { return }
                guard !Task.isCancelled else { return }
                checkpoint()
            }
        }
    }

    func checkpoint() {
        guard embedded, recovery == .ready else { return }
        pendingWrite?.cancel()
        pendingWrite = nil
        let draft = snapshot
        guard draft != lastStored || draftWriteFailed else { return }
        do {
            if draft.isEmpty {
                if lastStored != nil || draftWriteFailed { try store.captureDraftStore.clear() }
                lastStored = nil
                draftDay = nil
            } else {
                draftDay = draft.day
                try store.captureDraftStore.save(draft, photos: photos)
                lastStored = draft
            }
            draftWriteFailed = false
        } catch {
            draftWriteFailed = true
        }
    }
}

private struct OrderFoodRow: View {
    @Binding var draft: FoodDraft
    let expanded: Bool
    let showDetails: () -> Void

    private var quantity: String {
        guard let food = draft.food, let calories = food.kcal else { return "Check nutrition or quantity" }
        let size = food.portionDisplay
        let approximation = food.isEstimated("kcal") ? "≈" : ""
        let energy = Int((calories * food.multiplier).rounded()).formatted(.number.locale(journalLocale))
        return (size.isEmpty ? "1 serving" : size) + " · " + approximation + energy + " kcal"
    }

    var body: some View {
        let included = draft.isExcluded != true
        let name = draft.name.isEmpty ? "New food" : draft.name
        HStack(spacing: 6) {
            Button { draft.isExcluded = included } label: {
                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(included ? Theme.accent : Theme.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel((included ? "Exclude " : "Include ") + name)
            .accessibilityAddTraits(included ? .isSelected : [])
            .accessibilityIdentifier("food.include")

            Button(action: showDetails) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(name).font(.subheadline.bold()).foregroundStyle(Theme.ink)
                        Text(quantity).font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityHint(expanded ? "Collapse food details" : "Show portion, nutrition and source")
            .accessibilityIdentifier("food.details")
        }.buttonStyle(.plain)
    }
}

private struct CorrectionError: LocalizedError {
    var errorDescription: String? { "Couldn’t update this food. Your original estimate is unchanged." }
}

private struct CorrectionSheet: View {
    let draft: FoodDraft
    let summary: String
    let update: @MainActor (FoodCorrection) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var auth = Auth.shared
    @State private var showingLogin = false
    @State private var comment = ""
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @FocusState private var focused: Bool

    private var canAnalyse: Bool {
        #if DEBUG
        if CorrectionFixture.enabled { return true }
        #endif
        return auth.connected
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(draft.name).font(.headline)
                        TextField("What should change?", text: $comment, axis: .vertical)
                            .lineLimit(3...7).focused($focused).disabled(task != nil)
                            .accessibilityIdentifier("correction.comment")
                        Divider()
                        Text("For example, “It was a high-protein tortilla, and there was no mayo.”")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }.panel()
                    if let error {
                        Text(error).font(.subheadline).foregroundStyle(.red)
                            .accessibilityIdentifier("correction.error")
                    }
                    if task != nil {
                        HStack {
                            ProgressView()
                            Text("Updating estimate…")
                        }.frame(maxWidth: .infinity)
                    } else {
                        Button {
                            focused = false
                            guard canAnalyse else { showingLogin = true; return }
                            guard let request = draft.correction(comment, summary: summary) else { return }
                            error = nil
                            task = Task { @MainActor in
                                defer { task = nil }
                                do { try await update(request) }
                                catch { if !Task.isCancelled { self.error = error.localizedDescription } }
                            }
                        } label: {
                            Text(canAnalyse ? "Update estimate" : "Sign in with ChatGPT")
                                .font(.headline).frame(maxWidth: .infinity, minHeight: 28)
                        }
                        .ritmActionStyle(prominent: true).controlSize(.large)
                        .disabled(comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("correction.submit")
                    }
                    Text("Only this food will change. ChatGPT receives the original description, photos and restaurant details, the current estimate and your comments. This uses your plan.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }.padding()
            }
            .background(Theme.bg)
            .foregroundStyle(Theme.ink)
            .navigationTitle("Correct with ChatGPT").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { task?.cancel(); dismiss() }
                }
            }
            .sheet(isPresented: $showingLogin) { LoginScreen() }
            .onAppear { focused = true }
            .onDisappear { task?.cancel() }
            .interactiveDismissDisabled(task != nil)
        }.tint(Theme.accent)
    }
}

private struct FoodEditor: View {
    @Binding var draft: FoodDraft
    let onCorrect: (() -> Void)?
    @State private var copied = false
    @FocusState private var editingQuantity: Bool
    @FocusState private var editingNutrient: String?
    @State private var editingNutrition = false
    @State private var editingMeasurements = false

    private var item: Food { draft.food ?? draft.original }

    private var source: (title: String, icon: String) {
        switch item.sourceType {
        case "verified":
            return (item.hasEstimatedNutrition ? "Website data + estimates" : "Verified against website", "checkmark.seal.fill")
        case "official": return ("Website data reported by AI", "link.circle.fill")
        case "merchant": return (item.hasEstimatedNutrition ? "Delivery menu + estimates" : "Delivery menu read by AI", "doc.text")
        case "label": return (item.hasEstimatedNutrition ? "Photo data + estimates" : "Photo data read by AI", "text.viewfinder")
        case "menu":
            return (item.hasMixedMenuNutrition ? "Menu data + estimates" : "Menu-based estimate", "doc.text")
        case "estimate": return ("Estimate", "sparkles")
        case "manual":
            return (item.hasEstimatedNutrition ? "Manual edits + estimates" : "Manual entry", "pencil")
        default: return ("Nutrition needed", "questionmark.circle")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(source.title, systemImage: source.icon)
                .font(.caption.bold()).foregroundStyle(Theme.accent)
                .accessibilityIdentifier("food.source")
            TextField("Food name", text: $draft.name)
                .font(.title3.bold()).accessibilityIdentifier("food.name")
            if draft.original.kcal == nil { nutritionEditor }
            TextField("Serving description", text: $draft.portion)
                .font(.subheadline).accessibilityIdentifier("food.portion")
            if !item.restaurant.isEmpty {
                Label(item.restaurant, systemImage: "mappin").font(.caption).foregroundStyle(Theme.muted)
            }
            Divider()
            portionControls
            if draft.original.kcal != nil || draft.consumedMultiplier != 1 { consumedNutrition }
            if let ingredients = item.ingredients, let multiplier = draft.consumedMultiplier {
                IngredientBreakdown(ingredients: ingredients, multiplier: multiplier)
            }
            if let onCorrect {
                Button(action: onCorrect) {
                    Label("Correct with ChatGPT", systemImage: "sparkles")
                        .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 28)
                }
                .ritmActionStyle()
                .disabled(draft.correctionInput == nil)
                .accessibilityIdentifier("food.correct")
            }
            if draft.original.kcal != nil {
                DisclosureGroup(isExpanded: $editingNutrition) {
                    nutritionEditor.padding(.top, 12)
                } label: {
                    Text("Edit original nutrition")
                        .font(.subheadline.bold())
                        .accessibilityIdentifier("food.nutritionEditor")
                }
            }
            if item.hasEstimatedNutrition {
                Text("≈ marks estimated values.")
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
                        Button(copied ? "Link copied" : "Copy link") {
                            UIPasteboard.general.string = raw
                            copied = true
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                } label: {
                    Text("Full link")
                }
                .font(.footnote)
            }
        }
    }

    private var portionControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Quantity").font(.headline)
                Spacer()
                TextField("—", text: $draft.quantity)
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    .focused($editingQuantity)
                    .font(.system(.title2, design: .rounded, weight: .bold)).monospacedDigit()
                    .frame(maxWidth: 140)
                    .accessibilityLabel("Food quantity").accessibilityIdentifier("food.quantity")
                Text(draft.unit.title(for: draft.quantity)).font(.subheadline).foregroundStyle(Theme.muted)
                if editingQuantity {
                    Button { draft.quantity = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.muted)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .disabled(draft.quantity.isEmpty)
                    .accessibilityLabel("Clear quantity")
                    .accessibilityIdentifier("food.quantity.clear")
                }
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
                    if draft.selectUnit(.serving) { draft.quantity = "0.5" }
                } label: { Text("½ serving").font(.caption.bold()).frame(minHeight: 22) }
                    .accessibilityIdentifier("food.half")
                Button { draft.percent = "100" } label: {
                    Text("Full amount").font(.caption.bold()).frame(minHeight: 22)
                }.accessibilityIdentifier("food.full")
                Spacer()
            }.ritmActionStyle()
            if draft.original.piecesPerServing != nil || !draft.gramsPerServing.isEmpty || !draft.millilitresPerServing.isEmpty {
                let approximate = item.portionWeightEstimated == true ? "≈" : ""
                let size = [draft.original.piecesPerServing.map { PortionUnit.piece.display(Double($0)) } ?? "",
                            draft.gramsPerServing.isEmpty ? "" : approximate + draft.gramsPerServing + " g",
                            draft.millilitresPerServing.isEmpty ? "" : approximate + draft.millilitresPerServing + " mL"]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                Text("1 serving = " + size).font(.footnote).foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("food.referenceSize")
            }
            DisclosureGroup(isExpanded: $editingMeasurements) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Serving weight").font(.subheadline)
                        Spacer()
                        TextField("Unknown", text: $draft.gramsPerServing)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 130)
                            .accessibilityLabel("Weight per serving in grams").accessibilityIdentifier("food.servingGrams")
                        Text("g").foregroundStyle(Theme.muted)
                    }
                    HStack {
                        Text("Serving volume").font(.subheadline)
                        Spacer()
                        TextField("Unknown", text: $draft.millilitresPerServing)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 130)
                            .accessibilityLabel("Volume per serving in millilitres").accessibilityIdentifier("food.servingMillilitres")
                        Text("mL").foregroundStyle(Theme.muted)
                    }
                    Text("Enter a serving weight or volume to use those units. Converting between grams and millilitres requires both.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }.padding(.top, 12)
            } label: {
                Text("Serving weight and volume").font(.subheadline)
                    .accessibilityIdentifier("food.measurements")
            }
        }
    }

    private var consumedNutrition: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("FOR THE SELECTED QUANTITY").font(.caption2.bold()).tracking(1).foregroundStyle(Theme.muted)
            Text(total(draft.kcal, field: "kcal") + " kcal")
                .font(.system(.title, design: .rounded, weight: .bold))
                .accessibilityIdentifier("food.consumedCalories")
            HStack {
                totalMetric("Protein", draft.protein, "protein")
                totalMetric("Fat", draft.fat, "fat")
                totalMetric("Carbs", draft.carbs, "carbs")
                totalMetric("Fibre", draft.fiber, "fiber")
            }
            if let food = draft.food, food.sugars != nil || food.saturatedFat != nil || food.sodium != nil {
                DisclosureGroup {
                    VStack(spacing: 12) {
                        ForEach(LabelNutrient.allCases, id: \.self) { nutrient in
                            let value = food[keyPath: nutrient.field].map { $0 * food.multiplier }
                            LabelNutrientRow(nutrient: nutrient, amount: value.map(NutrientAmount.complete) ?? .unknown)
                                .accessibilityIdentifier("food.consumed." + nutrient.rawValue)
                        }
                    }.padding(.top, 10)
                } label: {
                    Text("More for this quantity").font(.subheadline)
                        .accessibilityIdentifier("food.moreNutrition")
                }
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.bg, in: RoundedRectangle(cornerRadius: 18))
    }

    private func total(_ value: String, field: String) -> String {
        guard let value = Double(value.replacingOccurrences(of: ",", with: ".")), value.isFinite, value >= 0,
              let multiplier = draft.consumedMultiplier, (value * multiplier).isFinite else { return "—" }
        let amount = draft.macroDisplay(field, multiplier: multiplier)
            ?? (value * multiplier).formatted(.number.locale(journalLocale).grouping(.never).precision(.fractionLength(0...1)))
        return (item.isEstimated(field) ? "≈" : "") + amount
    }

    private func totalMetric(_ label: String, _ value: String, _ field: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption2).foregroundStyle(Theme.muted)
            Text(total(value, field: field) + " g").font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var nutritionEditor: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Calories").font(.subheadline.bold())
                Spacer()
                numberField("Calories", "kcal", $draft.kcal)
                    .multilineTextAlignment(.trailing).font(.title3.bold()).frame(maxWidth: 110)
                Text("kcal").font(.subheadline).foregroundStyle(Theme.muted)
            }
            HStack {
                grams("Protein", "protein", $draft.protein)
                grams("Fat", "fat", $draft.fat)
            }
            HStack {
                grams("Carbs", "carbs", $draft.carbs)
                grams("Fibre", "fiber", $draft.fiber)
            }
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 12) {
                    labelField("Saturated fat", "saturatedFat", $draft.saturatedFat)
                    labelField("Total sugars", "sugars", $draft.sugars)
                    Divider()
                    labelField("Salt", "salt", $draft.salt)
                    labelField("Sodium", "sodium", $draft.sodium, unit: "mg")
                    Text("Enter salt or sodium. The other field updates automatically. Leave unknown values blank.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }.padding(.top, 12)
            } label: {
                Text("More nutrients").font(.subheadline)
                    .accessibilityIdentifier("food.moreEditor")
            }
            if let warning = nutrientWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.footnote.weight(.medium))
                    .accessibilityIdentifier("food.nutrientWarning")
            }
            Text("Values for " + PortionUnit.serving.display(draft.original.servingCount ?? 1) + ". Change the quantity to scale them. Leave unknown macros blank.")
                .font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    private var nutrientWarning: String? {
        guard let food = draft.food, food.sourceType == "manual" else { return nil }
        if let sugars = food.sugars, let carbs = food.carbs, sugars > carbs {
            return "Total sugars exceed carbs. Check both amounts."
        }
        if let saturated = food.saturatedFat, let fat = food.fat, saturated > fat {
            return "Saturated fat exceeds total fat. Check both amounts."
        }
        return nil
    }

    private func numberField(_ name: String, _ id: String, _ value: Binding<String>) -> some View {
        let estimated = item.isEstimated(id)
        let rounded = editingNutrient == id ? nil : draft.macroDisplay(id)
        // Keep the original binding untouched when the field switches between display and edit.
        let input = Binding<String>(get: { rounded ?? value.wrappedValue }, set: { text in
            if text != rounded && text != value.wrappedValue { value.wrappedValue = text }
        })
        return HStack(spacing: 4) {
            if estimated {
                Text("≈").foregroundStyle(Theme.muted).accessibilityHidden(true)
            }
            TextField("—", text: input)
                .focused($editingNutrient, equals: id)
                .keyboardType(.decimalPad).monospacedDigit()
                .accessibilityLabel(estimated ? "\(name), estimated" : name)
                .accessibilityIdentifier("food." + id)
        }
    }

    private func grams(_ name: String, _ id: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name + ", g").font(.caption).foregroundStyle(Theme.muted)
            numberField(name, id, value).font(.body.bold())
        }
        .padding(.horizontal, 13).padding(.vertical, 10)
        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 14))
    }

    private func labelField(_ name: String, _ id: String, _ value: Binding<String>, unit: String = "g") -> some View {
        HStack {
            Text(name).font(.subheadline)
            Spacer()
            numberField(name + ", " + unit, id, value)
                .multilineTextAlignment(.trailing).frame(maxWidth: 110)
            Text(unit).font(.subheadline).foregroundStyle(Theme.muted)
        }
    }
}

private struct RegionPicker: View {
    var select: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    static func name(_ code: String) -> String {
        Locale(identifier: "en_GB").localizedString(forRegionCode: code) ?? code
    }

    private static let countries = Locale.Region.isoRegions.map(\.identifier).filter { $0.count == 2 }
        .sorted { name($0).localizedCompare(name($1)) == .orderedAscending }

    private func matches(_ code: String) -> Bool {
        if query.isEmpty || code.localizedCaseInsensitiveContains(query) { return true }
        let russian = Locale(identifier: "ru").localizedString(forRegionCode: code) ?? ""
        return Self.name(code).localizedCaseInsensitiveContains(query) || russian.localizedCaseInsensitiveContains(query)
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
            }.navigationTitle("Menu country")
                .searchable(text: $query, prompt: "Country or code")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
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

private struct AnalysisPhotoPreview: View {
    let photo: CapturePhoto
    @Environment(\.dismiss) private var dismiss
    @State private var preview: Data?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if let preview, let image = UIImage(data: preview) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .accessibilityLabel("Photo for analysis")
                        .accessibilityIdentifier("scan.preview")
                    Text(preview == photo.jpeg
                         ? "The whole photo will be sent. Check for private details."
                         : "The order header and footer were trimmed. Check that all your food is visible.")
                        .font(.subheadline).multilineTextAlignment(.center)
                } else { ProgressView() }
            }
            .padding().frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bg).foregroundStyle(Theme.ink)
            .navigationTitle("Photo for analysis").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }.accessibilityIdentifier("scan.previewClose")
            } }
            .task { preview = await ReceiptPrivacy.prepare(photo.jpeg) }
        }
    }
}
