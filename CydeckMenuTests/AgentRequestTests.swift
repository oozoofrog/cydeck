import AppKit
import Combine
@_spi(Fixtures) @testable import CydeckCore
import Foundation
import ImageIO
import Swiftal
import Testing
import UniformTypeIdentifiers
@testable import CydeckMenu

@MainActor
struct AgentRequestTests {
    private static let peer = UUID()
    private static let now = Date(timeIntervalSince1970: 1_767_000_000)
    private static let uptime: UInt64 = 900_000_000_000

    private func call(_ tool: String, _ detail: String? = nil, age: TimeInterval = 0, peer: UUID? = AgentRequestTests.peer) -> ActivityStore.Call {
        .init(date: Self.now.addingTimeInterval(-age), agent: "claude-code", tool: tool, detail: detail, peer: peer?.uuidString)
    }

    /// `replied` is the age of the last reply in seconds. `waiting` is the rest of a live wait.
    private func screen(_ calls: [ActivityStore.Call], replied: TimeInterval? = nil, waiting: TimeInterval? = nil,
                        at now: Date = AgentRequestTests.now, uptime: UInt64 = AgentRequestTests.uptime) throws -> ScreenSnapshot {
        var screen = try PanelFixtures.screen()
        screen.panelAppearance = .cydeck
        screen.recentCalls = calls
        var session = ActivityStore.Presence(name: "claude-code", pid: 4100, client: "claude-code", connectedAt: now, lastSeen: now)
        session.peerID = Self.peer.uuidString
        session.waitUntil = waiting.map { now.addingTimeInterval($0) }
        screen.agents = [session]
        let link = PeerLink(peerID: Self.peer, server: ProcessKey(pid: 4100, startToken: "1"), parent: ProcessKey(pid: 4000, startToken: "1"),
                            clientName: "claude-code", clientVersion: "1.0.0", protocolVersion: "2025-06-18", managed: true,
                            phase: .connected, evidence: .healthy, pathMatch: .same, buildMatch: .same, connectedAt: now,
                            lastSeenAt: now, lastToolCallAt: now, reverseReplyAt: nil, target: AgentTarget.claudeCode.rawValue,
                            lastReplyAt: now)
        let impulses = replied.map {
            [CollaborationImpulse(peerID: Self.peer, sequence: 2, uptimeNS: UInt64(Double(uptime) - $0 * 1e9), exchange: .outboundTelemetry(.tool))]
        } ?? []
        screen.collaboration = CollaborationSnapshot(bootID: "requests", peers: [link], activePeerCount: 1, impulses: impulses)
        return screen
    }

    /// Looks at `screen` when `after` seconds have passed since the start of the test clock.
    private func look(_ tracker: inout AgentRequestTracker, _ screen: ScreenSnapshot, after: Double = 0, animated: Bool = true,
                      carried: Bool = false) {
        tracker.ingest(screen, now: Self.now.addingTimeInterval(after), uptimeNS: Self.uptime + UInt64(after * 1e9),
                       gpuNow: 100 + after, animated: animated, carried: carried)
    }

    // MARK: Signal

    @Test func everyToolOfTheServerHasAnInstrument() {
        let tools = MCPServer.toolNames
        #expect(tools.count == 17)
        for tool in tools {
            let targets = AgentRequestTarget.targets(tool: tool, detail: nil)
            #expect(targets?.isEmpty == false, "\(tool) has no instrument on the deck")
        }
        #expect(AgentRequestTarget.targets(tool: "no_such_tool", detail: nil) == nil)
    }

    @Test func theDetailOfACallPicksItsInstrument() {
        func targets(_ tool: String, _ detail: String) -> [AgentRequestTarget]? { AgentRequestTarget.targets(tool: tool, detail: detail) }
        #expect(targets("get_top_processes", "memory 10") == [.processes, .metric(.memory)])
        #expect(targets("get_top_processes", "cpu 5") == [.processes, .metric(.cpu)])
        #expect(targets("get_top_processes", "gpu 5") == [.processes, .metric(.gpu)])
        #expect(targets("get_top_processes", "disk 5") == [.processes, .metric(.disk)])
        #expect(targets("get_top_processes", "network 5") == [.processes, .metric(.network)])
        #expect(targets("get_top_processes", "power 5") == [.processes, .metric(.battery)])
        let waits: [(String, AgentRequestTarget)] = [
            ("cpu_idle", .metric(.cpu)), ("memory_pressure_normal", .metric(.memory)), ("disk_free_above", .metric(.disk)),
            ("port_listening", .metric(.network)), ("load_alert", .alerts), ("process_exit", .processes), ("process_started with args filter", .processes),
        ]
        for (detail, target) in waits { #expect(targets("wait_for", detail) == [target], "\(detail)") }
        #expect(targets("configure_load_alerts", "set gpu") == [.alerts])
    }

    @Test func aRequestAndItsAnswerInOneLookBothPlay() throws {
        var tracker = AgentRequestTracker()
        look(&tracker, try screen([]))
        look(&tracker, try screen([call("get_developer_storage")], replied: 0), after: 0.25)
        let request = try #require(tracker.requests.active.first)
        #expect(tracker.requests.active.count == 1)
        #expect(request.targets == [.metric(.disk)] && request.start == 100.25)
        #expect(abs(try #require(request.answer) - 100.85) < 1e-9, "the answer leaves after the arrival and the scan")
        #expect(abs(request.end - 101.2) < 1e-9)
        look(&tracker, try screen([call("get_developer_storage")], replied: 0), after: 2)
        #expect(tracker.requests.active.isEmpty && tracker.requests.traces[.metric(.disk)] != nil)
    }

    @Test func anOpenRequestHoldsUntilItsOwnReply() throws {
        var tracker = AgentRequestTracker()
        look(&tracker, try screen([]))
        // The reply in the peer file is older than the call.
        look(&tracker, try screen([call("get_developer_storage")], replied: 3))
        #expect(tracker.requests.active.first?.answer == nil)
        look(&tracker, try screen([call("get_developer_storage")], replied: 3), after: 3)
        #expect(tracker.requests.active.count == 1)
        look(&tracker, try screen([call("get_developer_storage")], replied: -4), after: 5)
        #expect(tracker.requests.active.first?.answer == 105)

        // A reply that never comes does not hold the aim for ever.
        var lost = AgentRequestTracker()
        look(&lost, try screen([]))
        look(&lost, try screen([call("get_developer_storage")]))
        look(&lost, try screen([call("get_developer_storage")]), after: 21)
        #expect(lost.requests.active.isEmpty)
    }

    /// The file cuts the date of a call to one second, so only the boot clock can tell a reply of the call before.
    @Test func aReplyOfTheSameSecondBelongsToTheCallBefore() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-request-second-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ActivityStore(directory: dir), at = Self.now.addingTimeInterval(0.8)
        store.record(.init(date: at, agent: "claude-code", tool: "get_developer_storage", peer: Self.peer.uuidString,
                           askedNS: Self.uptime + 800_000_000))
        let read = store.recentCalls(limit: 1)
        #expect(read.first?.date == Self.now && read.first?.askedNS == Self.uptime + 800_000_000)
        var tracker = AgentRequestTracker()
        look(&tracker, try screen([]))
        // The reply went out 0.5 s after the full second, 0.3 s before the call.
        look(&tracker, try screen(read, replied: -0.5), after: 0.9)
        #expect(tracker.requests.active.count == 1 && tracker.requests.active.first?.answer == nil)
        look(&tracker, try screen(read, replied: -2), after: 2.1)
        #expect(tracker.requests.active.first?.answer == 102.1)
    }

    @Test func oldCallsLeaveOnlyATrace() throws {
        var opened = AgentRequestTracker()
        look(&opened, try screen([call("get_developer_storage", age: 1), call("get_alerts", age: 61)], replied: 0))
        #expect(opened.requests.active.isEmpty, "opening the panel replays nothing")
        #expect(Set(opened.requests.traces.keys) == [.metric(.disk)])

        var late = AgentRequestTracker()
        look(&late, try screen([]))
        look(&late, try screen([call("get_developer_storage", age: 5)], replied: 0))
        #expect(late.requests.active.isEmpty && late.requests.traces.count == 1)
        look(&late, try screen([call("get_developer_storage", age: 5)], replied: 0), after: 56)
        #expect(late.requests.traces.isEmpty, "the trace ends after one minute")
    }

    @Test func aWaitHoldsItsAimUntilItEnds() throws {
        let wait = call("wait_for", "cpu_idle", age: 10)
        var tracker = AgentRequestTracker()
        look(&tracker, try screen([wait], waiting: 45))
        let held = try #require(tracker.requests.active.first)
        #expect(held.held && held.answer == nil)
        #expect(held.start + held.arrival + AgentRequest.scan == 100, "an old wait opens at its scan step")
        look(&tracker, try screen([wait], waiting: 45), after: 30)
        #expect(tracker.requests.active.count == 1)
        look(&tracker, try screen([wait]), after: 32)
        #expect(tracker.requests.active.first?.answer == 132)
        look(&tracker, try screen([wait]), after: 33)
        #expect(tracker.requests.active.isEmpty)
    }

    /// Both ask about the same instrument. The short call ends, the wait does not.
    @Test func aCallDuringAWaitDoesNotEndTheWait() throws {
        let wait = call("wait_for", "disk_free_above", age: 10), short = call("get_developer_storage")
        var tracker = AgentRequestTracker()
        look(&tracker, try screen([wait], waiting: 45))
        look(&tracker, try screen([short, wait], replied: 0, waiting: 45), after: 0.25)
        #expect(tracker.requests.active.map(\.held) == [false, true])
        let joined = AgentRequestMarks(tracker.requests, stage: true) { _ in .slot(.disk) }
        #expect(joined.aims.map(\.answer) == [nil] && joined.aims.first?.start == tracker.requests.active.last?.start)
        look(&tracker, try screen([short, wait], replied: 0, waiting: 45), after: 3)
        #expect(tracker.requests.active.map(\.held) == [true] && tracker.requests.active.first?.answer == nil)
        look(&tracker, try screen([short, wait], replied: 0), after: 4)
        #expect(tracker.requests.active.first?.answer == 104)
    }

    @Test func equalRecordsOfOneSecondAreDifferentCalls() {
        let a = call("get_system_stats"), b = call("get_alerts")
        #expect(AgentRequestTracker.newCalls([a, a, b], since: [a, b]) == [a])
        #expect(AgentRequestTracker.newCalls([a, b], since: [a, b]).isEmpty)
        #expect(AgentRequestTracker.newCalls([b, a, a, a, a, a], since: [a, a, a, a, a, a]) == [b])
        #expect(AgentRequestTracker.newCalls([a], since: []) == [a])
        #expect(AgentRequestTracker.newCalls([], since: [a]).isEmpty)
    }

    @Test func aBurstForOneInstrumentIsOneScene() throws {
        var tracker = AgentRequestTracker()
        look(&tracker, try screen([]))
        let one = call("get_developer_storage")
        look(&tracker, try screen([one]))
        look(&tracker, try screen([one, one, one]), after: 0.3)
        #expect(tracker.requests.active.map(\.start) == [100])
    }

    @Test func staticModesKeepOnlyTheTrace() throws {
        var tracker = AgentRequestTracker()
        look(&tracker, try screen([]), animated: false)
        look(&tracker, try screen([call("get_developer_storage")], replied: 0), animated: false)
        #expect(tracker.requests.active.isEmpty && tracker.requests.traces.count == 1)
    }

    // MARK: Drawing

    private func panel(_ requests: AgentRequests, width: CGFloat = 380, stratum: PanelStratum = .system, blend: Float = 0,
                       options: DisplayOptions = .init(), language: L10n.Language = .en, hands: Bool = true) throws -> SwiftalPanelState {
        var state = SwiftalPanelState(data: PanelData(try screen([])), theme: Theme(options: options),
                                      size: CGSize(width: width, height: S.panelHeight), stratum: stratum, language: language)
        state.requests = requests
        state.handsReady = hands && UpdateRelief.openHands != nil
        state.implantBlend = blend
        return state
    }

    private func requests(_ calls: [ActivityStore.Call], start: Double = 10, answer: Double? = 10.6, held: Bool = false,
                          carried: Bool = false) -> AgentRequests {
        var requests = AgentRequests()
        for call in calls {
            let targets = AgentRequestTarget.targets(tool: call.tool, detail: call.detail) ?? []
            requests.active.append(.init(call: call, targets: targets, start: start, answer: answer, held: held, carried: carried))
            for target in targets { requests.traces[target] = call }
        }
        return requests
    }

    @Test func threePlacesAreAimsAndFourAreOneSweep() throws {
        let three = try panel(requests([call("get_top_processes", "cpu 10"), call("get_developer_storage")])).requestMarks
        #expect(three.aims.map(\.place) == [.tab(.processes), .slot(.cpu), .slot(.disk)])
        let all = requests([call("get_system_stats")])
        let sweep = try panel(all).requestMarks
        #expect(sweep.aims.map(\.place) == [.stage])
        #expect(Set(sweep.traces.keys) == Set(MetricID.allCases.map(AgentRequestPlace.slot)))
        #expect(sweep.traces.values.allSatisfy { $0 == 10.25 }, "a trace appears with the scan")
        // The cards are hidden: the request goes to what is on screen.
        #expect(try panel(all, stratum: .agents).requestMarks.aims.map(\.place) == [.tab(.system)])
        #expect(try panel(all, blend: 1).requestMarks.aims.map(\.place) == [.mode(.internal)])

        var both = requests([call("wait_for", "cpu_idle")], answer: nil, held: true)
        both.active.insert(contentsOf: all.active, at: 0)
        #expect(try panel(both).requestMarks.aims.map(\.place) == [.stage, .slot(.cpu)], "the wait keeps its card")
    }

    /// A signal that is still open stays on screen until its own answer, also when newer ones pass.
    @Test func newerRequestsEndNoOpenOne() throws {
        func marks(_ list: [AgentRequests], stratum: PanelStratum = .system) throws -> AgentRequestMarks {
            var all = AgentRequests()
            for one in list {
                all.active += one.active
                all.traces.merge(one.traces) { newer, _ in newer }
            }
            return try panel(all, stratum: stratum).requestMarks
        }
        let answer = 20 + AgentRequest.arrival(true) + AgentRequest.scan
        let stats = requests([call("get_system_stats")], start: 20, answer: answer, carried: true)
        let cpu = requests([call("get_top_processes", "cpu 5")], start: 20, answer: answer, carried: true)
        let wait = requests([call("wait_for", "cpu_idle")], answer: nil, held: true, carried: true)
        for newer in [stats, cpu] {
            let shown = try marks([newer, wait])
            let aim = try #require(shown.aims.first { $0.place == .slot(.cpu) })
            #expect(aim.answer == nil && aim.start == 10, "the wait keeps its card and its light")
            #expect(shown.presence?.since == 10 && shown.presence?.until == .infinity, "Alt stays with it")
            #expect(shown.aims.count == 2)
        }
        // Five waits at once, one for each place that a wait can have.
        let waits = ["cpu_idle", "memory_pressure_normal", "disk_free_above", "port_listening", "process_exit"]
        #expect(try marks([requests(waits.map { call("wait_for", $0) }, answer: nil, held: true)]).aims.count == 5)

        // Four calls are one sweep. It ends with the last of them, and what is not on the stage keeps its mark.
        let slow = requests([call("get_developer_storage")], answer: nil, carried: true)
        let badge = requests([call("get_environment")], start: 10.1, answer: nil, carried: true)
        let quick = requests([call("get_top_processes", "memory 5"), call("get_stats_history")], start: 10.2, answer: 11.2, carried: true)
        let sweep = try marks([quick, badge, slow])
        #expect(sweep.aims.first == .init(place: .stage, start: 10, answer: nil, carried: true))
        #expect(Set(sweep.aims.map(\.place)) == [.stage, .tab(.processes), .badge])
        #expect(sweep.presence?.until == .infinity)
        // One that is already on its way back gives the place to the next.
        let gone = requests([call("get_developer_storage")], start: 10, answer: 10.9, carried: true)
        let next = requests([call("get_developer_storage")], start: 11, answer: 11.9, carried: true)
        #expect(try marks([next, gone]).aims == [.init(place: .slot(.disk), start: 11, answer: 11.9, carried: true)])
        #expect(try marks([quick, badge, slow], stratum: .agents).aims.count == 3, "SYS, PROC and the badge")
    }

    @Test(arguments: [CGFloat(320), 380])
    func aRequestAddsNoLayersAndStaysInsideThePanel(_ width: CGFloat) async throws {
        func scene(_ requests: AgentRequests, _ options: DisplayOptions = .init()) async throws -> RenderScene {
            let state = try panel(requests, width: width, options: options)
            return await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(state.data.screen)),
                                       viewport: .init(width: Float(width), height: Float(S.panelHeight))).buildScene()
        }
        let still = try await scene(.init())
        for calls in [[call("get_developer_storage")], [call("get_top_processes", "cpu 10"), call("get_developer_storage")],
                      [call("get_system_stats")], [call("get_stats_history"), call("get_environment"), call("get_alerts")]] {
            let busy = try await scene(requests(calls))
            #expect(busy.spatialLayers.map(\.id) == still.spatialLayers.map(\.id))
            #expect(busy.textRuns.map(\.frame) == still.textRuns.map(\.frame), "a request moves no text")
            let marks = busy.primitives.filter { $0.effect?.startTime ?? 0 >= 10 }
            #expect(!marks.isEmpty)
            for mark in marks where mark.effect?.kind == .jitterOutline {
                #expect(mark.frame.x >= 0 && mark.frame.maxX <= Float(width), "\(calls[0].tool) \(mark.frame)")
            }
            #expect(marks.allSatisfy { ($0.effect?.duration ?? 0) > 0 }, "every part ends by itself")
        }
        let low = try await scene(AgentRequests(traces: requests([call("get_system_stats")]).traces), .init(load: .stasis, lowPower: true))
        #expect(low.primitives.allSatisfy { $0.effect == nil })
    }

    @Test func aFocusedInstrumentSaysItsLastRequest() async throws {
        let calls = [call("get_top_processes", "cpu 10"), call("get_stats_history", "5m"), call("get_external_devices"),
                     call("get_agent_sessions"), call("get_alerts"), call("get_environment")]
        for options in [DisplayOptions(), .init(load: .stasis, lowPower: true)] {
            let state = try panel(requests(calls), options: options)
            let scene = await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(state.data.screen)),
                                            viewport: .init(width: 380, height: Float(S.panelHeight))).buildScene()
            let ids = ["metric.cpu", PanelStratum.processes.focusID, PanelStratum.agents.focusID, PanelStratum.system.focusID, "panel.header"]
                + (options.lowPower ? ["lowPower.summary"] : ["strain.gauge", PanelFocus.anatomyMode(.implants).id])
            for id in ids {
                let node = try #require(scene.accessibilityNodes.first { $0.identifier == id }, "\(id)")
                #expect(node.help?.contains("claude-code") == true, "\(id) lp=\(options.lowPower)")
                #expect(node.label?.contains("claude-code") != true, "a changed label would be announced")
            }
        }
    }

    @Test func theHUDAimsOnlyInXRayAndDrawsNoTrace() async throws {
        for style in [OverlayStyle.xray, .strip] {
            var hud = try screen([])
            hud.overlayOptions.style = style
            let presentation = OverlayPresentation(screen: hud, agentActiveRecently: true, options: .init())
            func effects(_ requests: AgentRequests) async -> Int {
                let state = SwiftalOverlayState(presentation: presentation, theme: Theme(), requests: requests)
                let scene = await SwiftalEngine(root: SwiftalOverlayHUDView(state: state), viewport: state.viewport).buildScene()
                return scene.primitives.count { $0.effect?.startTime ?? 0 >= 10 }
            }
            #expect(await effects(.init()) == 0)
            #expect(await (effects(requests([call("get_top_processes", "cpu 10")])) > 0) == (style == .xray))
            #expect(await (effects(requests([call("get_system_stats")])) > 0) == (style == .xray))
            #expect(await effects(AgentRequests(traces: requests([call("get_system_stats")]).traces)) == 0)
        }
    }

    // MARK: Alt

    private func scene(_ state: SwiftalPanelState) async -> RenderScene {
        await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(state.data.screen)),
                            viewport: .init(width: Float(state.size.width), height: Float(state.size.height))).buildScene()
    }

    private func overloaded(_ requests: AgentRequests) throws -> SwiftalPanelState {
        var state = try panel(requests), hot = try PanelFixtures.cyberpsychosisScreen()
        hot.panelAppearance = .cydeck
        (hot.agents, hot.collaboration) = (state.data.screen.agents, state.data.screen.collaboration)
        state.data = PanelData(hot)
        return state
    }

    @Test func altCarriesARequestOnlyWhenNothingElseNeedsHer() throws {
        func carrier(_ change: (inout SwiftalPanelState) throws -> Void) throws -> AltCarrier {
            var state = try panel(.init())
            try change(&state)
            return state.altCarrier
        }
        func screen(_ state: inout SwiftalPanelState, _ change: (inout ScreenSnapshot) -> Void) {
            var screen = state.data.screen
            change(&screen)
            state.data = PanelData(screen)
        }
        func dynamics(_ stage: Int, flicker: Double? = nil, dissolve: Double? = nil) -> OverloadDynamicsSnapshot {
            OverloadDynamicsSnapshot(faults: [:], cascade: OverloadCascade(faults: [:], effectiveStage: stage), effectiveStage: stage,
                                     spike: nil, dieCooldowns: [:], gridCooldownEpoch: nil, altDissolveEpoch: dissolve,
                                     altFlickerEpoch: flicker, altBreachPulseEpoch: nil, lowBatteryFault: false, highPowerFault: false,
                                     lowDiskSpaceFault: false, memoryCompressionRatio: 0, swapActive: false)
        }
        #expect(try carrier { _ in } == .hands)
        #expect(try carrier { $0.handsReady = false } == .none, "the panel does not wait for her")
        #expect(try carrier { $0.softwareUpdate = UpdateNotice(phase: .ready, release: nil, verifiedAt: 0) } == .none)
        for (level, expected) in [(ICEShieldLevel.seal, AltCarrier.none), (.damp, .hands), (.standard, .hands), (.raw, .hands)] {
            #expect(try carrier { screen(&$0) { $0.iceShield = level } } == expected, "\(level)")
        }
        for options in [DisplayOptions(reduceMotion: true), .init(increaseContrast: true), .init(reduceTransparency: true),
                        .init(load: .stasis), .init(lowPower: true)] {
            #expect(try carrier { $0.theme.options = options } == .none, "\(options)")
        }
        for (stage, expected) in [(1, AltCarrier.hands), (2, .hands), (3, .ghost), (4, .ghost)] {
            #expect(try carrier { $0.overloadDynamics = dynamics(stage) } == expected, "stage \(stage)")
        }
        for options in [DisplayOptions(reduceMotion: true), .init(load: .stasis)] {
            #expect(try carrier { ($0.overloadDynamics, $0.theme.options) = (dynamics(4), options) } == .none, "overload, \(options)")
        }
        #expect(try carrier { ($0.overloadDynamics, $0.overloadClock) = (dynamics(2, flicker: 5), 5.1) } == .none)
        #expect(try carrier { ($0.overloadDynamics, $0.overloadClock) = (dynamics(0, dissolve: 5), 5.1) } == .none)
        for stratum in [PanelStratum.processes, .agents] { #expect(try carrier { $0.stratum = stratum } == .none, "\(stratum)") }
        #expect(try carrier { $0.implantBlend = 1 } == .none)
        #expect(try carrier { $0.hideSharedElements = true } == .none)
        #expect(try carrier { $0.transitions.stratumReveal = 0.5 } == .none)
        #expect(try carrier { screen(&$0) { $0.panelAppearance = .dem } } == .none)
        for factor in MacFormFactor.allCases {
            #expect(try carrier { screen(&$0) { $0.hardware.formFactor = factor } } == (factor == .macPro ? .none : .hands), "\(factor)")
        }
    }

    /// The model takes longer than a frame. In a new process nothing has read it yet, so the time of the first use tells
    /// whether the scene did.
    @Test func thePanelNeverReadsHerModelItself() async {
        await #expect(processExitsWith: .success) {
            try await AgentRequestTests().buildWithoutHands()
            let start = ContinuousClock.now
            let alt = UpdateRelief.openHands
            #expect(alt != nil && ContinuousClock.now - start > .milliseconds(20), "the scene had read the model")
        }
    }

    private func buildWithoutHands() async throws {
        for requests in [AgentRequests(), requests([call("get_developer_storage")], carried: true)] {
            #expect(await scene(try panel(requests, hands: false)).primitives.isEmpty == false)
        }
    }

    /// Only two hands are left of her. They are level, end softly at the wrists and lie between the cards.
    @Test func onlyHerHandsAreShown() throws {
        let alt = try #require(UpdateRelief.openHands), wrist = UpdateRelief.OpenHands.wrist
        #expect(alt.mesh.vertices.count < 4000, "\(alt.mesh.vertices.count) vertices")
        let shown = alt.mesh.vertices.filter { $0.color.w > 0.004 }
        let sides = [Float(-1), 1].map { side in shown.filter { $0.position.x * side > 0 }.map(\.position) }
        for hand in sides {
            #expect(hand.count > 1000)
            #expect(hand.allSatisfy { (2...wrist.upperBound).contains(abs($0.x)) && (8...23).contains($0.y) }, "nothing but hands")
        }
        let tops = try sides.map { try #require($0.map(\.y).min()) }
        #expect(abs(tops[0] - tops[1]) < 0.01, "both are level: \(tops)")
        let ends = alt.mesh.vertices.filter { abs($0.position.x) > wrist.upperBound - 1 }
        #expect(!ends.isEmpty && ends.allSatisfy { $0.color.w < 0.06 && $0.emissive < 0.06 }, "a wrist has no edge")
        #expect(alt.lit.count > 300)

        for factor in MacFormFactor.allCases where factor != .macPro {
            for width: Float in [320, 360, 380] {
                let geo = AnatomyStageGeometry(layout: MacAnatomyLayout(factor), width: width - 24), hands = AltRequestView.hands(alt, on: geo)
                let points = shown.map { hands.point(SIMD2($0.position.x, $0.position.y)) } + alt.lit.map { hands.point($0.point) }
                #expect(points.allSatisfy { $0.x > geo.slot(.network).maxX && $0.x < geo.slot(.battery).x && $0.y < geo.size.height + 1 },
                        "\(factor) \(width): the hands touch a card")
                #expect(hands.light.y > geo.board.maxY, "\(factor) \(width): the light is below the chassis")
                #expect(geo.slot(.network).maxX < geo.slot(.battery).x)
            }
        }
    }

    @Test func aBurstKeepsWhoeverHasTheSignal() throws {
        var tracker = AgentRequestTracker()
        look(&tracker, try screen([]))
        let first = call("get_developer_storage")
        look(&tracker, try screen([first]))
        look(&tracker, try screen([first, first]), after: 0.3, carried: true)
        let request = try #require(tracker.requests.active.first)
        #expect(tracker.requests.active.count == 1 && request.start == 100 && !request.carried, "the scan does not move")
    }

    @Test func aRequestGoesThroughHerHandsBothWays() throws {
        var tracker = AgentRequestTracker()
        look(&tracker, try screen([]), carried: true)
        look(&tracker, try screen([call("get_developer_storage")], replied: 0), carried: true)
        let request = try #require(tracker.requests.active.first)
        #expect(request.carried && request.end - request.start <= 1.6 + 1e-9, "\(request.end - request.start) s")
        let aim = try #require(try panel(tracker.requests).requestMarks.aims.first), answer = try #require(aim.answer)
        let steps = [aim.toHands.start, aim.toHands.start + aim.toHands.time, aim.taken, aim.toPlace.start,
                     aim.toPlace.start + aim.toPlace.time, aim.scan, aim.scan + AgentRequest.scan, answer,
                     answer + aim.toPlace.backTime, try #require(aim.returned), try #require(aim.toHands.back),
                     try #require(aim.toHands.back) + aim.toHands.backTime, request.end]
        #expect(steps == steps.sorted(), "AGT, her hands, the card, her hands, AGT: \(steps)")
        #expect(aim.passed == aim.toHands.back && abs(aim.toPlace.start - aim.taken - AgentRequest.hold) < 1e-9, "she holds it both times")
    }

    /// The marks of a scene as they are lit at `time`, in panel points.
    private func lit(_ scene: RenderScene, at time: Double, _ color: ColorRGBA) -> [Rect2D] {
        scene.primitives.compactMap {
            guard let effect = $0.effect, effect.kind == .jitterOutline, effect.startTime >= 10, effect.startTime <= time,
                  time < effect.startTime + Double(effect.duration) else { return nil }
            let c = $0.fill
            guard abs(c.r - color.r) + abs(c.g - color.g) + abs(c.b - color.b) < 0.01 else { return nil }
            return $0.frame
        }
    }

    @Test(arguments: [CGFloat(320), 380])
    func altIsBetweenTheAgentAndTheCard(_ width: CGFloat) async throws {
        let answer = 10 + AgentRequest.arrival(true) + AgentRequest.scan
        let state = try panel(requests([call("get_developer_storage")], answer: answer, carried: true), width: width)
        let still = await scene(try panel(.init(), width: width)), busy = await scene(state)
        let added = Set(busy.spatialLayers.map(\.id)).subtracting(still.spatialLayers.map(\.id))
        #expect(added == [AltRequestView.goesID, AltRequestView.comesID])
        let entries = busy.viewports3D.count + busy.spatialLayers.count
        #expect(entries <= 51, "the layer table stays inline: \(entries)")
        #expect(busy.textRuns.map(\.frame) == still.textRuns.map(\.frame), "she moves no text")
        let hands = try #require(busy.spatialLayers.first { $0.id == AltRequestView.goesID })
        #expect(hands.declared.opacity == AltRequestView.opacity(.standard) && !hands.declared.interactive)
        #expect(AltRequestView.opacity(.damp) < AltRequestView.opacity(.standard))
        #expect(busy.spatialLayers.first { $0.id == AltRequestView.comesID }?.declared.opacity == 0, "hidden until she comes")

        // Her hands are on the stage below the chassis, the card is at its trailing edge.
        let alt = try #require(UpdateRelief.openHands), light = AltRequestView.hands(alt, on: AnatomyStageGeometry(layout: state.anatomyLayout, width: state.contentWidth)).light
        let stage = try #require(busy.viewports3D.first { $0.id == PanelSpatial.stageViewportID }).frame
        let palms = SIMD2(stage.x + light.x, stage.y + light.y)
        func atHands(_ time: Double, _ color: ColorRGBA) -> Int {
            lit(busy, at: time, color).count { abs($0.midX - palms.x) < 45 && abs($0.midY - palms.y) < 45 }
        }
        #expect(atHands(10.1, CydeckRequest.ink) == 0, "the signal is still on its way")
        #expect(atHands(10.3, CydeckRequest.ink) > 100, "it lights up her hands")
        #expect(atHands(answer + 0.05, CydeckRequest.answerInk) == 0)
        #expect(atHands(answer + AgentRequest.give + 0.1, CydeckRequest.answerInk) > 100, "the answer does, too")
        #expect(lit(busy, at: answer + 1, CydeckRequest.ink).allSatisfy { $0.width <= 10 }, "only the corner mark stays")
    }

    @Test func aBurstIsOneAppearance() throws {
        func aims(_ starts: [Double], open: Bool = false) throws -> (since: Double, until: Double)? {
            var requests = AgentRequests()
            for (index, start) in starts.enumerated() {
                requests.active.insert(.init(call: call("get_developer_storage"), targets: [.metric(MetricID.allCases[index])], start: start,
                                             answer: open && index == 0 ? nil : start + 0.91, held: open && index == 0, carried: true), at: 0)
            }
            return try panel(requests).requestMarks.presence
        }
        let passed = 0.91 + AgentRequest.give + AgentRequest.hold
        let burst = try #require(try aims([10, 10.4, 11.5]))
        #expect(burst.since == 10 && abs(burst.until - (11.5 + passed)) < 1e-9, "she stays until the last answer has left")
        let late = try #require(try aims([10, 10 + passed + 0.05]))
        #expect(abs(late.since - (10 + passed + 0.05 - 0.15)) < 1e-9, "she turns back while she is still fading")
        #expect(try #require(try aims([10, 20])).since == 20)
        #expect(try #require(try aims([10, 11], open: true)) == (10, .infinity), "she waits")
        #expect(try aims([]) == nil)
    }

    @Test func aWaitIsHeldInHerHands() async throws {
        let held = requests([call("wait_for", "cpu_idle")], answer: nil, held: true, carried: true)
        let state = try panel(held), waiting = await scene(state)
        for time in [12.0, 40, 64] { #expect(lit(waiting, at: time, CydeckRequest.ink).count > 100, "\(time)") }
        let moves = state.altTransitions(since: 10, until: .infinity)
        #expect(moves.last?.from == moves.last?.to, "she does not go")

        // A wait that began before she was there goes over to her, and its scan stays where it was.
        let wait = call("wait_for", "cpu_idle")
        var tracker = AgentRequestTracker()
        look(&tracker, try screen([wait], waiting: 45))
        let scan = try #require(tracker.requests.active.first.map { $0.start + $0.arrival })
        look(&tracker, try screen([wait], waiting: 45), after: 2, carried: true)
        let moved = try #require(tracker.requests.active.first)
        #expect(moved.carried && abs(moved.start + moved.arrival - scan) < 1e-9)
    }

    @Test func theOverloadKeepsItsOwnAlt() async throws {
        let answer = 10 + AgentRequest.arrival(true) + AgentRequest.scan
        let asked = requests([call("get_developer_storage")], answer: answer, carried: true)
        let calm = await scene(try overloaded(.init())), busy = await scene(try overloaded(asked))
        #expect(busy.meshes3D.map(\.id) == calm.meshes3D.map(\.id), "no second Alt")
        #expect(busy.spatialLayers.map(\.id) == calm.spatialLayers.map(\.id))
        let ghost = AltOverloadGhostView.ghostLayerID
        #expect(busy.spatialLayers.first { $0.id == ghost }?.declared == calm.spatialLayers.first { $0.id == ghost }?.declared)
        #expect(lit(busy, at: 10.3, CydeckRequest.ink).count > 100, "her hands take the light")
    }

    @Test func theAgentsTabAsksWithoutAlt() throws {
        let own = requests([call("get_agent_sessions")], carried: true)
        #expect(try panel(own).requestMarks.presence == nil, "nothing leaves the tab")
    }

    // MARK: Host

    @Test func theHostPlaysARequestInThreeScenesAndDropsItInLowPower() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-request-host-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "cydeck.request.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(directory: dir, defaults: defaults, ticks: false)
        defer { model.shutdown() }
        func live(_ calls: [ActivityStore.Call], replied: TimeInterval? = nil) throws -> ScreenSnapshot {
            try screen(calls, replied: replied, at: Date(), uptime: Proc.nowNs())
        }
        let host = PanelHost(id: "requests", model: model, theme: Theme(), confirm: { _, _ in })
        let source = CurrentValueSubject<ScreenSnapshot, Never>(try live([]))
        host.open(on: nil)
        host.crt.snapOpen()
        host.attachExposedContent(from: source.eraseToAnyPublisher())
        defer { host.close() }
        let view = try #require(host.swiftalHostView)
        await view.engine.waitUntilIdle()
        let roots = host.rootReplacementCount

        let asked = ActivityStore.Call(date: Date(), agent: "claude-code", tool: "get_developer_storage", peer: Self.peer.uuidString)
        source.send(try live([asked]))
        #expect(host.rootReplacementCount == roots + 1)
        source.send(try live([asked]))
        #expect(host.rootReplacementCount == roots + 1, "a request that is still open builds nothing new")
        source.send(try live([asked], replied: 0))
        #expect(host.rootReplacementCount == roots + 2)
        #expect(host.lastPlayedCollaborationTransitions.isEmpty, "the rail trace does not repeat the signal")
        await view.engine.waitUntilIdle()
        let passes = view.engine.layoutPassCount
        try await Task.sleep(for: .milliseconds(500))
        #expect(view.engine.layoutPassCount == passes, "nothing is laid out while the scene plays")

        host.lowPower = true
        let scene = try #require(view.engine.latestScene)
        await view.engine.waitUntilIdle()
        #expect((view.engine.latestScene ?? scene).primitives.allSatisfy { $0.effect == nil })
    }

    @Test func theHostBringsAltOnceForABurstAndLeavesNothing() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-request-alt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "cydeck.request.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(directory: dir, defaults: defaults, ticks: false)
        defer { model.shutdown() }
        func live(_ calls: [ActivityStore.Call], replied: TimeInterval? = 0) throws -> ScreenSnapshot {
            try screen(calls, replied: replied, at: Date(), uptime: Proc.nowNs())
        }
        func asked(_ tool: String) -> ActivityStore.Call { .init(date: Date(), agent: "claude-code", tool: tool, peer: Self.peer.uuidString) }
        let host = PanelHost(id: "alt", model: model, theme: Theme(), confirm: { _, _ in })
        let source = CurrentValueSubject<ScreenSnapshot, Never>(try live([]))
        host.open(on: nil)
        host.crt.snapOpen()
        host.attachExposedContent(from: source.eraseToAnyPublisher())
        defer { host.close() }
        let view = try #require(host.swiftalHostView)
        try await waitUntil { host.handsReady }
        await view.engine.waitUntilIdle()
        let layers = try #require(view.engine.latestScene).spatialLayers.map(\.id)

        let first = asked("get_developer_storage")
        source.send(try live([first]))
        let shown = try #require(host.altPresence)
        #expect(shown.until.isFinite && host.requestTracker?.requests.active.first?.carried == true)
        await view.engine.waitUntilIdle()
        #expect(view.engine.latestScene?.spatialLayers.contains { $0.id == AltRequestView.comesID } == true)
        let passes = view.engine.layoutPassCount
        try await Task.sleep(for: .milliseconds(900))
        #expect(view.engine.layoutPassCount == passes, "nothing is laid out while she carries it")

        let second = asked("get_alerts")
        source.send(try live([second, first]))
        let longer = try #require(host.altPresence)
        #expect(longer.since == shown.since && longer.until > shown.until, "the same Alt stays for the second request")

        try await Task.sleep(for: .milliseconds(1700))
        source.send(try live([second, first]))
        #expect(host.altPresence == nil && host.requestTracker?.requests.active.isEmpty == true)
        await view.engine.waitUntilIdle()
        #expect(view.engine.latestScene?.spatialLayers.map(\.id) == layers)
        #expect(view.engine.latestScene?.primitives.contains { $0.effect?.kind == .jitterOutline && $0.effect?.duration != 60 } == false)
    }

    /// The whole way of the app: the server logs the call and writes its peer file, the model of the open panel finds
    /// both, and the panel brings Alt.
    @Test func aCallToTheRealServerReachesAlt() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-request-server-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "cydeck.request.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let (lines, input) = AsyncStream<String>.makeStream()
        let server = MCPServer(history: HistoryStore(directory: dir), activity: ActivityStore(directory: dir),
                               tracks: TrackManager(home: dir), name: "claude-code", write: { _ -> Bool in true })
        let served = Task {
            var next = lines.makeAsyncIterator()
            await server.run(readLine: { await next.next() })
        }
        input.yield(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"claude-code"}}}"#)
        input.yield(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)

        let model = AppModel(directory: dir, defaults: defaults,
                             lanes: .init(fast: { try! PanelFixtures.screen().sample! }, processes: { _ in .init() }), ticks: false)
        defer { model.shutdown() }
        let host = PanelHost(id: "live", model: model, theme: Theme(), confirm: { _, _ in })
        host.open(on: nil)
        host.crt.snapOpen()
        host.attachExposedContent()
        defer { host.close() }
        model.setExposed("live", exposed: true)
        try await waitUntil(seconds: 10) { host.handsReady && model.screen.sample != nil && !model.screen.agents.isEmpty }

        input.yield(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"get_stats_history","arguments":{}}}"#)
        try await waitUntil { host.altPresence != nil }
        let request = try #require(host.requestTracker?.requests.active.first)
        #expect(request.call.tool == "get_stats_history" && request.targets == [.overview] && request.carried)
        #expect(request.call.askedNS != nil)
        try await waitUntil { host.altPresence?.until.isFinite == true }
        input.finish()
        await served.value
    }

    @Test func theCanvasPreviewsPlayTheRealPanel() async throws {
        let counts: [(AgentRequestScene, Int)] = [(.one, 1), (.three, 3), (.sweep, MetricID.allCases.count), (.wait, 1), (.overload, 1), (.lowPower, 3), (.still, 1)]
        #expect(counts.map(\.0) == AgentRequestScene.allCases)
        for (scene, count) in counts {
            #expect(scene.calls.compactMap { AgentRequestTarget.targets(tool: $0.tool, detail: $0.detail) }.joined().count == count, "\(scene)")
        }
        let preview = AgentRequestPreview(.one)
        preview.loadViewIfNeeded()
        preview.viewDidAppear()
        defer { preview.viewWillDisappear() }
        let panel = try #require(preview.panel)
        try await waitUntil { panel.requestTracker?.requests.active.first?.answer != nil }
        #expect(panel.requestTracker?.requests.active.first?.targets == [.metric(.disk)])
        try await waitUntil { panel.requestTracker?.requests.active.isEmpty == true }
        #expect(panel.altPresence == nil)
    }

    @Test func anOpenPanelSeesACallBeforeTheNextRefresh() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-request-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "cydeck.request.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // No timer: only the watch of the open panel can find the call.
        let model = AppModel(directory: dir, defaults: defaults,
                             lanes: .init(fast: { try! PanelFixtures.screen().sample! }, processes: { _ in .init() },
                                          externalDevices: { .init(slots: []) }), ticks: false)
        defer { model.shutdown() }
        let store = ActivityStore(directory: dir)
        try await Task.sleep(for: .milliseconds(400))
        store.record(.init(agent: "codex", tool: "get_alerts"))
        try await Task.sleep(for: .milliseconds(700))
        #expect(model.screen.recentCalls.isEmpty, "a closed panel does not look")
        let host = PanelHost(id: "requests", model: model, theme: Theme(), confirm: { _, _ in })
        host.open(on: nil)
        host.crt.snapOpen()
        host.attachExposedContent()
        try await waitUntil { model.screen.recentCalls.count == 1 }
        store.record(.init(agent: "codex", tool: "get_system_stats"))
        try await waitUntil { model.screen.recentCalls.count == 2 }

        // Only a panel that plays requests looks more often than the refresh does.
        host.lowPower = true
        model.setCRTEffectEnabled(!model.crtEffectEnabled)
        #expect(model.activityWatch == nil, "Low Power shows only traces")
        host.lowPower = false
        model.setCRTEffectEnabled(!model.crtEffectEnabled)
        #expect(model.activityWatch != nil)
        model.setPanelAppearance(.dem)
        try await waitUntil { host.appearance == .dem }
        #expect(model.activityWatch != nil, "Deus Ex plays repeater inspection requests when animated")
        host.lowPower = true
        model.setCRTEffectEnabled(!model.crtEffectEnabled)
        #expect(model.activityWatch == nil, "Deus Ex stops watching activity in Low Power mode")
        host.lowPower = false
        model.setPanelAppearance(.cydeck)
        try await waitUntil { host.appearance == .cydeck && model.activityWatch != nil }

        // The device list goes with the panel. That is one more snapshot while it closes.
        try await waitUntil { model.screen.externalDevices != nil }
        host.close()
        #expect(model.screen.externalDevices == nil)
        #expect(model.activityWatch == nil)
        try await Task.sleep(for: .milliseconds(400))
        store.record(.init(agent: "codex", tool: "get_system_stats"))
        try await Task.sleep(for: .milliseconds(700))
        #expect(model.screen.recentCalls.count == 2)
    }

    /// A HUD that skips the layout for equal readings must still show the start and the end of a request.
    @Test func theHUDOnTheDeckShowsTheStartAndTheEndOfARequest() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-request-hud-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "cydeck.request.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(directory: dir, defaults: defaults, ticks: false)
        defer { model.shutdown() }
        let host = PanelHost(id: "hud", model: model, theme: Theme(), standalone: true, confirm: { _, _ in })
        defer { host.retireSurface() }
        let view = try #require(host.attachCompactSurface())
        var hud = try screen([])
        hud.overlayOptions.style = .xray
        let presentation = OverlayPresentation(screen: hud, agentActiveRecently: true, options: .init())
        func effects(_ requests: AgentRequests) async throws -> Int {
            host.setDeck(SwiftalDeckLayer(expansion: 0, hud: .init(presentation: presentation, theme: Theme(), requests: requests), corner: .bottomRight))
            await view.engine.waitUntilIdle()
            return try #require(view.engine.latestScene).primitives.count { $0.effect?.startTime == 10.25 }
        }
        #expect(try await effects(.init()) == 0)
        #expect(try await effects(requests([call("get_top_processes", "cpu 10")])) > 0)
        let passes = view.engine.layoutPassCount
        #expect(try await effects(requests([call("get_top_processes", "cpu 10")])) > 0)
        #expect(view.engine.layoutPassCount == passes, "the same request is laid out once")
        #expect(try await effects(.init()) == 0)
    }

    /// The new surface knows nothing of the old one, so Alt has to come in again.
    @Test func altComesBackWithAPanelThatOpensDuringAWait() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-request-reopen-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "cydeck.request.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(directory: dir, defaults: defaults, ticks: false)
        defer { model.shutdown() }
        let wait = ActivityStore.Call(date: Date(), agent: "claude-code", tool: "wait_for", detail: "cpu_idle", peer: Self.peer.uuidString)
        let source = CurrentValueSubject<ScreenSnapshot, Never>(try screen([wait], waiting: 45, at: Date(), uptime: Proc.nowNs()))
        let host = PanelHost(id: "reopen", model: model, theme: Theme(), confirm: { _, _ in })
        func open() {
            host.open(on: nil)
            host.crt.snapOpen()
            host.attachExposedContent(from: source.eraseToAnyPublisher())
        }
        open()
        defer { host.close() }
        try await waitUntil { host.handsReady }
        source.send(source.value)
        try await waitUntil { source.send(source.value); return host.altPresence?.until == .infinity }
        let first = try #require(host.altPresence).first
        host.close()
        #expect(host.altPresence == nil)
        open()
        source.send(source.value)
        try await waitUntil { source.send(source.value); return host.altPresence?.until == .infinity }
        #expect(try #require(host.altPresence).first > first, "she comes in on the new surface")

        var dem = source.value
        dem.panelAppearance = .dem
        model.setPanelAppearance(.dem)
        source.send(dem)
        try await waitUntil { source.send(dem); return host.appearance == .dem }
        #expect(host.altPresence == nil)
    }

    // MARK: Stills (`CYDECK_REQUEST_STILLS`)

    @Test func renderStillsWhenRequested() async throws {
        guard let path = ProcessInfo.processInfo.environment["CYDECK_REQUEST_STILLS"], !path.isEmpty else { return }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func save(_ image: CGImage, _ name: String) throws {
            let file = folder.appendingPathComponent(name + ".png") as CFURL
            let target = try #require(CGImageDestinationCreateWithURL(file, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(target, image, nil)
            #expect(CGImageDestinationFinalize(target))
        }
        let one = [call("get_developer_storage")]
        let three = [call("get_top_processes", "cpu 10"), call("get_developer_storage")]
        let sweep = [call("get_system_stats")]
        let traces = AgentRequests(traces: requests(three + [call("get_alerts")]).traces)
        for width: CGFloat in [320, 380] {
            func still(_ name: String, _ requests: AgentRequests, at time: Double = 0, stratum: PanelStratum = .system, blend: Float = 0,
                       options: DisplayOptions = .init()) async throws {
                let state = try panel(requests, width: width, stratum: stratum, blend: blend, options: options, language: .ko)
                try save(try await PanelFixtures.renderPanel(state, animationClock: time), "\(Int(width))-\(name)")
            }
            // Request at 10.00 s, answer at 10.60 s.
            for (scene, calls) in [("one", one), ("three", three), ("sweep", sweep)] {
                for (step, time) in [("1-arrival", 10.14), ("2-closing", 10.29), ("3-scan", 10.42), ("4-answer", 10.76), ("5-trace", 11.5)] {
                    try await still("\(scene)-\(step)", requests(calls), at: time)
                }
            }
            let held = requests([call("wait_for", "cpu_idle")], answer: nil, held: true)
            for (step, time) in [("1", 12.0), ("2", 12.6), ("3", 40.3)] { try await still("wait-\(step)", held, at: time) }
            try await still("places", requests([call("get_stats_history"), call("get_environment"), call("get_external_devices")]), at: 10.42)
            try await still("agents-tab", requests(sweep), at: 10.42, stratum: .agents)
            try await still("implants", requests(sweep), at: 10.42, blend: 1)
            try await still("lowpower", traces, options: .init(load: .stasis, lowPower: true))
            try await still("contrast", traces, options: .init(increaseContrast: true, load: .stasis))
        }
        var hud = try screen([])
        for style in [OverlayStyle.xray, .strip] {
            hud.overlayOptions.style = style
            let presentation = OverlayPresentation(screen: hud, agentActiveRecently: true, options: .init())
            for (scene, calls) in [("one", [call("get_top_processes", "cpu 10")]), ("sweep", sweep)] {
                let state = SwiftalOverlayState(presentation: presentation, theme: Theme(), requests: requests(calls))
                let image = try await SwiftalSnapshot.render(root: SwiftalOverlayHUDView(state: state), viewport: state.viewport,
                                                             clearColor: Ink.ground.rgba, animationClock: 10.42).image
                try save(image, "hud-\(style.rawValue)-\(scene)")
            }
        }
    }
}
