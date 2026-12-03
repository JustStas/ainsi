import Foundation
import SwiftUI

enum RecentFoods {
    struct Entry {
        let food: Food
        var day: String?
    }

    static func entries(in history: [LoggedFood], favourites: [Food] = [], query: String = "") -> [Entry] {
        let terms = normalized(query).split(separator: " ")
        var entries = [Entry]()
        var positions = [Identity: Int]()

        func include(_ food: Food, day: String? = nil) {
            guard food.sourceType != "apple_health" else { return }
            let identity = Identity(food)
            guard terms.allSatisfy({ identity.name.contains($0) || identity.restaurant.contains($0) }) else { return }
            if let index = positions[identity] {
                if entries[index].day == nil { entries[index].day = day }
            } else {
                positions[identity] = entries.count
                entries.append(Entry(food: food, day: day))
            }
        }

        for food in favourites { include(food) }
        let newestFirst = history.enumerated().sorted {
            $0.element.day == $1.element.day ? $0.offset < $1.offset : $0.element.day > $1.element.day
        }
        for (_, entry) in newestFirst { include(entry.food, day: entry.day) }
        return entries
    }

    static func repeatFood(_ food: Food) -> Food {
        var repeated = food
        repeated.id = UUID()
        return repeated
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
            piecesPerServing = food.piecesPerServing
        }
    }
}

private extension Food {
    var repeatDetails: String {
        let portion = portionDisplay.isEmpty ? "1 serving" : portionDisplay
        guard let kcal else { return portion }
        return portion + " · " + (isEstimated("kcal") ? "≈" : "") + FoodDraft.format(kcal * multiplier) + " kcal"
    }
}

struct FavouriteButton: View {
    let food: Food
    var compact = false
    @EnvironmentObject private var store: Diary

    var body: some View {
        let saved = store.isFavourite(food)
        let title = saved ? "Remove from favourites" : "Add to favourites"
        let symbol = saved ? "heart.fill" : "heart"
        Button { store.toggleFavourite(food) } label: {
            if compact {
                Image(systemName: symbol)
                    .foregroundStyle(Theme.accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel(title + ", " + food.name)
            } else {
                Label(title, systemImage: symbol)
            }
        }
        .accessibilityIdentifier(compact ? "recent.favourite" : "food.favourite")
    }
}

struct QuickRepeats: View {
    let day: String
    let onLoggedDay: ((String) -> Void)?
    let onSaved: () -> Void
    @EnvironmentObject private var store: Diary
    @State private var selectedFood: Food?

    var body: some View {
        if !store.favourites.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(store.favourites) { food in
                        Button { selectedFood = food } label: {
                            HStack {
                                Image(systemName: "heart.fill").foregroundStyle(Theme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(food.name).font(.subheadline.bold())
                                    Text([food.repeatDetails, food.restaurant].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(Theme.muted)
                                }.lineLimit(1).frame(maxWidth: 220, alignment: .leading)
                            }
                            .padding(.vertical, 10).padding(.horizontal, 16)
                            .background(.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Review this favourite before logging it.")
                        .accessibilityIdentifier("scan.favourite")
                        .contextMenu { FavouriteButton(food: food) }
                    }
                }
            }
            .sheet(item: $selectedFood) { food in
                Capture(day: day, manual: false, reusing: food, onLoggedDay: onLoggedDay, onSaved: {
                    selectedFood = nil
                    onSaved()
                })
            }
        }
    }
}

// MARK: - Recent food picker

struct RecentFoodsSheet: View {
    let day: String
    let onLoggedDay: ((String) -> Void)?
    let onSaved: () -> Void
    @EnvironmentObject private var store: Diary
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selectedFood: Food?

    var body: some View {
        let entries = RecentFoods.entries(in: store.loggedFoods, favourites: store.favourites, query: query)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Label("Logging for " + Day.date(day).formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "en_GB"))), systemImage: "calendar")
                        .font(.subheadline).foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("recent.day")
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                        TextField("Search food or restaurant", text: $query)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("recent.search")
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .accessibilityLabel("Clear search")
                        }
                    }.padding(14).background(.white, in: RoundedRectangle(cornerRadius: 16))
                    if entries.isEmpty {
                        ContentUnavailableView(query.isEmpty ? "No recent foods" : "No matching foods",
                                               systemImage: "clock.arrow.circlepath",
                                               description: Text(query.isEmpty ? "Foods you log will appear here for next time." : "Try a food name or restaurant."))
                            .frame(maxWidth: .infinity)
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(entries, id: \.food.id) { entry in
                                HStack(spacing: 8) {
                                    Button { selectedFood = entry.food } label: { row(entry) }
                                        .accessibilityIdentifier("recent.food")
                                    FavouriteButton(food: entry.food, compact: true)
                                }.buttonStyle(.plain).panel()
                            }
                        }
                    }
                }.padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg).foregroundStyle(Theme.ink)
            .navigationTitle("Recent foods")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .sheet(item: $selectedFood) { food in
                Capture(day: day, manual: false, reusing: food, onLoggedDay: onLoggedDay, onSaved: {
                    selectedFood = nil
                    onSaved()
                })
            }
        }.tint(Theme.accent)
    }

    private func row(_ entry: RecentFoods.Entry) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(entry.food.name).font(.headline)
            if !entry.food.restaurant.isEmpty {
                Text(entry.food.restaurant).font(.subheadline).foregroundStyle(Theme.muted)
            }
            Text(entry.food.repeatDetails).font(.caption).foregroundStyle(Theme.muted)
            if let day = entry.day {
                Text("Last logged " + Day.date(day).formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "en_GB"))))
                    .font(.caption2).foregroundStyle(Theme.muted)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }
}
