#if DEBUG
import AppKit
import CydeckCore
import SwiftUI

/// What the scripted agent asks for.
enum AgentRequestScene: CaseIterable, Sendable {
    case one, three, sweep, wait, overload, lowPower, still

    var calls: [(tool: String, detail: String?)] {
        switch self {
        case .one, .overload, .still: [("get_developer_storage", nil)]
        case .three: [("get_top_processes", "cpu 10"), ("get_developer_storage", nil)]
        case .sweep: [("get_system_stats", nil)]
        case .wait: [("wait_for", "cpu_idle")]
        case .lowPower: [("get_top_processes", "memory 10"), ("get_alerts", nil)]
        }
    }

    /// What the agent asks, and what to look at.
    var caption: String {
        switch self {
        case .one: "한 곳: 알트가 요청을 두 손에 받아 디스크 카드에 건넵니다. 답도 알트의 손을 거쳐 AGT로 돌아갑니다."
        case .three: "세 곳: 알트의 손에서 빛이 셋으로 나뉘어 PROC, CPU, DISK로 갑니다."
        case .sweep: "훑기: 네 곳이 넘으면 알트의 손에서 시작한 빛이 화면 전체를 한 번 훑습니다."
        case .wait: "대기: CPU가 한가해질 때까지 알트가 빛을 들고 기다립니다."
        case .overload: "과부하 중: 이미 나와 있는 알트가 그대로 요청을 건넵니다."
        case .lowPower: "저전력: 움직임 없이 모서리 표시만 남깁니다."
        case .still: "동작 줄이기: 손이 나오지 않고 모서리 표시만 남깁니다."
        }
    }

    /// Seconds between the request and its answer.
    var work: Double { self == .wait ? 5 : 0.4 }

    fileprivate func screen() throws -> ScreenSnapshot {
        var screen = try self == .overload ? PanelFixtures.cyberpsychosisScreen() : PanelFixtures.screen()
        screen.panelAppearance = .cydeck
        return screen
    }
}

/// One scripted MCP session. It fills the same fields that the app reads from the log and the peer file.
struct ScriptedAgent {
    private let peer = UUID()
    private var calls: [ActivityStore.Call] = []
    private var impulses: [CollaborationImpulse] = []
    private var waitUntil: Date?

    mutating func ask(_ scene: AgentRequestScene, at now: Date = Date()) {
        calls = scene.calls.map { .init(date: now, agent: "claude-code", tool: $0.tool, detail: $0.detail, peer: peer.uuidString) } + calls
        calls = Array(calls.prefix(AppModel.visibleCallLimit))
        waitUntil = scene == .wait ? now.addingTimeInterval(55) : nil
        send(.inboundRequest(.tool))
    }

    mutating func reply() {
        waitUntil = nil
        send(.outboundTelemetry(.tool))
    }

    private mutating func send(_ exchange: Exchange) {
        impulses.removeAll { $0.exchange == exchange }
        impulses.append(.init(peerID: peer, sequence: (impulses.map(\.sequence).max() ?? 0) + 1, uptimeNS: Proc.nowNs(), exchange: exchange))
    }

    func apply(to screen: inout ScreenSnapshot) {
        let now = Date()
        var session = ActivityStore.Presence(name: "claude-code", pid: 4100, client: "claude-code", connectedAt: now, lastSeen: now)
        session.peerID = peer.uuidString
        session.waitUntil = waitUntil
        screen.agents = [session]
        screen.recentCalls = calls
        screen.collaboration = CollaborationSnapshot(
            bootID: "preview",
            peers: [PeerLink(peerID: peer, server: ProcessKey(pid: 4100, startToken: "1"), parent: ProcessKey(pid: 4000, startToken: "1"),
                             clientName: "claude-code", clientVersion: nil, protocolVersion: "2025-06-18", managed: true, phase: .connected,
                             evidence: .healthy, pathMatch: .same, buildMatch: .same, connectedAt: now, lastSeenAt: now,
                             lastToolCallAt: now, reverseReplyAt: nil, target: AgentTarget.claudeCode.rawValue, lastReplyAt: now)],
            activePeerCount: 1, impulses: impulses)
    }
}

/// The panel of the app with its own request tracker. Only the readings and the agent are scripted.
@MainActor final class AgentRequestPreview: NSViewController {
    /// The canvas draws the title bar of the window over the top of the view.
    private static let captionHeight: CGFloat = 52, titleHeight: CGFloat = 32
    static func size(width: CGFloat, captions: Bool) -> CGSize {
        CGSize(width: width, height: S.panelHeight + titleHeight + (captions ? captionHeight : 0))
    }

    private let scenes: [AgentRequestScene], captions: Bool, size: CGSize
    private let model = PanelModel()
    private let caption = NSTextField(wrappingLabelWithString: "")
    private(set) var panel: PanelHost?
    private(set) var scene: AgentRequestScene?
    private var agent = ScriptedAgent()
    private var script: Task<Void, Never>?

    /// One scene repeats by itself. All scenes come with captions.
    init(_ scene: AgentRequestScene? = nil, width: CGFloat = S.panelWidth) {
        scenes = scene.map { [$0] } ?? AgentRequestScene.allCases.filter { $0 != .still }
        captions = scene == nil
        size = Self.size(width: width, captions: captions)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = NSView(frame: CGRect(origin: .zero, size: size))
        root.appearance = NSAppearance(named: .darkAqua)
        root.wantsLayer = true
        root.layer?.backgroundColor = Ink.ground.cgColor
        caption.frame = CGRect(x: 14, y: 4, width: size.width - 28, height: Self.captionHeight - 8)
        caption.font = .systemFont(ofSize: 13)
        caption.isHidden = !captions
        root.addSubview(caption)
        view = root
        preferredContentSize = size
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard panel == nil else { return }
        view.window?.showCovered()
        L10n.withLocale(L10n.Language.ko.rawValue) {
            show(scenes[0])
            let panel = PanelHost(id: "agent-request-preview", model: model, theme: Theme(options: .init(reduceMotion: scenes == [.still])), standalone: true, openURL: { _ in }, starRepository: { _ in },
                                  confirm: { _, _ in })
            panel.managesWindowSize = false
            self.panel = panel
            addChild(panel.controller)
            view.addSubview(panel.controller.view)
            let height = S.panelHeight
            panel.controller.view.frame = CGRect(x: 0, y: captions ? Self.captionHeight : 0, width: size.width, height: height)
            panel.open(on: nil, suppressCRTTransition: true)
            panel.resize(to: CGSize(width: size.width, height: height))
            panel.attachExposedContent()
            script = Task { [weak self] in await self?.play() }
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        script?.cancel()
        panel?.retireSurface()
        panel?.controller.view.removeFromSuperview()
        panel?.controller.removeFromParent()
        panel = nil
    }

    private func play() async {
        // The panel replays nothing at its first look, and it needs a moment to load Alt.
        var pause = 1.2
        while !Task.isCancelled {
            for scene in scenes {
                for _ in 0..<(captions ? 2 : 1) {
                    show(scene)
                    guard await rest(pause) else { return }
                    agent.ask(scene)
                    show(scene)
                    guard await rest(scene.work) else { return }
                    agent.reply()
                    show(scene)
                    pause = scene == .lowPower ? 1.5 : 3
                }
                guard await rest(1) else { return }
            }
        }
    }

    /// The app reads the Mac again and again, so the panel gets a new look each second.
    private func rest(_ seconds: Double) async -> Bool {
        var left = seconds
        while left > 0 {
            guard (try? await Task.sleep(for: .seconds(min(1, left)))) != nil else { return false }
            left -= 1
            if left > 0, let scene { show(scene) }
        }
        return true
    }

    private func show(_ next: AgentRequestScene) {
        guard var screen = try? next.screen() else { return }
        scene = next
        caption.stringValue = next.caption
        panel?.lowPower = next == .lowPower
        agent.apply(to: &screen)
        model.show(screen)
    }
}
#endif
