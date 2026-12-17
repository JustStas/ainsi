import SwiftUI

enum AppIconChoice: String, CaseIterable, Identifiable {
    case classic = "Classic"
    case garden = "Garden"
    case coast = "Coast"
    case bloom = "Bloom"

    var id: Self { self }
    var alternateName: String? { self == .classic ? nil : "Icon" + rawValue }
    var previewName: String { "IconPreview" + rawValue }

    #if os(iOS)
    @available(iOSApplicationExtension, unavailable)
    @MainActor static var current: Self {
        let name = UIApplication.shared.alternateIconName
        return allCases.first { $0.alternateName == name } ?? .classic
    }
    #endif
}

struct ThemeSelection: Equatable {
    private static let key = "appearancePreferences"
    var background: ThemeBackground = .neutral
    var mode: ThemeMode = .system
    var icon: AppIconChoice

    init(defaults: UserDefaults, icon: AppIconChoice) {
        // iOS owns the icon. Restoring its current value also restores the matching accents.
        self.icon = icon
        if let saved = defaults.dictionary(forKey: Self.key) as? [String: String] {
            background = saved["background"].flatMap(ThemeBackground.init(rawValue:)) ?? .neutral
            mode = saved["mode"].flatMap(ThemeMode.init(rawValue:)) ?? .system
        } else if let raw = defaults.string(forKey: AinsiTheme.storageKey),
                  let previous = AinsiTheme(rawValue: raw) {
            background = previous.background
            mode = previous.appearance == .dark ? .dark : .light
        }
    }

    func save(to defaults: UserDefaults) {
        defaults.set(["background": background.rawValue, "mode": mode.rawValue], forKey: Self.key)
    }

    func palette(system: ColorScheme) -> Theme {
        background.palette(for: mode.override ?? system, accent: icon)
    }

    func surfaceName(system: ColorScheme) -> String {
        (mode.override ?? system) == .dark ? background.darkName : background.lightName
    }
}

/// The original single-theme preference is only used to migrate existing installations.
enum AinsiTheme: String, CaseIterable {
    case emerald, graphite, sage, terracotta, cobalt, plum, honey, midnight, redWine, cocoa, tarragon, forestMoss

    static let storageKey = "ritmTheme"

    var background: ThemeBackground {
        switch self {
        case .graphite: .neutral
        case .sage, .emerald: .green
        case .cobalt, .midnight: .blue
        case .terracotta, .cocoa: .brown
        case .plum, .redWine: .berry
        case .tarragon, .forestMoss: .forest
        case .honey: .honey
        }
    }

    var appearance: ColorScheme {
        switch self {
        case .graphite, .sage, .terracotta, .cobalt, .plum, .honey, .tarragon: .light
        case .midnight, .redWine, .cocoa, .emerald, .forestMoss: .dark
        }
    }

    var palette: Theme { background.palette(for: appearance, accent: .classic) }
}

enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: Self { self }
    var name: String { rawValue.capitalized }
    var override: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum ThemeBackground: String, CaseIterable, Identifiable {
    case neutral, green, blue, brown, berry, forest, honey

    var id: Self { self }
    var name: String { rawValue.capitalized }
    var lightName: String { surfaces.light.name }
    var darkName: String { surfaces.dark.name }

    func palette(for scheme: ColorScheme, accent: AppIconChoice) -> Theme {
        let surface = scheme == .dark ? surfaces.dark : surfaces.light
        return Theme(surface: surface, scheme: scheme, accent: accent)
    }

    private var surfaces: (light: ThemeSurface, dark: ThemeSurface) {
        switch self {
        case .neutral:
            (
                ThemeSurface(name: "Linen", bg: 0xF0EDE4, panel: 0xFCFAF3, ink: 0x222C24, muted: 0x536055,
                             hero: 0xFFFDF8, heroEnd: 0xFBF7EB, diary: 0xFAF1DC),
                ThemeSurface(name: "Charcoal", bg: 0x181818, panel: 0x262626, ink: 0xF6F6F6, muted: 0xBEC0C4,
                             hero: 0x2A2A2A, heroEnd: 0x2E2E2E, diary: 0x282828, quality: (0x303030, 0x343434))
            )
        case .green:
            (
                ThemeSurface(name: "Sage", bg: 0xEDF2EB, panel: 0xFBFCF8, ink: 0x192A21, muted: 0x4E6055,
                             hero: 0xFCFEF9, heroEnd: 0xE5F0E5),
                ThemeSurface(name: "Emerald", bg: 0x0C1B19, panel: 0x152A26, ink: 0xECF9F6, muted: 0xABC5BD,
                             hero: 0x172E25, heroEnd: 0x2B3021, diary: 0x2A2820, quality: (0x193527, 0x273823))
            )
        case .blue:
            (
                ThemeSurface(name: "Cobalt", bg: 0xEDF2FF, panel: 0xFCFDFF, ink: 0x16244C, muted: 0x4C5B7D,
                             hero: 0xFCFDFF, heroEnd: 0xE4EDFF),
                ThemeSurface(name: "Midnight", bg: 0x101723, panel: 0x1A263A, ink: 0xF6F8FF, muted: 0xA9B8D4,
                             hero: 0x1B294D, heroEnd: 0x23355E)
            )
        case .brown:
            (
                ThemeSurface(name: "Terracotta", bg: 0xF8ECE1, panel: 0xFFF9F2, ink: 0x3C2620, muted: 0x6F5248,
                             hero: 0xFFFBF7, heroEnd: 0xFAE9DC),
                ThemeSurface(name: "Cocoa", bg: 0x231C16, panel: 0x382B20, ink: 0xFFF6E7, muted: 0xD6BEA7,
                             hero: 0x3A2816, heroEnd: 0x4A321B)
            )
        case .berry:
            (
                ThemeSurface(name: "Plum", bg: 0xF6EDF8, panel: 0xFFFAFF, ink: 0x371F42, muted: 0x6D5278,
                             hero: 0xFFF9FF, heroEnd: 0xF0E3F5),
                ThemeSurface(name: "Red Wine", bg: 0x21171D, panel: 0x33252C, ink: 0xFFF3F7, muted: 0xD0B3BF,
                             hero: 0x3C1E2D, heroEnd: 0x4A2536)
            )
        case .forest:
            (
                ThemeSurface(name: "Tarragon", bg: 0xECF4E7, panel: 0xFCFEF9, ink: 0x172B17, muted: 0x4B6049,
                             hero: 0xFAFDF6, heroEnd: 0xE7F1DB),
                ThemeSurface(name: "Forest Moss", bg: 0x191C12, panel: 0x262C1C, ink: 0xF9F8E9, muted: 0xC3C7A9,
                             hero: 0x2A2E1A, heroEnd: 0x313319)
            )
        case .honey:
            (
                ThemeSurface(name: "Honey", bg: 0xFBF2DA, panel: 0xFFFBF0, ink: 0x302511, muted: 0x695631,
                             hero: 0xFFFBF0, heroEnd: 0xFFEDC0),
                ThemeSurface(name: "Amber", bg: 0x211B12, panel: 0x352D1D, ink: 0xFFF8DF, muted: 0xD6C7A8,
                             hero: 0x3A301B, heroEnd: 0x42371F)
            )
        }
    }
}

private struct ThemeSurface {
    let name: String
    let bg, panel, ink, muted, hero, heroEnd: UInt32
    var diary: UInt32?
    var quality: (UInt32, UInt32)?
}

/// Dark macro colors match the top, right and left dots in the corresponding icon.
/// Light backgrounds keep the original hue in the fill with a darker progress line.
private struct ThemeAccents {
    let primary, positive, warning, protein, fat, carbs: UInt32
}

private extension AppIconChoice {
    func colors(for scheme: ColorScheme) -> ThemeAccents {
        switch (self, scheme) {
        case (.classic, .dark):
            ThemeAccents(primary: 0xFFB635, positive: 0xA8F536, warning: 0xFFB635, protein: 0xFF5C70, fat: 0xA8F536, carbs: 0xFFB635)
        case (.classic, _):
            ThemeAccents(primary: 0x85520B, positive: 0x446010, warning: 0x85520B, protein: 0xBD405B, fat: 0x64851C, carbs: 0x9D650A)
        case (.garden, .dark):
            ThemeAccents(primary: 0x54F67A, positive: 0x54F67A, warning: 0xFFC141, protein: 0x54F67A, fat: 0xFFC141, carbs: 0xAA7CFF)
        case (.garden, _):
            ThemeAccents(primary: 0x166437, positive: 0x166437, warning: 0x85520B, protein: 0x187644, fat: 0x9B650B, carbs: 0x7448AC)
        case (.coast, .dark):
            ThemeAccents(primary: 0x78BBFF, positive: 0x63EF66, warning: 0xFFD244, protein: 0x54A4FF, fat: 0x63EF66, carbs: 0xFFD244)
        case (.coast, _):
            ThemeAccents(primary: 0x22599C, positive: 0x246129, warning: 0x805809, protein: 0x286BB1, fat: 0x367C37, carbs: 0x936610)
        case (.bloom, .dark):
            ThemeAccents(primary: 0xEB9AFF, positive: 0x7DE73A, warning: 0xFF995E, protein: 0xFF8757, fat: 0x7DE73A, carbs: 0xD967FF)
        case (.bloom, _):
            ThemeAccents(primary: 0x803198, positive: 0x386309, warning: 0x954317, protein: 0xAF4F22, fat: 0x508020, carbs: 0x9335AA)
        }
    }
}

struct Theme {
    static let panelShape = RoundedRectangle(cornerRadius: 26)

    let bg: Color
    let panel: Color
    let ink: Color
    let muted: Color
    let accent: Color
    let hero: Color
    let heroEnd: Color
    let heroInk: Color
    let heroAppearance: ColorScheme
    let positive: Color
    let warning: Color
    let protein: Color
    let fat: Color
    let carbs: Color
    let fibre: Color
    let diaryPanel: Color
    let qualityGradient: [Color]
    private let fills: ThemeAccents

    var lime: Color { positive }
    var cardOutline: Color { heroAppearance == .light ? ink.opacity(0.13) : Color.white.opacity(0.11) }

    func macroFill(for role: KeyPath<Theme, Color>) -> Color {
        if heroAppearance == .dark { return self[keyPath: role].opacity(0.11) }
        let base: UInt32 = switch role {
        case \.protein: fills.protein
        case \.fat: fills.fat
        case \.carbs: fills.carbs
        case \.fibre: 0xC49CE1
        default: fills.primary
        }
        return Color(rgb: base).opacity(0.19)
    }

    fileprivate init(surface: ThemeSurface, scheme: ColorScheme, accent: AppIconChoice) {
        let colors = accent.colors(for: scheme)
        bg = Color(rgb: surface.bg)
        panel = Color(rgb: surface.panel)
        ink = Color(rgb: surface.ink)
        muted = Color(rgb: surface.muted)
        hero = Color(rgb: surface.hero)
        heroEnd = Color(rgb: surface.heroEnd)
        heroInk = scheme == .dark ? .white : ink
        heroAppearance = scheme
        self.accent = Color(rgb: colors.primary)
        positive = Color(rgb: colors.positive)
        warning = Color(rgb: colors.warning)
        protein = Color(rgb: colors.protein)
        fat = Color(rgb: colors.fat)
        carbs = Color(rgb: colors.carbs)
        fibre = Color(rgb: scheme == .dark ? 0xD8BBF2 : 0x79539A)
        fills = accent.colors(for: .dark)
        diaryPanel = Color(rgb: surface.diary ?? surface.panel)
        if let (start, end) = surface.quality {
            qualityGradient = [Color(rgb: start), Color(rgb: end)]
        } else {
            qualityGradient = [hero, heroEnd]
        }
    }
}

extension EnvironmentValues {
    @Entry var ainsiTheme: Theme = ThemeBackground.neutral.palette(for: .light, accent: .classic)
}

private extension Color {
    init(rgb: UInt32) {
        self.init(
            .sRGB,
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}
