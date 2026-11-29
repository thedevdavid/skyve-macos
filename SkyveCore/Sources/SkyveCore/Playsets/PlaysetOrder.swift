import Foundation

/// The orders Skyve's playset list offers, each with the favourites first. Skyve's Downloads
/// order needs its server, so it isn't here.
public enum PlaysetOrder: String, Sendable, CaseIterable {
    case lastUsed, name, lastEdited, created, usage, color
}

extension Playsets {
    /// The playsets in `order`, those whose names contain `search` (ignoring case and
    /// accents) only, or all of them when it is blank.
    public func listed(in order: PlaysetOrder, matching search: String = "") -> [Playset] {
        let search = search.trimmingCharacters(in: .whitespaces)
        let shown = search.isEmpty ? playsets : playsets.filter { $0.name.localizedStandardContains(search) }
        return shown.sorted { first, second in
            if first.isFavorite != second.isFavorite { return first.isFavorite }
            return Self.precedes(first, second, in: order)
        }
    }

    /// Skyve's key for each order after the favourites.
    private static func precedes(_ first: Playset, _ second: Playset, in order: PlaysetOrder) -> Bool {
        switch order {
        case .lastUsed: return first.lastUsed > second.lastUsed
        case .name: return first.name.localizedCompare(second.name) == .orderedAscending
        case .lastEdited: return first.lastEdited > second.lastEdited
        case .created: return first.created > second.created
        case .usage:
            // Skyve orders by usage, highest first, then by last edit, oldest first.
            if first.usage.rawValue != second.usage.rawValue { return first.usage.rawValue > second.usage.rawValue }
            return first.lastEdited < second.lastEdited
        case .color:
            // By hue, then brightness, then saturation, as .NET's `Color` gives them; no
            // colour last.
            let none = (Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude)
            return (first.color?.hueBrightnessSaturation ?? none) < (second.color?.hueBrightnessSaturation ?? none)
        }
    }
}

extension PlaysetColor {
    /// Hue in degrees, then brightness and saturation from 0 to 1, as .NET's `Color.GetHue`,
    /// `GetBrightness` and `GetSaturation` compute them (HSL).
    var hueBrightnessSaturation: (Double, Double, Double) {
        let r = Double(red) / 255, g = Double(green) / 255, b = Double(blue) / 255
        let maximum = max(r, g, b), minimum = min(r, g, b)
        let brightness = (maximum + minimum) / 2
        guard maximum != minimum else { return (0, brightness, 0) }
        let delta = maximum - minimum
        let saturation = brightness <= 0.5 ? delta / (maximum + minimum) : delta / (2 - maximum - minimum)
        var hue: Double = switch maximum {
        case r: (g - b) / delta
        case g: 2 + (b - r) / delta
        default: 4 + (r - g) / delta
        }
        hue *= 60
        if hue < 0 { hue += 360 }
        return (hue, brightness, saturation)
    }
}
