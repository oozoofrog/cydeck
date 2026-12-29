import Foundation

enum PanelAppearance: String, Codable, CaseIterable, Sendable {
    case cydeck, dem

    /// `ALT` update art (CYDECK particle dissolve + cube).
    var usesAltUpdates: Bool { self == .cydeck }
    /// Mechanical 6 o'Clock PTO Service Bay + Caliber Overhaul update animation (DEM).
    var usesMechanicalUpdates: Bool { self == .dem }
    /// True when the panel itself presents live update visuals (both CYDECK and DEM).
    var hasPanelUpdates: Bool { usesAltUpdates || usesMechanicalUpdates }
    /// DEM is one panel under the status item. It never floats a HUD, whatever the saved HUD option says.
    var allowsHUD: Bool { self == .cydeck }
    /// CRT phosphor shader and power transitions belong strictly to CYDECK. DEM never uses CRT.
    var allowsCRT: Bool { self == .cydeck }
    /// The DEM board stays above the other windows until the user closes it. CYDECK has the HUD for that.
    var closesOnOutsideClick: Bool { self == .cydeck }

    init?(persistedValue: String) {
        switch persistedValue {
        case "cydeck": self = .cydeck
        case "dem", "his": self = .dem
        default: return nil
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let value = Self(persistedValue: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown PanelAppearance '\(raw)'"
            )
        }
        self = value
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    static func stored(in defaults: UserDefaults) -> Self {
        let raw = defaults.string(forKey: "panelAppearance") ?? ""
        if raw == "his" {
            defaults.set(Self.dem.rawValue, forKey: "panelAppearance")
            return .dem
        }
        return Self(persistedValue: raw) ?? .cydeck
    }

    var title: String { self == .dem ? "Deus Ex Machina" : "CYDECK" }
}
