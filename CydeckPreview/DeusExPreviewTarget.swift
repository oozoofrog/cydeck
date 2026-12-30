@testable import CydeckMenu
import Foundation

/// Canonical preview targets registered with Design Studio (`SwiftalPreviews`).
/// `panel` stays intact for existing bookmarks. Deus Ex Machina has one screen: the B1 + B2 board.
public enum DeusExPreviewTarget: String, CaseIterable, Sendable {
    case panel = "panel"
    case deusBoard = "deus-board"
    case demBayUnify = "dem-bay-unify"
    case loadVFX = "load-vfx"

    var targetID: String { rawValue }

    var targetName: String {
        switch self {
        case .panel: "Cydeck · Panel & HUD"
        case .deusBoard: "Deus Ex · B1 + B2 Board"
        case .demBayUnify: "Deus Ex · 240 pt Bay Unification"
        case .loadVFX: "Cydeck · Load VFX & Alt Ghost"
        }
    }

    var shortLabel: String {
        switch self {
        case .panel: "Panel & HUD"
        case .deusBoard: "B1 + B2"
        case .demBayUnify: "240 pt Bay"
        case .loadVFX: "Load VFX"
        }
    }

    var descriptor: SwiftalPreviewPublisher.Descriptor {
        .init(id: targetID, name: targetName)
    }
}
