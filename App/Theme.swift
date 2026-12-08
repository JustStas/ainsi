import SwiftUI

enum AinsiTheme: String, CaseIterable, Identifiable {
    case emerald
    case graphite
    case sage
    case terracotta
    case cobalt
    case plum
    case honey
    case midnight
    case redWine
    case cocoa
    case tarragon
    case forestMoss

    static let defaultTheme: Self = .emerald
    static let storageKey = "ritmTheme"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .emerald: "Emerald"
        case .graphite: "Graphite"
        case .sage: "Sage"
        case .terracotta: "Terracotta"
        case .cobalt: "Cobalt"
        case .plum: "Plum"
        case .honey: "Honey"
        case .midnight: "Midnight"
        case .redWine: "Red Wine"
        case .cocoa: "Cocoa"
        case .tarragon: "Tarragon"
        case .forestMoss: "Forest Moss"
        }
    }

    var appearance: ColorScheme {
        switch self {
        case .graphite, .sage, .terracotta, .cobalt, .plum, .honey, .tarragon: .light
        case .midnight, .redWine, .cocoa, .emerald, .forestMoss: .dark
        }
    }

    var palette: Theme {
        switch self {
        case .graphite:
            Theme(
                bg: 0xEEEEEE, panel: 0xFFFFFF, ink: 0x171717, muted: 0x595959, accent: 0x252525,
                hero: 0xFFFFFF, heroEnd: 0xE9E9E9, heroInk: 0x171717, heroAppearance: .light,
                lime: 0x313131, fat: 0x505050, carbs: 0x656565, fibre: 0x747474
            )
        case .sage:
            Theme(
                bg: 0xEDF2EB, panel: 0xFBFCF8, ink: 0x192A21, muted: 0x4E6055, accent: 0x24624C,
                hero: 0x113026, heroEnd: 0x1A3F32, heroInk: 0xFFFFFF, heroAppearance: .dark,
                lime: 0xD9ED9E, fat: 0xF3C982, carbs: 0x8CDFD1, fibre: 0xE8BAD4
            )
        case .terracotta:
            Theme(
                bg: 0xF8ECE1, panel: 0xFFF9F2, ink: 0x3C2620, muted: 0x6F5248, accent: 0xA13F28,
                hero: 0x501F1A, heroEnd: 0x66281D, heroInk: 0xFFFFFF, heroAppearance: .dark,
                lime: 0xFFDBAC, fat: 0xFFC38C, carbs: 0xC4EBCA, fibre: 0xF3BAC1
            )
        case .cobalt:
            Theme(
                bg: 0xEDF2FF, panel: 0xFCFDFF, ink: 0x16244C, muted: 0x4C5B7D, accent: 0x2449C5,
                hero: 0x172666, heroEnd: 0x20317C, heroInk: 0xFFFFFF, heroAppearance: .dark,
                lime: 0xD4F0FD, fat: 0xFFE09A, carbs: 0x91DCFF, fibre: 0xE4BFFC
            )
        case .plum:
            Theme(
                bg: 0xF6EDF8, panel: 0xFFFAFF, ink: 0x371F42, muted: 0x6D5278, accent: 0x813769,
                hero: 0xF7E7FC, heroEnd: 0xECD7FA, heroInk: 0x371F42, heroAppearance: .light,
                lime: 0x632654, fat: 0x963760, carbs: 0x3C617B, fibre: 0x695295
            )
        case .honey:
            Theme(
                bg: 0xFBF2DA, panel: 0xFFFBF0, ink: 0x302511, muted: 0x695631, accent: 0x815310,
                hero: 0xFFF1CD, heroEnd: 0xFFE5AB, heroInk: 0x302511, heroAppearance: .light,
                lime: 0x70430D, fat: 0x8F491F, carbs: 0x3C6472, fibre: 0x705077
            )
        case .midnight:
            Theme(
                bg: 0x101723, panel: 0x1A263A, ink: 0xF6F8FF, muted: 0xA9B8D4, accent: 0x9ABDFF,
                hero: 0x1B294D, heroEnd: 0x23355E, heroInk: 0xFFFFFF, heroAppearance: .dark,
                lime: 0xDDE7FF, fat: 0xFAD29A, carbs: 0x96DDEA, fibre: 0xDCB8F4
            )
        case .redWine:
            Theme(
                bg: 0x21171D, panel: 0x33252C, ink: 0xFFF3F7, muted: 0xD0B3BF, accent: 0xFFAEBF,
                hero: 0x3C1E2D, heroEnd: 0x4A2536, heroInk: 0xFFFFFF, heroAppearance: .dark,
                lime: 0xFFDEBB, fat: 0xF6ACAA, carbs: 0xE2D5FF, fibre: 0xB9DDC5
            )
        case .cocoa:
            Theme(
                bg: 0x231C16, panel: 0x382B20, ink: 0xFFF6E7, muted: 0xD6BEA7, accent: 0xFFC47E,
                hero: 0x3A2816, heroEnd: 0x4A321B, heroInk: 0xFFFFFF, heroAppearance: .dark,
                lime: 0xFFE4B7, fat: 0xF7BA8A, carbs: 0xBBE6CD, fibre: 0xE2C0E9
            )
        case .tarragon:
            Theme(
                bg: 0xECF4E7, panel: 0xFCFEF9, ink: 0x172B17, muted: 0x4B6049, accent: 0x256019,
                hero: 0x183416, heroEnd: 0x1A3612, heroInk: 0xFFFFFF, heroAppearance: .dark,
                lime: 0xC9F267, fat: 0xF4CE91, carbs: 0x8EDBCA, fibre: 0xEBBDD1
            )
        case .emerald:
            Theme(
                bg: 0x0C1B19, panel: 0x152A26, ink: 0xECF9F6, muted: 0xABC5BD, accent: 0x7DE8C5,
                hero: 0x09322B, heroEnd: 0x0D3C31, heroInk: 0xFFFFFF, heroAppearance: .dark,
                lime: 0xABF5DB, fat: 0xEFC7A4, carbs: 0x95DBEF, fibre: 0xD8BBF2
            )
        case .forestMoss:
            Theme(
                bg: 0x191C12, panel: 0x262C1C, ink: 0xF9F8E9, muted: 0xC3C7A9, accent: 0xD3E69A,
                hero: 0x2A2E1A, heroEnd: 0x313319, heroInk: 0xFFFFFF, heroAppearance: .dark,
                lime: 0xE4EBAC, fat: 0xF9C784, carbs: 0xAFD6C2, fibre: 0xE1BCD4
            )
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
    let lime: Color
    let fat: Color
    let carbs: Color
    let fibre: Color

    fileprivate init(
        bg: UInt32, panel: UInt32, ink: UInt32, muted: UInt32, accent: UInt32,
        hero: UInt32, heroEnd: UInt32, heroInk: UInt32, heroAppearance: ColorScheme,
        lime: UInt32, fat: UInt32, carbs: UInt32, fibre: UInt32
    ) {
        self.bg = Color(rgb: bg)
        self.panel = Color(rgb: panel)
        self.ink = Color(rgb: ink)
        self.muted = Color(rgb: muted)
        self.accent = Color(rgb: accent)
        self.hero = Color(rgb: hero)
        self.heroEnd = Color(rgb: heroEnd)
        self.heroInk = Color(rgb: heroInk)
        self.heroAppearance = heroAppearance
        self.lime = Color(rgb: lime)
        self.fat = Color(rgb: fat)
        self.carbs = Color(rgb: carbs)
        self.fibre = Color(rgb: fibre)
    }
}

extension EnvironmentValues {
    @Entry var ainsiTheme: Theme = AinsiTheme.defaultTheme.palette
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
