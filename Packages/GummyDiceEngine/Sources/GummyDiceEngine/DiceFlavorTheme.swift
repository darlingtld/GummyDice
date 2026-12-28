import Foundation

/// Platform-neutral sRGB color specification (0...1) so `DiceFlavorTheme` stays pure Swift.
public struct RGBColor: Sendable, Equatable, Hashable {
    public let r: Double
    public let g: Double
    public let b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    public init(hex: UInt32) {
        self.r = Double((hex >> 16) & 0xFF) / 255.0
        self.g = Double((hex >> 8) & 0xFF) / 255.0
        self.b = Double(hex & 0xFF) / 255.0
    }
}

/// Physical surface material family of a die variety.
public enum DiceMaterialKind: String, Sendable, Equatable, Hashable {
    case gummy
    case wood
}

/// Pure data-driven flavor & material theme table (4 macaron gummy flavors + handcrafted maple wood variety).
public struct DiceFlavorTheme: Sendable, Equatable, Identifiable {
    public let id: String
    public let displayName: String
    public let materialKind: DiceMaterialKind
    public let swatchHex: UInt32

    // Die body & pip colors
    public let shellColor: RGBColor
    public let innerCoreColor: RGBColor
    public let pipPrimaryColor: RGBColor
    public let pipAccentColor: RGBColor

    // Light mode: macaron dessert dish stage
    public let lightBackgroundTop: RGBColor
    public let lightBackgroundBottom: RGBColor
    public let lightDishColor: RGBColor

    // Dark mode: midnight glowing gummy stage
    public let darkBackgroundTop: RGBColor
    public let darkBackgroundBottom: RGBColor
    public let darkDishColor: RGBColor

    public static let strawberry = DiceFlavorTheme(
        id: "strawberry",
        displayName: "草莓奶冻",
        materialKind: .gummy,
        swatchHex: 0xFF8FB1,
        shellColor: RGBColor(hex: 0xFF8FB1),
        innerCoreColor: RGBColor(hex: 0xFF4D88),
        pipPrimaryColor: RGBColor(hex: 0xFF4D88),
        pipAccentColor: RGBColor(hex: 0xE02863),
        lightBackgroundTop: RGBColor(hex: 0xFFF0F6),
        lightBackgroundBottom: RGBColor(hex: 0xEDE6FF),
        lightDishColor: RGBColor(hex: 0xFFE6F1),
        darkBackgroundTop: RGBColor(hex: 0x1E1326),
        darkBackgroundBottom: RGBColor(hex: 0x130D1B),
        darkDishColor: RGBColor(hex: 0x2E1C36)
    )

    public static let muscat = DiceFlavorTheme(
        id: "muscat",
        displayName: "青提汽水",
        materialKind: .gummy,
        swatchHex: 0x8BE9B5,
        shellColor: RGBColor(hex: 0x8BE9B5),
        innerCoreColor: RGBColor(hex: 0x34C982),
        pipPrimaryColor: RGBColor(hex: 0x24B06D),
        pipAccentColor: RGBColor(hex: 0x0F9458),
        lightBackgroundTop: RGBColor(hex: 0xEDFFF5),
        lightBackgroundBottom: RGBColor(hex: 0xE4F4FF),
        lightDishColor: RGBColor(hex: 0xDDF9EA),
        darkBackgroundTop: RGBColor(hex: 0x11221E),
        darkBackgroundBottom: RGBColor(hex: 0x0B1517),
        darkDishColor: RGBColor(hex: 0x1A332C)
    )

    public static let peach = DiceFlavorTheme(
        id: "peach",
        displayName: "蜜桃苏打",
        materialKind: .gummy,
        swatchHex: 0xFFB085,
        shellColor: RGBColor(hex: 0xFFB085),
        innerCoreColor: RGBColor(hex: 0xFF6F47),
        pipPrimaryColor: RGBColor(hex: 0xF55E36),
        pipAccentColor: RGBColor(hex: 0xE03E1A),
        lightBackgroundTop: RGBColor(hex: 0xFFF4EC),
        lightBackgroundBottom: RGBColor(hex: 0xFFE8F3),
        lightDishColor: RGBColor(hex: 0xFFE8DA),
        darkBackgroundTop: RGBColor(hex: 0x25161B),
        darkBackgroundBottom: RGBColor(hex: 0x170E14),
        darkDishColor: RGBColor(hex: 0x382026)
    )

    public static let taro = DiceFlavorTheme(
        id: "taro",
        displayName: "芋泥波波",
        materialKind: .gummy,
        swatchHex: 0xBFA5FF,
        shellColor: RGBColor(hex: 0xBFA5FF),
        innerCoreColor: RGBColor(hex: 0x865DFF),
        pipPrimaryColor: RGBColor(hex: 0x7A4FF5),
        pipAccentColor: RGBColor(hex: 0x5B2CE0),
        lightBackgroundTop: RGBColor(hex: 0xF4F0FF),
        lightBackgroundBottom: RGBColor(hex: 0xFFEEF8),
        lightDishColor: RGBColor(hex: 0xEBE3FF),
        darkBackgroundTop: RGBColor(hex: 0x1A142D),
        darkBackgroundBottom: RGBColor(hex: 0x100D1E),
        darkDishColor: RGBColor(hex: 0x292044)
    )

    public static let mapleWood = DiceFlavorTheme(
        id: "maple_wood",
        displayName: "暖枫原木",
        materialKind: .wood,
        swatchHex: 0xDDAFA0,
        shellColor: RGBColor(hex: 0xE2BA8C),
        innerCoreColor: RGBColor(hex: 0xAD7849),
        pipPrimaryColor: RGBColor(hex: 0x4A2C18),
        pipAccentColor: RGBColor(hex: 0xC83B2B),
        lightBackgroundTop: RGBColor(hex: 0xFAF3E8),
        lightBackgroundBottom: RGBColor(hex: 0xEFE2CE),
        lightDishColor: RGBColor(hex: 0xE5D2B5),
        darkBackgroundTop: RGBColor(hex: 0x1F1813),
        darkBackgroundBottom: RGBColor(hex: 0x130E0B),
        darkDishColor: RGBColor(hex: 0x2F231A)
    )

    public static let allFlavors: [DiceFlavorTheme] = [
        .strawberry,
        .muscat,
        .peach,
        .taro,
        .mapleWood,
    ]

    public static func find(id: String) -> DiceFlavorTheme {
        allFlavors.first { $0.id == id } ?? .strawberry
    }
}
