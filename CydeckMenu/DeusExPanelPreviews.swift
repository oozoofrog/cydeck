#if DEBUG
import AppKit
import CydeckCore
import Foundation
import Swiftal
import SwiftUI

/// Deterministic fixtures and Xcode Canvas host helpers for every Deus Ex Machina detail panel.
@MainActor
enum DeusExPreviewFixtures {
    static func panelState(
        metric: MetricID = .gpu,
        stratum: PanelStratum = .system,
        memoryPanel: MemoryPanel = .closed,
        showSettingsSheet: Bool = false,
        pinned: Int? = nil,
        stressed: Bool = false,
        includeBattery: Bool = false,
        lowPower: Bool = false,
        width: CGFloat = S.panelWidth,
        language: L10n.Language = .ko
    ) throws -> SwiftalPanelState {
        var screen = try PanelFixtures.processScreen()
        let machine = try stressed ? PanelFixtures.cyberpsychosisScreen() : PanelFixtures.screen()
        screen.panelAppearance = .dem
        screen.overlayOptions.isEnabled = true
        guard var sample = machine.sample, let tree = screen.tree else {
            return SwiftalPanelState(data: PanelData(screen), theme: Theme(),
                                     size: CGSize(width: width, height: S.panelHeight),
                                     language: language)
        }
        let now = sample.timestamp
        sample.disk?.readAt = now
        if includeBattery {
            sample.battery = Snapshot.Battery(
                percent: stressed ? 19 : 82,
                isCharging: false,
                powerSource: "Battery Power",
                minutesRemaining: stressed ? 42 : 215
            )
        } else {
            sample.battery = nil
        }
        for index in screen.topProcesses.indices {
            let pid = screen.topProcesses[index].pid
            screen.topProcesses[index].startToken = tree.nodes[pid]?.startToken
        }
        sample.topProcesses = screen.topProcesses
        screen.sample = sample
        screen.agents = tree.sessions.map {
            .init(name: $0.name, pid: $0.serverPid, client: $0.name,
                  connectedAt: tree.nodes[$0.serverPid]?.started ?? now, lastSeen: now)
        }

        let leaders = HistoryScan(tree: tree, top: screen.topProcesses).rows
        let tools = ["get_system_stats", "diagnose_system", "get_top_processes", "find_processes"]
        let latest = HistoryPoint(snapshot: sample)
        var points: [HistoryPoint] = []
        var scans: [HistoryScan] = []
        var calls: [ActivityStore.Call] = []
        points.reserveCapacity(180)
        for i in (0..<180).reversed() {
            let age = Double(i * 5)
            let time = now.addingTimeInterval(-age)
            let wave = (sin(age / 47) + cos(age / 23) + 2) / 4
            let spike = stressed && (age < 45 || (360...405).contains(age))
            var point = latest
            if i != 0 {
                point.t = time
                point.cpuPercent = spike ? 86 + 12 * wave : 24 + 46 * wave
                point.gpuPercent = spike ? 88 : 28 + 34 * (0.5 + 0.5 * cos(age / 31))
                point.memoryPressure = spike ? "critical" : (stressed && age < 120) || i == 90 ? "warning" : "normal"
                let used = spike ? 0.93 : 0.56 + wave * 0.16
                point.memoryUsedPercent = used * 100
                point.memoryUsedBytes = UInt64(Double(sample.memory.totalBytes) * used)
                point.receivedBytesPerSecond = 820_000 + 6_400_000 * wave
                point.sentBytesPerSecond = 95_000 + 480_000 * wave
                let diskStep = ceil(age / 30)
                point.diskAvailableBytes = latest.diskAvailableBytes.map { $0 + UInt64(diskStep) * 4_194_304 }
                point.diskReadAt = now.addingTimeInterval(-diskStep * 30)
                if includeBattery {
                    point.batteryPercent = min(100, (sample.battery?.percent ?? 82) + Int(age / 120))
                }
            }
            points.append(point)
            let rows = leaders.compactMap { row -> HistoryScan.Entry? in
                let factor = i == 0 ? 1 : (spike ? 1.7 : 0.5 + wave)
                return .init(name: row.name, pid: row.pid, cpu: row.cpu * factor, agent: row.agent)
            }
            scans.append(HistoryScan(at: time, rows: rows))
            if i % 3 == 0 || i < 4 {
                calls.append(.init(date: time, agent: i % 6 == 0 ? "codex" : "claude-code",
                                   tool: tools[(i / 3 + i) % tools.count]))
            }
        }
        screen.recentCalls = Array(calls.suffix(AppModel.visibleCallLimit).reversed())

        let window = HistoryWindow(points: points, span: .quarterHour, through: now)
        let activity = HistoryActivity(window: window, scans: scans, calls: calls)
        let display = HistoryDisplay(window: window, pinned: pinned, activity: activity)
        var options = DisplayOptions()
        options.lowPower = lowPower
        return SwiftalPanelState(
            data: PanelData(screen),
            theme: Theme(options: options),
            size: CGSize(width: width, height: S.panelHeight),
            selectedMetric: metric,
            stratum: stratum,
            history: display,
            memoryPanel: memoryPanel,
            showSettingsSheet: showSettingsSheet,
            language: language
        )
    }

    static func hostPanel(
        metric: MetricID = .gpu,
        stratum: PanelStratum = .system,
        memoryPanel: MemoryPanel = .closed,
        showSettingsSheet: Bool = false,
        pinned: Int? = nil,
        stressed: Bool = false,
        includeBattery: Bool = false,
        lowPower: Bool = false,
        width: CGFloat = S.panelWidth,
        language: L10n.Language = .ko
    ) -> NSView {
        do {
            let state = try panelState(
                metric: metric,
                stratum: stratum,
                memoryPanel: memoryPanel,
                showSettingsSheet: showSettingsSheet,
                pinned: pinned,
                stressed: stressed,
                includeBattery: includeBattery,
                lowPower: lowPower,
                width: width,
                language: language
            )
            let root = SwiftalMainPanelView(state: state, streams: .init(state.data.screen))
            let viewport = Size2D(width: Float(width), height: Float(S.panelHeight))
            return try renderCanvasHost(root: root, viewport: viewport)
        } catch {
            return NSTextField(wrappingLabelWithString: error.localizedDescription)
        }
    }

    static func hostHUD(lowPower: Bool = false, includeBattery: Bool = true, language: L10n.Language = .ko) -> NSView {
        do {
            let state = try panelState(includeBattery: includeBattery, lowPower: lowPower, language: language)
            var options = DisplayOptions()
            options.lowPower = lowPower
            let presentation = OverlayPresentation(
                screen: state.data.screen,
                agentActiveRecently: true,
                options: options,
                panelWidth: S.panelWidth
            )
            let hud = SwiftalOverlayState(
                presentation: presentation,
                theme: Theme(options: options),
                language: language
            )
            return try renderCanvasHost(root: SwiftalOverlayHUDView(state: hud), viewport: hud.viewport)
        } catch {
            return NSTextField(wrappingLabelWithString: error.localizedDescription)
        }
    }

    private static func renderCanvasHost<V: SwiftalView>(root: V, viewport: Size2D) throws -> NSView {
        let host = try SwiftalHostView(root: root, clearColor: .clear, context: SwiftalMetalContext.shared())
        let scene = host.engine.buildSceneSync(viewport: viewport, scale: 2)
        var drive = HistoryDrive()
        let transitions = drive.advance(scene, at: 0)
        let image = try host.metalView.renderer.renderOffscreen(scene: scene, spatialTransitions: transitions)
        host.wantsLayer = true
        host.layer?.contentsGravity = .resizeAspect
        host.layer?.contents = image
        return host
    }
}

#Preview("Deus Ex · 02 GPU 상세 (360pt)", traits: .fixedLayout(width: 360, height: 690)) {
    DeusExPreviewFixtures.hostPanel(metric: .gpu)
}

#Preview("Deus Ex · 02 GPU 구간 고정 (360pt)", traits: .fixedLayout(width: 360, height: 690)) {
    DeusExPreviewFixtures.hostPanel(metric: .gpu, pinned: 14)
}

#Preview("Deus Ex · 03 메모리 상세 (360pt)", traits: .fixedLayout(width: 360, height: 690)) {
    DeusExPreviewFixtures.hostPanel(metric: .memory)
}

#Preview("Deus Ex · 03 메모리 과부하 (360pt)", traits: .fixedLayout(width: 360, height: 690)) {
    DeusExPreviewFixtures.hostPanel(metric: .memory, stressed: true)
}

#Preview("Deus Ex · 04 디스크 / SSD 상세 (360pt)", traits: .fixedLayout(width: 360, height: 690)) {
    DeusExPreviewFixtures.hostPanel(metric: .disk)
}

#Preview("Deus Ex · 05 네트워크 상세 (360pt)", traits: .fixedLayout(width: 360, height: 690)) {
    DeusExPreviewFixtures.hostPanel(metric: .network)
}

#Preview("Deus Ex · 06 배터리 / 전원 상세 (360pt)", traits: .fixedLayout(width: 360, height: 690)) {
    DeusExPreviewFixtures.hostPanel(metric: .battery, includeBattery: true)
}

#Preview("Deus Ex · 07 메모리 정리 패널 (360pt)", traits: .fixedLayout(width: 360, height: 690)) {
    DeusExPreviewFixtures.hostPanel(metric: .memory, memoryPanel: .details, stressed: true)
}

#Preview("Deus Ex · 08 프로세스 기록 (360pt)", traits: .fixedLayout(width: 360, height: 690)) {
    DeusExPreviewFixtures.hostPanel(stratum: .processes)
}

#Preview("Deus Ex · 09 에이전트 / MCP 기록 (360pt)", traits: .fixedLayout(width: 360, height: 690)) {
    DeusExPreviewFixtures.hostPanel(stratum: .agents)
}

#Preview("Deus Ex · 10 설정 시트 (360pt)", traits: .fixedLayout(width: 360, height: 690)) {
    DeusExPreviewFixtures.hostPanel(showSettingsSheet: true)
}

#Preview("Deus Ex · 11 저전력 메인 패널 (360pt)", traits: .fixedLayout(width: 360, height: 690)) {
    DeusExPreviewFixtures.hostPanel(metric: .cpu, lowPower: true)
}

#Preview("Deus Ex · 11 저전력 컴팩트 HUD", traits: .fixedLayout(width: 260, height: 42)) {
    DeusExPreviewFixtures.hostHUD(lowPower: true)
}
#endif
