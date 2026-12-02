import SwiftUI

/// The color of a split's session tag (the dot shown in adaptive layout tile
/// labels). Set from the `+session` CLI via AppleScript's `tag color`.
///
/// Accepted text forms (case-insensitive, surrounding whitespace ignored):
/// - a palette name: `red`, `orange`, `yellow`, `green`, `mint`, `teal`,
///   `cyan`, `blue`, `indigo`, `purple`, `pink`
/// - a hex color: `#RRGGBB` or `RRGGBB`
enum SessionTagColor: Equatable {
    case named(Name)
    case rgb(red: UInt8, green: UInt8, blue: UInt8)

    /// Palette names map to theme-adaptive system colors.
    enum Name: String, CaseIterable {
        case red, orange, yellow, green, mint, teal, cyan, blue, indigo, purple, pink
    }

    /// Parses a user-supplied color string. Returns nil for anything that
    /// isn't a palette name or a 6-digit hex color.
    init?(parsing input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let name = Name(rawValue: text) {
            self = .named(name)
            return
        }

        let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard hex.count == 6,
              hex.allSatisfy(\.isHexDigit),
              let value = UInt32(hex, radix: 16) else { return nil }
        self = .rgb(
            red: UInt8((value >> 16) & 0xFF),
            green: UInt8((value >> 8) & 0xFF),
            blue: UInt8(value & 0xFF))
    }

    /// Canonical text form: the palette name, or uppercase `#RRGGBB`.
    var stringValue: String {
        switch self {
        case .named(let name):
            return name.rawValue
        case .rgb(let red, let green, let blue):
            return String(format: "#%02X%02X%02X", red, green, blue)
        }
    }

    var color: Color {
        switch self {
        case .named(let name):
            switch name {
            case .red: return .red
            case .orange: return .orange
            case .yellow: return .yellow
            case .green: return .green
            case .mint: return .mint
            case .teal: return .teal
            case .cyan: return .cyan
            case .blue: return .blue
            case .indigo: return .indigo
            case .purple: return .purple
            case .pink: return .pink
            }
        case .rgb(let red, let green, let blue):
            return Color(
                red: Double(red) / 255,
                green: Double(green) / 255,
                blue: Double(blue) / 255)
        }
    }

    /// The color a split gets when no tag color has been set. Derived from
    /// the surface's UUID bytes (not `hashValue`, which is seeded per
    /// process) so a split keeps the same color as focus moves around and
    /// the layout re-renders.
    static func defaultColor(for id: UUID) -> SessionTagColor {
        let sum = withUnsafeBytes(of: id.uuid) { $0.reduce(0) { $0 &+ Int($1) } }
        let names = Name.allCases
        return .named(names[sum % names.count])
    }
}

enum SessionTag {
    /// Tags render as a single-line label, so collapse control characters
    /// (newlines, tabs, etc.) into spaces and trim the ends. An empty result
    /// means "no tag".
    static func sanitize(_ text: String) -> String? {
        let scalars = text.unicodeScalars.map { scalar -> Character in
            CharacterSet.controlCharacters.contains(scalar) ? " " : Character(scalar)
        }
        let cleaned = String(scalars).trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? nil : cleaned
    }
}
