@testable import CydeckMenu
import Foundation

/// Canonical preview targets registered with Design Studio (`SwiftalPreviews`).
/// `panel` stays intact for existing bookmarks. Deus Ex Machina has two screens: the B1 + B2 board and its CFG sheet.
public enum DeusExPreviewTarget: String, CaseIterable, Sendable {
    case panel = "panel"
    case deusBoard = "deus-board"
    case deusSettings = "deus-settings"

    var targetID: String { rawValue }

    var targetName: String {
        switch self {
        case .panel: "Cydeck · Panel & HUD"
        case .deusBoard: "Deus Ex · B1 + B2 Board"
        case .deusSettings: "Deus Ex · Settings"
        }
    }

    var shortLabel: String {
        switch self {
        case .panel: "Panel & HUD"
        case .deusBoard: "B1 + B2"
        case .deusSettings: "Settings"
        }
    }

    var descriptor: SwiftalPreviewPublisher.Descriptor {
        .init(id: targetID, name: targetName)
    }

    var opensSettings: Bool { self == .deusSettings }
}
