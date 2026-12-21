@testable import CydeckMenu
import Foundation

/// Canonical preview targets registered with Design Studio (`SwiftalPreviews`).
/// Keeps `panel` intact for existing bookmarks and adds one dedicated target
/// per Deus Ex Machina detail panel so each panel can be opened and iterated independently.
public enum DeusExPreviewTarget: String, CaseIterable, Sendable {
    case panel = "panel"
    case deusCPU = "deus-cpu"
    case deusGPU = "deus-gpu"
    case deusMemory = "deus-memory"
    case deusDisk = "deus-disk"
    case deusNetwork = "deus-network"
    case deusBattery = "deus-battery"
    case deusMemoryPress = "deus-memory-press"
    case deusProcesses = "deus-processes"
    case deusAgents = "deus-agents"
    case deusSettings = "deus-settings"
    case deusHUD = "deus-hud"

    var targetID: String { rawValue }

    var targetName: String {
        switch self {
        case .panel: "Cydeck · Panel & HUD"
        case .deusCPU: "Deus Ex · 01 CPU"
        case .deusGPU: "Deus Ex · 02 GPU"
        case .deusMemory: "Deus Ex · 03 Memory"
        case .deusDisk: "Deus Ex · 04 Storage (SSD)"
        case .deusNetwork: "Deus Ex · 05 Network"
        case .deusBattery: "Deus Ex · 06 Battery"
        case .deusMemoryPress: "Deus Ex · 07 Memory Press"
        case .deusProcesses: "Deus Ex · 08 Processes"
        case .deusAgents: "Deus Ex · 09 Agents (MCP)"
        case .deusSettings: "Deus Ex · 10 Settings"
        case .deusHUD: "Deus Ex · 11 Compact HUD"
        }
    }

    var shortLabel: String {
        switch self {
        case .panel: "Panel & HUD"
        case .deusCPU: "01 CPU"
        case .deusGPU: "02 GPU"
        case .deusMemory: "03 Memory"
        case .deusDisk: "04 Storage"
        case .deusNetwork: "05 Network"
        case .deusBattery: "06 Battery"
        case .deusMemoryPress: "07 Mem Press"
        case .deusProcesses: "08 Processes"
        case .deusAgents: "09 Agents"
        case .deusSettings: "10 Settings"
        case .deusHUD: "11 HUD"
        }
    }

    var descriptor: SwiftalPreviewPublisher.Descriptor {
        .init(id: targetID, name: targetName)
    }

    var metric: MetricID? {
        switch self {
        case .deusCPU: .cpu
        case .deusGPU: .gpu
        case .deusMemory, .deusMemoryPress: .memory
        case .deusDisk: .disk
        case .deusNetwork: .network
        case .deusBattery: .battery
        default: nil
        }
    }

    var stratum: PanelStratum {
        switch self {
        case .deusProcesses: .processes
        case .deusAgents: .agents
        default: .system
        }
    }

    var opensMemoryPress: Bool { self == .deusMemoryPress }
    var opensSettings: Bool { self == .deusSettings }
    var isCompactHUD: Bool { self == .deusHUD }
    var needsBatterySample: Bool { self == .deusBattery }
    var usesPressureFixture: Bool { self == .deusMemoryPress }
}
