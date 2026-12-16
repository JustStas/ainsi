import SwiftUI

/// One set of valid keys for the analysis schema, saved meals and offline lookup.
/// Only the icon name is stored. The same portion can have a different tint on another day.
enum FoodIcon {
    enum Role: Equatable {
        case protein, fat, carbs, water, coffee

        static func contribution(of food: Food, to targets: MacroTargets?) -> Self {
            if food.isPlainWater { return .water }
            guard let targets else { return .coffee }

            // Use the displayed portion only for the zero check. Compare the
            // exact ratios below, since portion size scales all three equally.
            let hasVisibleMacro = [food.protein, food.fat, food.carbs].contains { grams in
                guard let grams, let whole = PortionUnit.roundedMacroGrams(grams * food.multiplier) else { return false }
                return whole > 0
            }
            guard hasVisibleMacro else { return .coffee }

            var winner = Self.coffee
            var largest = 0.0
            func consider(_ role: Self, _ grams: Double?, _ goal: Double?) {
                guard let grams, grams.isFinite, grams > 0,
                      let goal, goal.isFinite, goal > 0 else { return }
                let contribution = grams / goal
                if contribution > largest {
                    largest = contribution
                    winner = role
                }
            }
            // Keep Overview's order on ties.
            consider(.protein, food.protein, targets.protein)
            consider(.fat, food.fat, targets.fat)
            consider(.carbs, food.carbs, targets.carbs)
            return winner
        }

        func colors(in theme: Theme) -> (ink: Color, fill: Color) {
            let dark = theme.heroAppearance == .dark
            let macro: KeyPath<Theme, Color>
            switch self {
            case .protein: macro = \.protein
            case .fat: macro = \.fat
            case .carbs: macro = \.carbs
            case .water:
                return dark ? (Color(red: 0.36, green: 0.85, blue: 1), .cyan.opacity(0.14))
                    : (Color(red: 0.07, green: 0.39, blue: 0.65), .blue.opacity(0.12))
            case .coffee:
                return dark ? (Color(red: 0.94, green: 0.72, blue: 0.56), .brown.opacity(0.22))
                    : (Color(red: 0.46, green: 0.25, blue: 0.12), .brown.opacity(0.17))
            }
            let color = theme[keyPath: macro]
            // Slightly increase contrast on the thin line art.
            if #available(iOS 18.0, *) {
                return (color.mix(with: theme.ink, by: dark ? 0.08 : 0.2), theme.macroFill(for: macro))
            }
            return (color, theme.macroFill(for: macro))
        }
    }

    // Keep the model's precise choice in the diary even when two choices use one drawing.
    private static let sharedArtwork = [
        "cookie": "chocolate_chips", "wrap": "burrito", "salad": "caesar_salad",
        "soup": "minestrone", "cheese": "swiss_cheese", "pie": "apple_pie"
    ]
    // A stable order keeps the analysis schema identical across cold launches.
    static let keys = (originalKeys + additionalKeys + Array(sharedArtwork.keys)).sorted()
    static let other = "other"
    private static let allowed = Set(keys)

    static func validated(_ key: String?) -> String? {
        guard let key, key == other || allowed.contains(key) else { return nil }
        return key
    }

    fileprivate static func artwork(for key: String) -> String? {
        guard allowed.contains(key) else { return nil }
        return sharedArtwork[key] ?? key
    }

    static func key(for food: Food) -> String? {
        if food.isPlainWater { return "water" }
        // An explicit "other" keeps the neutral cutlery symbol. Only missing choices need lookup.
        if let chosen = food.icon { return artwork(for: chosen) }
        return localKey(for: food.name)
    }

    // Prefer complete multiword names over individual ingredients, matching
    // whole words only. Older entries, barcode products and manual input stay local.
    private static func localKey(for name: String) -> String? {
        let words = normalized(String(name.prefix(512))).split { !$0.isLetter && !$0.isNumber }
        guard !words.isEmpty else { return nil }
        for count in stride(from: min(longestName, words.count), through: 1, by: -1) {
            for start in 0...(words.count - count) {
                let phrase = words[start..<(start + count)].joined(separator: "_")
                if let key = aliases[phrase] ?? artwork(for: phrase) { return key }
            }
        }
        return nil
    }

    // Fold both sides: removing diacritics also changes Cyrillic letters such as й.
    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_GB"))
    }

    private static let longestName = (keys + Array(aliases.keys)).map { $0.split(separator: "_").count }.max() ?? 1
    private static let aliases = Dictionary(uniqueKeysWithValues: [
        "chicken_poke": "poke_bowl", "poke": "poke_bowl", "burger": "hamburger", "fries": "french_fries",
        "aubergine": "eggplant", "courgette": "zucchini",
        "yoghurt": "yogurt", "greek_yoghurt": "greek_yogurt", "skyr": "greek_yogurt",
        "egg": "eggs", "omelette": "eggs", "omelet": "eggs", "eggs_benny": "eggs_benedict",
        "coffee": "black_coffee", "coffee_beans": "coffee", "cafe_latte": "latte",
        "apples": "apple", "bananas": "banana", "blueberries": "blueberry", "strawberries": "strawberry",
        "pancake": "pancakes", "waffle": "waffles", "steak": "steak_beef", "grapes": "grape",
        "авокадо": "avocado", "банан": "banana", "яблоко": "apple", "черника": "blueberry",
        "ягоды": "berries", "клубника": "strawberry", "апельсин": "orange", "груша": "pear",
        "греческий_йогурт": "greek_yogurt", "йогурт": "yogurt", "творог": "cottage_cheese",
        "молоко": "milk", "кефир": "kefir", "яйцо": "eggs", "яйца": "eggs", "омлет": "eggs",
        "блины": "pancakes", "яичница": "eggs", "гречка": "buckwheat", "рис": "rice",
        "курица": "chicken", "куриная_грудка": "chicken", "говядина": "beef", "лосось": "salmon",
        "тунец": "tuna", "стейк": "steak_beef", "огурец": "cucumber", "помидор": "tomato",
        "цезарь": "caesar_salad", "поке": "poke_bowl", "шакшука": "shakshuka", "суши": "sushi",
        "пицца": "pizza", "паста": "pasta", "бургер": "hamburger", "чизбургер": "cheeseburger",
        "картофель_фри": "french_fries", "шаурма": "shawarma", "кофе": "black_coffee",
        "флэт_уайт": "flat_white", "флэт_вайт": "flat_white", "латте": "latte", "капучино": "cappuccino",
        "американо": "americano", "эспрессо": "espresso", "чай": "tea", "вода": "water"
    ].map { (normalized($0.key), $0.value) })

    // Each key below corresponds to Assets.xcassets/Food/food-*.imageset.
    private static let additionalKeys = """
    bagel bread breakfast_cereal brownie cake_slice chicken_breast chicken_nuggets chocolate_bar croissant
    dip doughnut dumplings fried_egg ice_cream mashed_potatoes meatballs mixed_nuts muffin omelette popcorn
    porridge potato_crisps sandwich snack_bar syrniki toast wrapped_candy
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    private static let originalKeys = """
    7_up achiote_paste acorn_squash active_dry_yeast adobo_sauce adzuki_beans agar agave ajvar allspice
    almond_flour almond_milk almonds amaranth amchur americano anchovy annatto_seeds aperol_spritz apple
    apple_cider_vinegar apple_juice apple_pie applesauce apricot arborio_rice arnold_palmer artichoke arugula
    asafoetida asiago asparagus avocado avocado_oil baba_ganoush baby_corn bacon baked_potato baking_powder
    baking_soda balsamic_vinegar bamboo_shoots banana banana_blossom banana_split barley basil basmati_rice
    bay_leaf bbq bbq_sauce beef beef_bourguignon beef_broth beef_ribs beer beet bell_pepper berries biryani
    black_beans black_coffee black_eyed_peas black_pepper black_tea black_vinegar blackberry bloody_mary
    blue_cheese blueberry bluefish bok_choy bonito brazil_nuts bread_flour brie broccoli brown_rice brown_sugar
    brussels_sprouts bubble_tea buckwheat buffalo_wings bulgur burrata burrito butter butter_chicken buttermilk
    butternut_squash cabbage caesar_salad cake_flour calamansi camembert cannellini_beans canola_oil cantaloupe
    capers cappuccino caprese_salad caraway cardamom carp carrot cashews cassava catfish cauliflower cayenne
    celeriac celery ceviche chai_latte champagne cheddar cheeseburger cherry cherry_tomato chia_seeds chicken
    chicken_broth chickpeas chiles_rellenos chili_con_carne chili_pepper chili_powder chimichurri chives
    chocolate_chips chocolate_milk chorizo chow_mein chowder cider cilantro cinnamon clams cloves_spice club_soda
    coca_cola cocoa_powder coconut coconut_cream coconut_flour coconut_milk coconut_oil coconut_water cod coffee
    cold_brew_coffee collard_greens comte coriander_seed corn corn_syrup cornbread cornichons cornmeal cornstarch
    cortado cosmopolitan cotija cottage_cheese couscous crab cranberry cranberry_juice cranberry_sauce crawfish
    cream cream_cheese cream_soda creme_fraiche cucumber cumin_seed currant curry curry_leaf curry_paste_massaman
    curry_powder daikon daiquiri dashi_powder date dijon_mustard dill doubanjiang dr_pepper dragon_fruit duck
    durian edam edamame eel egg_white egg_yolk eggnog eggplant eggs eggs_benedict elderberry emmental empanadas
    enchiladas endive energy_drink enoki espresso fajitas fanta farro fava_beans fennel fenugreek_seed feta
    fettuccine_pasta fig fish_and_chips fish_curry fish_sauce fish_stock flat_white flax_seeds flounder flour
    fontina french_fries french_press_coffee fried_chicken fried_rice frisee fruit_punch furikake galangal
    garam_masala garlic gatorade gazpacho gelatin ghee gin_and_tonic ginger ginger_ale ginger_beer goat_cheese
    goat_meat gochugaru gochujang goose gooseberry gorgonzola gouda grape grape_juice grapefruit grapeseed_oil
    great_northern_beans greek_yogurt green_beans green_jackfruit green_juice green_smoothie green_tea
    grilled_cheese ground_beef ground_lamb ground_pork gruyere guava habanero haddock halibut halloumi ham
    hamburger harissa havarti hazelnuts hearts_of_palm heavy_cream hemp_seeds herbes_de_provence herring hoisin
    hominy honey honeydew horchata horseradish horseradish_sauce hot_chocolate hot_dog hot_sauce hummus
    iced_coffee iced_tea instant_yeast ipa_beer irish_coffee jackfruit jalapeno jasmine_rice jicama
    kaffir_lime_leaf kale kebab kefir ketchup kidney_beans kimchi kiwi kohlrabi kombu kombucha kvass labneh lamb
    lard lasagna lasagna_sheet latte leek lemon lemonade lemongrass lentils lettuce lime lobster lobster_roll
    long_island_iced_tea lychee mac_and_cheese macadamia macchiato mackerel mai_tai malanga manchego mango
    mango_chutney mangosteen maple_syrup margarine margarita margherita_pizza marjoram martini mascarpone
    matcha_latte mayonnaise mead milk milkshake millet mineral_water minestrone mint mirin miso miso_soup mocha
    mojito molasses monkfish monster_energy monterey_jack morel mountain_dew mozzarella muenster mulled_wine
    mung_beans mushroom mussels mustard napa_cabbage negroni nigella_seed nopales nori nutmeg oat_milk
    oaxaca_cheese octopus okonomiyaki okra olive_oil onion onion_powder onion_rings orange orange_juice oregano
    osso_buco oyster_mushroom oyster_sauce oysters pad_thai paella pale_ale pancakes pancetta paneer_indian panko
    panna_cotta papaya paprika parmesan parsley parsnip passion_fruit pasta pastry_flour peach peanut_oil peanuts
    pear pecans pecorino pepsi persimmon pesto pho pickles pickling_spice pike pine_nuts pineapple pinto_beans
    pistachios pizza plantain plantain_flour plum poblano poke_bowl polenta pollock pomegranate poppy_seed pork
    pork_ribs potato powdered_sugar prawns prosciutto prosecco protein_shake provolone pumpkin pumpkin_seeds
    quesadilla quiche quinoa rabbit raclette radicchio radish rambutan ramen ramen_noodles raspberry ratatouille
    red_bull red_cabbage red_onion red_wine red_wine_vinegar rice rice_noodles rice_wine_vinegar ricotta risotto
    roast_chicken rockfish root_beer roquefort rose_water rosemary rum_and_coke saffron sage sake salami salmon
    salt sambal_oelek sangria sardine sashimi satay sauerkraut sausage scallion scallops schmaltz sea_bass
    seaweed_salad_veg sesame_oil sesame_seeds shakshuka shawarma shepherd_s_pie sherry_vinegar shiitake shiso
    shrimp smelt smoked_salt smoothie snap_peas snow_peas soba soba_noodles soju sour_cream soy_milk soy_sauce
    sparkling_water spinach sprite squid sriracha star_anise star_fruit steak_beef stevia still_water stilton
    stout strawberry sugar sukiyaki sumac sunflower_oil sushi sweet_chili_sauce sweet_potato sweet_tea
    swiss_cheese swordfish tacos tagine tahini taleggio tamales tamari tamarind_paste tapenade tapioca tarragon
    tea teff tempeh tempura teriyaki thai_iced_tea thyme tilapia tofu tom_kha_gai tomatillo tomato tomato_chutney
    tomato_juice tonic_water trout truffle truffle_oil tuna turkey turmeric turmeric_root turnip udon vanilla_bean
    vanilla_extract veal vegetable_oil vegetable_stock venison vermouth vodka_tonic waffles wakame walnut_oil
    walnuts wasabi water water_chestnuts watermelon whiskey whiskey_sour white_pepper white_russian white_wine
    white_wine_vinegar whitefish whole_wheat_flour wiener_schnitzel wild_rice wine wine_red wine_white
    worcestershire yellow_squash yellowtail yerba_mate yogurt yorkshire_pudding yuca yuzu zucchini
    """.split(whereSeparator: \.isWhitespace).map(String.init)
}

struct FoodIconBadge: View {
    @Environment(\.ainsiTheme) private var theme
    private let key: String?
    private let role: FoodIcon.Role
    private let size: CGFloat

    init(key: String, role: FoodIcon.Role, size: CGFloat) {
        self.key = FoodIcon.artwork(for: key)
        self.role = role
        self.size = size
    }

    init(food: Food, targets: MacroTargets?, size: CGFloat = 44) {
        key = FoodIcon.key(for: food)
        role = .contribution(of: food, to: targets)
        self.size = size
    }

    init(water: Bool, size: CGFloat = 44) {
        key = water ? "water" : nil
        role = water ? .water : .coffee
        self.size = size
    }

    var body: some View {
        let colors = role.colors(in: theme)
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.30, style: .continuous).fill(colors.fill)
            if let key {
                Image("food-" + key)
                    .resizable().renderingMode(.template).scaledToFit()
                    .frame(width: size * 0.84, height: size * 0.84)
            } else {
                Image(systemName: "fork.knife").font(.system(size: size * 0.44, weight: .medium))
            }
        }
        .foregroundStyle(colors.ink)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
