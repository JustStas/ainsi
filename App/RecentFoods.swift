import Foundation
import SwiftUI

enum RecentFoods {
    struct Entry: Identifiable {
        var id: UUID
        let searchText: String
        let food: Food
        var day: String?
    }

    static func entries(in history: [LoggedFood], favourites: [Food] = [], query: String = "") -> [Entry] {

        var entries = [Entry]()
        var positions = [Identity: Int]()

        func include(_ food: Food, day: String? = nil) {
            guard food.sourceType != "apple_health" else { return }
            let identity = Identity(food)
            if let index = positions[identity] {
                // A favourite is a copy with its own UUID. Keep the log row selected
                // when the user stars or unstars it while choosing a meal.
                if entries[index].day == nil, let day {
                    entries[index].id = food.id
                    entries[index].day = day
                }
            } else {
                positions[identity] = entries.count
                entries.append(Entry(id: food.id, searchText: identity.name + " " + identity.restaurant,
                                     food: food, day: day))
            }
        }

        for food in favourites { include(food) }
        let newestFirst = history.enumerated().sorted {
            $0.element.day == $1.element.day ? $0.offset < $1.offset : $0.element.day > $1.element.day
        }
        for (_, entry) in newestFirst {
            include(entry.food, day: entry.day)
        }
        return matches(entries, query: query)
    }

    @concurrent static func shortcuts(in history: [LoggedFood]) async -> [Food] {
        entries(in: history).map(\.food)
    }

    static func matches(_ entries: [Entry], query: String) -> [Entry] {
        let terms = normalized(query).split(separator: " ")
        guard !terms.isEmpty else { return entries }
        return entries.filter { entry in terms.allSatisfy { entry.searchText.contains($0) } }
    }

    static func repeatFood(_ food: Food) -> Food {
        var repeated = food
        repeated.id = UUID()
        return repeated
    }

    static func repeatDrafts(_ foods: [Food]) -> [FoodDraft] {
        foods.map {
            var draft = FoodDraft(repeatFood($0))
            if foods.count > 1 { draft.isExcluded = false }
            return draft
        }
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_GB"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // Only the saved identity and harmless name formatting are ignored. Nutrition,
    // quantity, measurements and provenance remain separate choices in the picker.
    struct Identity: Hashable {
        let name, portion, sourceType, note, restaurant: String
        let kcal, protein, fat, carbs, fiber: Double?
        let sugars, saturatedFat, sodium: Double?
        let sourceURL: String?
        let estimatedFields: [String]?
        let multiplier: Double
        let servingCount, gramsPerServing, millilitresPerServing: Double?
        let portionWeightEstimated: Bool?
        let portionUnit: PortionUnit?
        let piecesPerServing: Int?
        let countUnit: FoodCountUnit?
        let quality, publishedQuality: [String: Double]?
        let rejectedQuality: Set<String>
        let ingredients: [FoodIngredient]?
        let plantFoods: [String]?
        let productIngredients: String?

        init(_ food: Food) {
            name = normalized(food.name)
            portion = food.portion
            kcal = food.kcal
            protein = food.protein
            fat = food.fat
            carbs = food.carbs
            fiber = food.fiber
            sugars = food.sugars
            saturatedFat = food.saturatedFat
            sodium = food.sodium
            sourceURL = food.sourceURL
            sourceType = food.sourceType
            estimatedFields = food.estimatedFields.map { Array(Set($0)).sorted() }
            note = food.note
            multiplier = food.multiplier
            restaurant = normalized(food.restaurant)
            servingCount = food.servingCount
            gramsPerServing = food.gramsPerServing
            millilitresPerServing = food.millilitresPerServing
            portionWeightEstimated = food.portionWeightEstimated
            portionUnit = food.portionUnit
            piecesPerServing = food.resolvedPiecesPerServing
            countUnit = food.countUnit
            quality = food.quality
            publishedQuality = food.publishedQuality
            rejectedQuality = Set(food.rejectedQuality ?? [])
            ingredients = food.ingredients
            plantFoods = food.plantFoods
            productIngredients = food.productIngredients
        }
    }
}

private extension Food {
    var repeatDetails: String {
        let amount = diaryQuantity
        let serving = multiplier == 1 && !portion.isEmpty ? portion : portionDisplay
        let measurement = amount.isEmpty ? (serving.isEmpty ? "1 serving" : serving) : amount
        guard let kcal else { return measurement }
        return measurement + " · " + FoodDraft.format(kcal * multiplier) + " kcal"
    }
}

struct FavouriteButton: View {
    @Environment(\.ainsiTheme) private var theme
    let food: Food
    var compact = false
    var identifier: String? = nil
    @EnvironmentObject private var store: Diary

    var body: some View {
        let saved = store.isFavourite(food)
        let title = saved ? "Remove from favorites" : "Add to favorites"
        let symbol = saved ? "heart.fill" : "heart"
        Button { store.toggleFavourite(food) } label: {
            if compact {
                Image(systemName: symbol)
                    .foregroundStyle(theme.accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel(title + ", " + food.name)
            } else {
                Label(title, systemImage: symbol)
            }
        }
        .accessibilityIdentifier(identifier ?? (compact ? "recent.favourite" : "food.favourite"))
    }
}

/// Common compact summary for history, favorites and search. Keep the full
/// strings for accessibility, searching and the portion editor.
private struct RepeatFoodSummary: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    let food: Food
    let targets: MacroTargets?
    var detailed = false

    private var portion: String {
        if food.countUnit != nil { return food.compactPortion }
        let quantity = food.diaryQuantity
        let description = food.multiplier == 1 && !food.portion.isEmpty ? food.portion : food.portionDisplay
        if quantity.isEmpty { return description.isEmpty ? "1 serving" : description }
        if description.hasSuffix(" · " + quantity) { return description }
        if description.isEmpty || description == quantity || description == "1 serving" { return quantity }
        return description + " · " + quantity
    }

    var body: some View {
        let energy = food.kcal.map { NutrientAmount.complete($0 * food.multiplier).formatted(unit: "kcal") } ?? "—"
        let stacked = typeSize.isAccessibilitySize || detailed
        HStack(spacing: 11) {
            FoodIconBadge(food: food, targets: targets, size: detailed ? 38 : 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: food.name)
                    .font(.body.weight(.semibold))
                    .lineLimit(2).truncationMode(.tail)
                if detailed && !food.restaurant.isEmpty {
                    Text(verbatim: food.restaurant).font(.footnote).foregroundStyle(theme.muted).lineLimit(1)
                }
                Text(verbatim: stacked ? food.repeatDetails : portion)
                    .font(.footnote).foregroundStyle(theme.muted).lineLimit(stacked ? 2 : 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !stacked {
                Text(energy).font(.subheadline.weight(.medium)).monospacedDigit().fixedSize()
            }
        }
        .foregroundStyle(theme.ink).multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([food.name, food.restaurant, portion, energy].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

struct MealShortcuts: View {
    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var store: Diary
    let day: String
    @Binding var isPresenting: Bool
    @Binding var foodList: RecentFoodsSheet.Request?
    @Binding var favorites: Bool
    let onLoggedDay: ((String) -> Void)?
    let onSaved: (() -> Void)?
    @State private var recent: [Food]?
    @State private var editing: Food?
    @State private var pending: Food?
    @State private var warning: FoodSaveWarning?
    @State private var failure: String?

    var body: some View {
        let foods = favorites ? store.favourites : recent ?? []
        LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
            Section {
                if !favorites && recent == nil {
                    ProgressView().padding(.vertical, 22)
                } else if foods.isEmpty {
                    VStack(spacing: 6) {
                        Text(favorites ? "No favorites yet" : "No recent foods").font(.headline)
                        Text(favorites ? "Tap the heart in your diary to save a food here." : "Foods you log will appear here for next time.")
                            .font(.subheadline).foregroundStyle(theme.muted)
                    }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 22)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(foods) { food in
                            shortcut(food)
                                .overlay(alignment: .top) {
                                    if food.id != foods.first?.id { Divider().padding(.leading, 55) }
                                }
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 16).padding(.trailing, 10)
                    .background(theme.panel, in: Theme.panelShape)
                }
            } header: {
                controls(isEmpty: foods.isEmpty)
                    .padding(.vertical, 8)
                    .background(theme.bg)
            }
        }
        .task(id: store.mealRevision) {
            let foods = await RecentFoods.shortcuts(in: store.loggedFoods)
            guard !Task.isCancelled else { return }
            recent = foods
        }
        .onChange(of: editing != nil || warning != nil) { _, presented in
            isPresenting = presented
        }
        .sheet(item: $editing) { food in
            Capture(day: day, manual: false, reusing: food,
                    onLoggedDay: onLoggedDay, onSaved: { editing = nil; onSaved?() })
        }
        .foodSaveConfirmation($warning) { confirmed in
            guard let pending, day == confirmed.day else { return }
            add(pending, confirmed: confirmed)
        }
        .alert("Unable to add food", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    private func controls(isEmpty: Bool) -> some View {
        HStack(spacing: 8) {
            Picker("Food history", selection: $favorites) {
                Text("Recent").tag(false)
                Text("Favorites").tag(true)
            }.pickerStyle(.segmented)
                .accessibilityIdentifier("scan.history")
            Button { foodList = .init(favoritesOnly: favorites, focusSearch: false) } label: {
                Image(systemName: "checklist").font(.body.weight(.semibold))
                    .foregroundStyle(theme.positive)
                    .frame(width: 44, height: 44).background(theme.panel, in: Circle())
            }
            .disabled(isEmpty)
            .accessibilityLabel(favorites ? "Select multiple favorites" : "Select multiple recent foods")
            .accessibilityIdentifier("scan.selectMultiple")
            Button { foodList = .init(favoritesOnly: favorites, focusSearch: true) } label: {
                Image(systemName: "magnifyingglass").font(.body.weight(.semibold))
                    .frame(width: 44, height: 44).background(theme.panel, in: Circle())
            }
            .accessibilityLabel(favorites ? "Search favorites" : "Search recent foods")
            .accessibilityIdentifier("scan.search")
        }
        .buttonStyle(.plain)
    }

    private func shortcut(_ food: Food) -> some View {
        HStack(spacing: 8) {
            Button { editing = food } label: {
                RepeatFoodSummary(food: food, targets: store.targets(on: day)?.macros)
                    .padding(.vertical, 8).contentShape(Rectangle())
            }
            .accessibilityHint("Review and change the portion")
            .accessibilityIdentifier("shortcut.food")
            .contextMenu { FavouriteButton(food: food) }
            Button { add(food) } label: {
                Image(systemName: "plus").font(.body.bold()).foregroundStyle(theme.positive)
                    .frame(width: 35, height: 35).background(theme.positive.opacity(0.12), in: Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel([food.kcal == nil ? "Review " + food.name : "Add " + food.name,
                                 food.restaurant, food.repeatDetails,
                                 "Logging for " + Day.date(day).formatted(.dateTime.day().month(.wide).locale(journalLocale))]
                                .filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityIdentifier("shortcut.add")
        }
    }

    private func add(_ food: Food, confirmed: FoodSaveWarning? = nil) {
        // Compare against a new identity even when repeating a food on its original day.
        let copy = RecentFoods.repeatFood(food)
        guard FoodDraft(copy).food != nil else {
            editing = copy
            return
        }
        if let notice = store.foodSaveWarning(for: [copy], day: day), notice != confirmed {
            pending = food
            warning = notice
            return
        }
        pending = nil
        guard store.quickAdd(food, day: day) else {
            failure = store.error ?? "Changes couldn’t be saved."
            store.error = nil
            return
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onLoggedDay?(day)
        onSaved?()
    }
}

// MARK: - Recent foods and favorites

struct RecentFoodsSheet: View {
    struct Request: Identifiable {
        let id = UUID()
        let favoritesOnly: Bool
        let focusSearch: Bool
    }

    @Environment(\.ainsiTheme) private var theme
    let day: String
    let onLoggedDay: ((String) -> Void)?
    let onSaved: () -> Void
    let request: Request
    private var favoritesOnly: Bool { request.favoritesOnly }
    @EnvironmentObject private var store: Diary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""
    @State private var catalogue: [RecentFoods.Entry] = []
    @State private var selectedFoods: [RecentFoods.Entry] = []
    @State private var reviewing = false
    @State private var manual = false
    @State private var additions: [RecentFoods.Entry] = []
    @State private var saveError: String?
    @State private var saveWarning: FoodSaveWarning?
    @FocusState private var searching: Bool

    private func addToSelection(_ foods: [Food]) {
        let rows = foods.flatMap { RecentFoods.entries(in: [], favourites: [$0]) }
        additions.append(contentsOf: rows)
        selectedFoods.append(contentsOf: rows)
        query = ""
        manual = false
    }

    private func reloadCatalogue() {
        if favoritesOnly {
            catalogue = RecentFoods.entries(in: [], favourites: store.favourites)
            // Re-saving a selected favorite creates a new snapshot ID. Keep one selected row.
            let byFood = Dictionary(uniqueKeysWithValues: catalogue.map { (RecentFoods.Identity($0.food), $0) })
            selectedFoods = selectedFoods.map { byFood[RecentFoods.Identity($0.food)] ?? $0 }
        } else {
            catalogue = RecentFoods.entries(in: store.loggedFoods)
        }
    }

    private func toggle(_ food: RecentFoods.Entry) {
        if let index = selectedFoods.firstIndex(where: { $0.id == food.id }) { selectedFoods.remove(at: index) }
        else { selectedFoods.append(food) }
    }

    private func saveFavorites(confirmed: FoodSaveWarning? = nil) {
        guard !selectedFoods.isEmpty else { return }
        let foods = selectedFoods.map { RecentFoods.repeatFood($0.food) }
        if let warning = store.foodSaveWarning(for: foods, day: day), warning != confirmed {
            saveWarning = warning
            return
        }
        guard store.save(foods, day: day) else {
            saveError = store.error ?? "Changes couldn't be saved."
            store.error = nil
            return
        }
        selectedFoods.removeAll()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onLoggedDay?(day)
        onSaved()
    }

    var body: some View {
        // Keep selected snapshots reachable even after unstarring a favourite.
        let ids = Set((catalogue + additions).map(\.id))
        let retained = selectedFoods.filter { !ids.contains($0.id) }
        let entries = RecentFoods.matches(additions + retained + catalogue, query: query)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Label("Logging for " + Day.date(day).formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "en_GB"))), systemImage: "calendar")
                        .font(.subheadline).foregroundStyle(theme.muted)
                        .accessibilityIdentifier("recent.day")
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(theme.muted)
                        TextField("Search food or restaurant", text: $query)
                            .autocorrectionDisabled().focused($searching)
                            .onAppear { searching = request.focusSearch }
                            .accessibilityIdentifier("recent.search")
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle.fill").frame(minWidth: 44, minHeight: 44) }
                                .accessibilityLabel("Clear search")
                        }
                    }.padding(14).background(theme.panel, in: RoundedRectangle(cornerRadius: 16))
                    if entries.isEmpty {
                        if !favoritesOnly {
                            Button(selectedFoods.isEmpty ? "Add manually" : "Add manually to selection") {
                                searching = false
                                manual = true
                            }
                            .ainsiActionStyle().accessibilityIdentifier("recent.manual")
                            .frame(maxWidth: .infinity)
                        }
                        emptyState
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(entries) { entry in
                                foodCard(entry)
                            }
                        }
                    }
                }.padding()
            }
            .clipped().contentShape(Rectangle())
            .onChange(of: store.mealRevision, initial: true) { reloadCatalogue() }
            .onChange(of: store.favourites) { if favoritesOnly { reloadCatalogue() } }
            .scrollDismissesKeyboard(.interactively)
            .background(theme.bg).foregroundStyle(theme.ink)
            .navigationTitle(favoritesOnly ? "Favorites" : "Recent foods")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                // A keyboard can leave the empty-search action underneath the
                // sticky action. Give the search result the full height.
                if !selectedFoods.isEmpty && !(searching && entries.isEmpty) {
                    let count = selectedFoods.count
                    let action = favoritesOnly ? "Add" : "Review"
                    Button {
                        searching = false
                        if favoritesOnly { saveFavorites() }
                        else { reviewing = true }
                    } label: {
                        VStack(spacing: 2) {
                            Text("\(action) \(count) \(count == 1 ? "food" : "foods")")
                                .font(.headline)
                            let total = selectedFoods.map(\.food).total(\.kcal)
                            Text(shortDate + (total.complete ? " · " + FoodDraft.format(total.value.rounded()) + " kcal" : ""))
                                .font(.caption)
                        }.frame(maxWidth: .infinity, minHeight: 32)
                    }.ainsiActionStyle(prominent: true).controlSize(.large)
                        .accessibilityIdentifier(favoritesOnly ? "recent.add" : "recent.review")
                        .padding().background(theme.bg)
                }
            }
            .foodSaveConfirmation($saveWarning) { saveFavorites(confirmed: $0) }
            .alert("Unable to add foods", isPresented: Binding(
                get: { saveError != nil }, set: { if !$0 { saveError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: { Text(saveError ?? "") }
            .sheet(isPresented: $reviewing) {
                Capture(day: day, manual: false, repeating: selectedFoods.map(\.food), onLoggedDay: onLoggedDay,
                        onSaved: { reviewing = false; onSaved() })
            }
            .sheet(isPresented: $manual) {
                Capture(day: day, manual: true, initialName: query.trimmingCharacters(in: .whitespacesAndNewlines),
                        onAddToSelection: selectedFoods.isEmpty ? nil : addToSelection, onLoggedDay: onLoggedDay,
                        onSaved: { manual = false; onSaved() })
            }
        }.tint(theme.accent)
    }

    @ViewBuilder private var emptyState: some View {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ContentUnavailableView("No matching foods", systemImage: "magnifyingglass",
                                   description: Text("Try a food name or restaurant."))
        } else if favoritesOnly {
            ContentUnavailableView("No favorites yet", systemImage: "heart",
                                   description: Text("Tap the heart next to a food in your diary or Recent foods to save it here."))
        } else {
            ContentUnavailableView("No recent foods", systemImage: "clock.arrow.circlepath",
                                   description: Text("Foods you log will appear here for next time."))
        }
    }

    private var shortDate: String {
        Day.date(day).formatted(.dateTime.day().month(.abbreviated).locale(journalLocale))
    }

    private func foodCard(_ entry: RecentFoods.Entry) -> some View {
        let selected = selectedFoods.contains { $0.id == entry.id }
        let selection = Button { toggle(entry) } label: {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.title2).foregroundStyle(selected ? theme.accent : theme.muted)
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel((selected ? "Deselect " : "Select ") + entry.food.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("recent.select")
        let details = Button { toggle(entry) } label: { row(entry) }
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint(selected ? "Deselect this food" : "Select this food")
            .accessibilityIdentifier("recent.food")
        let favourite = FavouriteButton(food: entry.food, compact: true)
        return Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    HStack { selection; Spacer(); favourite }
                    details
                }
            } else {
                HStack(spacing: 8) { selection; details; favourite }
            }
        }
        .buttonStyle(.plain)
        .panel()
    }

    private func row(_ entry: RecentFoods.Entry) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            RepeatFoodSummary(food: entry.food, targets: store.targets(on: day)?.macros, detailed: true)
            if let day = entry.day {
                Text("Last logged " + Day.date(day).formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "en_GB"))))
                    .font(.caption2).foregroundStyle(theme.muted)
            }
        }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }
}

extension View {
    func foodSaveConfirmation(_ pending: Binding<FoodSaveWarning?>,
                              onConfirm: @escaping (FoodSaveWarning) -> Void) -> some View {
        alert(pending.wrappedValue?.title ?? "Save changes?", isPresented: Binding(
            get: { pending.wrappedValue != nil },
            set: { if !$0 { pending.wrappedValue = nil } }
        ), presenting: pending.wrappedValue) { warning in
            Button(warning.confirmTitle) { onConfirm(warning) }
                .accessibilityIdentifier("food.confirmSave")
            Button("Cancel", role: .cancel) {}
        } message: { warning in
            Text(warning.message)
        }
    }
}
