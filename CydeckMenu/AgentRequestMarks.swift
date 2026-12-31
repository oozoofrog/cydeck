import Foundation
import Swiftal

/// Where CYDECK shows a request.
enum AgentRequestPlace: Hashable, Sendable {
    case slot(MetricID)
    case gauge
    /// The whole anatomy stage: one sweep in place of many aims.
    case stage
    case mode(AnatomyMode)
    case tab(PanelStratum)
    case badge

    var isOnStage: Bool {
        switch self {
        case .slot, .gauge, .stage: true
        case .mode, .tab, .badge: false
        }
    }
}

struct AgentRequestAim: Hashable, Sendable {
    var place: AgentRequestPlace
    var start: Double
    var answer: Double?
    /// The signal goes through Alt's hands.
    var carried = false

    var scan: Double { start + AgentRequest.arrival(carried) }
    /// When the signal comes to her hands, and when the answer does.
    var taken: Double { start + AgentRequest.hop }
    var returned: Double? { answer.map { $0 + AgentRequest.give } }
    /// When she passes the answer on to the `AGT` tab.
    var passed: Double? { returned.map { $0 + AgentRequest.hold } }

    /// The way from the `AGT` tab to her hands, or straight to the instrument.
    var toHands: AgentRequestLeg {
        .init(start: start, time: carried ? 0.17 : 0.2, back: carried ? passed : answer, backTime: 0.17)
    }
    /// The way from her hands to the instrument.
    var toPlace: AgentRequestLeg { .init(start: taken + AgentRequest.hold, time: 0.14, back: answer, backTime: 0.14) }
}

/// One stretch of the way and how long the head of the signal needs for it. The request passes at `start`, the answer
/// at `back`.
struct AgentRequestLeg: Hashable, Sendable {
    var start, time: Double
    var back: Double?
    var backTime: Double
}

struct AgentRequestMarks: Equatable, Sendable {
    static let limit = 3
    private(set) var aims: [AgentRequestAim] = []
    /// When the trace of each place lights up. 0 for one that is there already.
    private(set) var traces: [AgentRequestPlace: Double] = [:]

    /// `stage` is true while the anatomy stage is on screen, `alt` while she can carry a signal.
    init(_ requests: AgentRequests, stage: Bool, alt: Bool = false, place: (AgentRequestTarget) -> AgentRequestPlace) {
        for target in requests.traces.keys { traces[place(target)] = 0 }
        var waits: Set<AgentRequestPlace> = []
        for request in requests.active {
            var places: [AgentRequestPlace] = []
            for target in request.targets where !places.contains(place(target)) { places.append(place(target)) }
            // The `AGT` tab is where a request comes from, so there is nothing to carry.
            func aim(_ place: AgentRequestPlace) -> AgentRequestAim {
                .init(place: place, start: request.start, answer: request.answer, carried: alt && request.carried && place != .tab(.agents))
            }
            for place in places where traces[place] == 0 { traces[place] = aim(place).scan }
            if stage, places.count > Self.limit { places = [.stage] }
            if request.held { waits.formUnion(places) }
            for place in places { Self.join(aim(place), to: &aims) }
        }
        // More than three signals are one sweep of the stage. A wait keeps its own instrument, and a tab its own mark.
        let passing = aims.filter { !waits.contains($0.place) }
        if passing.count > Self.limit {
            var sweep: [AgentRequestAim] = []
            for var aim in passing where aim.place.isOnStage {
                aims.removeAll { $0.place == aim.place }
                aim.place = .stage
                Self.join(aim, to: &sweep)
            }
            aims = sweep + aims
        }
        for aim in aims where traces[aim.place] != nil { traces[aim.place] = aim.scan }
    }

    /// `list` has the newer aims. Requests for one place that overlap are one aim from the first signal to the last
    /// answer. An older one that is already on its way back gives the place to the newer.
    private static func join(_ older: AgentRequestAim, to list: inout [AgentRequestAim]) {
        guard let same = list.firstIndex(where: { $0.place == older.place }) else { return list.append(older) }
        guard list[same].start < older.answer ?? .infinity else { return }
        if older.start < list[same].start { (list[same].start, list[same].carried) = (older.start, older.carried) }
        list[same].answer = list[same].answer.flatMap { last in older.answer.map { max(last, $0) } }
    }

    /// One aim for each signal between the `AGT` tab and the stage. Aims of one request share it, and Alt takes every
    /// signal that she carries there.
    var stageAims: [AgentRequestAim] {
        aims.reduce(into: []) { list, aim in
            guard aim.place.isOnStage || aim.carried else { return }
            var way = aim
            way.place = .stage
            if !list.contains(way) { list.append(way) }
        }
    }

    /// How long Alt needs to appear, and to go.
    static let fade = 0.2
    /// When she appears, and when she starts to go. Requests that follow each other closely are one appearance. `until`
    /// is infinite while she waits for an answer.
    var presence: (since: Double, until: Double)? {
        stageAims.filter(\.carried).sorted { $0.start < $1.start }.reduce(nil) { shown, aim in
            let until = aim.passed ?? .infinity
            guard let shown else { return (aim.start, until) }
            if aim.start <= shown.until { return (shown.since, max(shown.until, until)) }
            // She is still going: she comes back from the light that she has left.
            return (aim.start - max(0, Self.fade - (aim.start - shown.until)), until)
        }
    }
}

/// Who holds the signal between the agent and the instruments.
enum AltCarrier { case none, hands, ghost }

extension SwiftalPanelState {
    /// She carries a request only where she can be seen and nothing else needs her.
    var altCarrier: AltCarrier {
        let options = theme.options
        guard handsReady, !isHistoryScreen, !hideSharedElements, !isUpdateVisualActive,
              data.screen.iceShield != .seal, !options.still, !options.lowPower, !options.increaseContrast, !options.reduceTransparency,
              // The cutaway is on screen and at rest, and leaves the room below it for her hands.
              stratum == .system, data.screen.sample != nil, transitions.stratumReveal >= 1, implantBlend == 0,
              AltRequestView.fits(AnatomyStageGeometry(layout: anatomyLayout, width: contentWidth)) else { return .none }
        switch altGhostBudget.mode {
        case .none: return .hands
        case .deepBleed, .breach: return .ghost
        // The overload shows or removes her for a moment.
        case .subliminalFlicker, .dissolving: return .none
        }
    }

    var requestMarks: AgentRequestMarks {
        let stage = stratum == .system && data.screen.sample != nil
        // The Low Power panel has the cards but no mode buttons.
        let flat = theme.options.lowPower, implants = !flat && implantBlend >= 0.5
        return AgentRequestMarks(requests, stage: stage, alt: requests.active.contains(where: \.carried) && altCarrier != .none) { target in
            switch target {
            case .processes: .tab(.processes)
            case .agents: .tab(.agents)
            case .alerts: .tab(.system)
            case .hardware: .badge
            case .metric(let id): stage ? (implants ? .mode(.internal) : .slot(id)) : .tab(.system)
            case .overview: stage ? .gauge : .tab(.system)
            case .implants: stage && !flat ? .mode(.implants) : .tab(.system)
            }
        }
    }

    /// What a focused instrument says about its last request. It is a help text, so nothing is announced for each call.
    func tabRequestHelp(_ stratum: PanelStratum) -> String? {
        switch stratum {
        case .system: requestHelp(.alerts)
        case .processes: requestHelp(.processes)
        case .agents: requestHelp(.agents)
        }
    }

    func requestHelp(_ targets: AgentRequestTarget...) -> String? {
        guard let call = targets.compactMap({ requests.traces[$0] }).max(by: { $0.date < $1.date }) else { return nil }
        return L10n.text("collab.lastRequest", call.agent + " · " + PanelView.toolLabel(call))
    }
}

/// The drawing of one request. Every part has a start and an end on the GPU clock, so the scene is built at the start,
/// at the answer and at the end, and the request needs no layout or timer in between.
enum CydeckRequest {
    static let ink = Ink.cyan.rgba
    static let answerInk = Ink.green.rgba
    /// How long one spot of a route stays lit.
    private static let spot = 0.09
    /// Longer than the longest `wait_for` (55 s). The scene of the answer replaces an open aim.
    private static let open = 64.0
    /// `.jitterOutline` moves its outline by a hash of the seed. This seed moves it by less than 0.01 pt.
    private static let seed: UInt32 = 10_372

    /// A filled box that is lit for `duration` and draws nothing before and after.
    static func lit(_ out: inout PrimitiveEmitter, _ box: Rect2D, _ color: ColorRGBA, from start: Double, for duration: Double,
                    glow: Float = 0) {
        let stroke = 0.6 * min(box.width, box.height)
        out.effect(GPUEffectDescriptor(kind: .jitterOutline, parameters: SIMD4(0, stroke, 0, 0), speed: 0.001, seed: seed,
                                       startTime: start, duration: Float(duration), glow: glow),
                   in: box.expanded(-stroke / 2), color: color)
    }

    /// The signal along `route`: cyan on its way in, green on its way back. `span` is the part of the whole way that
    /// this canvas draws.
    static func signal(_ out: inout PrimitiveEmitter, _ route: [SIMD2<Float>], _ leg: AgentRequestLeg,
                       _ span: ClosedRange<Double> = 0...1) {
        let legs = zip(route, route.dropFirst()).map { a, b in (a, b, ((b - a) * (b - a)).sum().squareRoot()) }
        let total = legs.reduce(0) { $0 + $1.2 }
        guard total > 1 else { return }
        var passed: Float = 0
        for (a, b, length) in legs {
            let count = max(1, Int((length / 6).rounded())), step = (b - a) / Float(count)
            for index in 0..<count {
                let from = a + step * Float(index), to = from + step, mid = (from + to) / 2
                let straight = abs(step.x) < 0.5 || abs(step.y) < 0.5
                let low = straight ? pointwiseMin(from, to) - 0.9 : mid - 1.3
                let high = straight ? pointwiseMax(from, to) + 0.9 : mid + 1.3
                let box = Rect2D(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y)
                let part = Double((passed + length * (Float(index) + 0.5) / Float(count)) / total)
                let at = span.lowerBound + part * (span.upperBound - span.lowerBound)
                pulse(&out, box, ink, at: leg.start + at * leg.time)
                if let back = leg.back { pulse(&out, box, answerInk, at: back + (1 - at) * leg.backTime) }
            }
            passed += length
        }
    }

    /// One spot of the signal: a bright head and a longer faint tail.
    private static func pulse(_ out: inout PrimitiveEmitter, _ box: Rect2D, _ color: ColorRGBA, at time: Double) {
        lit(&out, box, color, from: time, for: spot / 2, glow: 3)
        lit(&out, box, color.opacity(0.4), from: time + spot / 2, for: 1.5 * spot)
    }

    /// Corner brackets that close on `box` and hold until the answer leaves, and one thin line that passes over it.
    /// With `hands` the line starts there and opens to both sides, and the answer closes it again.
    static func aim(_ out: inout PrimitiveEmitter, _ box: Rect2D, _ aim: AgentRequestAim, outset: Float = 2, hands: Float? = nil) {
        let closing = 0.03
        for (step, extra) in [Float(5), 3, 1.4].enumerated() {
            brackets(&out, box.expanded(outset + extra), ink.opacity(0.7), from: aim.scan + Double(step) * closing, for: closing)
        }
        let closed = aim.scan + 3 * closing
        let rest = box.expanded(outset)
        brackets(&out, rest, ink, from: closed, for: (aim.answer ?? closed + open) - closed)
        if let answer = aim.answer { brackets(&out, rest, answerInk, from: answer, for: 0.14) }
        if let hands, aim.carried {
            sweep(&out, box, hands, ink, from: aim.toPlace.start, to: aim.scan + AgentRequest.scan)
            if let answer = aim.answer { sweep(&out, box, hands, answerInk, from: answer + AgentRequest.give, to: answer) }
        } else {
            line(&out, box, from: aim.scan, period: AgentRequest.scan, passes: 1)
        }
        if aim.answer == nil { line(&out, box, from: aim.scan + 1.2, period: 1.6, passes: Int(open / 1.6)) }
    }

    /// Thin upright lines that leave `x` for both edges of `box`. They come back when `from` is later than `to`.
    private static func sweep(_ out: inout PrimitiveEmitter, _ box: Rect2D, _ x: Float, _ color: ColorRGBA, from: Double, to: Double) {
        let far = max(x - box.x, box.maxX - x), step: Float = 4, count = Int(far / step)
        for index in 0...count {
            let part = Double(index) / Double(count), time = from + part * (to - from), stay = abs(to - from) / Double(count)
            for side: Float in index == 0 ? [1] : [-1, 1] {
                let at = x + side * Float(index) * step
                guard at > box.x, at < box.maxX - 1 else { continue }
                lit(&out, Rect2D(x: at, y: box.y, width: 1.2, height: box.height), color.opacity(0.85), from: time, for: stay * 1.2)
                lit(&out, Rect2D(x: at, y: box.y, width: 1, height: box.height), color.opacity(0.12), from: time + stay, for: 0.06)
            }
        }
    }

    /// The signal in Alt's hands: a small light between the palms, and what it lights up on her hands and arms.
    static func hands(_ out: inout PrimitiveEmitter, _ hands: AltHands, _ aims: [AgentRequestAim]) {
        guard let taken = aims.map(\.taken).min() else { return }
        let back = aims.map { $0.returned ?? $0.taken + open }.max() ?? taken
        let answers = Set(aims.compactMap(\.returned)).sorted()
        for place in hands.places {
            let point = hands.point(place.point), way = place.point - hands.palms
            let box = Rect2D(x: point.x - 0.55, y: point.y - 0.55, width: 1.1, height: 1.1)
            // The light needs a moment to reach the arms.
            let late = 0.003 * Double((way * way).sum().squareRoot())
            lit(&out, box, ink.opacity(place.light), from: taken + late, for: back - taken)
            for answer in answers { lit(&out, box, answerInk.opacity(place.light), from: answer + late, for: AgentRequest.hold + 0.08) }
        }
        light(&out, hands.light, ink, from: taken, for: back - taken)
        for answer in answers { light(&out, hands.light, answerInk, from: answer, for: AgentRequest.hold) }
    }

    static func light(_ out: inout PrimitiveEmitter, _ at: SIMD2<Float>, _ color: ColorRGBA, from: Double, for duration: Double, size: Float = 1) {
        for (width, height, alpha) in [(Float(5.6), Float(5.6), Float(0.22)), (9, 1, 0.6), (1, 9, 0.6), (3.6, 3.6, 1)] {
            lit(&out, Rect2D(x: at.x - width * size / 2, y: at.y - height * size / 2, width: width * size, height: height * size),
                color.opacity(alpha), from: from, for: duration, glow: alpha == 1 ? 8 * size : 0)
        }
        lit(&out, Rect2D(x: at.x - 0.9 * size, y: at.y - 0.9 * size, width: 1.8 * size, height: 1.8 * size), .white, from: from, for: duration)
    }

    private static func brackets(_ out: inout PrimitiveEmitter, _ box: Rect2D, _ color: ColorRGBA, from start: Double, for duration: Double) {
        let arm = min(10, 0.34 * min(box.width, box.height)), width: Float = 1.6
        for right in [false, true] {
            for bottom in [false, true] {
                let x = right ? box.maxX - arm : box.x, y = bottom ? box.maxY - arm : box.y
                lit(&out, Rect2D(x: x, y: bottom ? box.maxY - width : box.y, width: arm, height: width), color, from: start, for: duration)
                lit(&out, Rect2D(x: right ? box.maxX - width : box.x, y: y, width: width, height: arm), color, from: start, for: duration)
            }
        }
    }

    /// `.scanline` rests at the leading edge before it starts and after it ends, so both edges lie outside the clip.
    private static func line(_ out: inout PrimitiveEmitter, _ box: Rect2D, from start: Double, period: Double, passes: Int) {
        let margin: Float = 12
        out.translated(by: .zero, clip: box) {
            $0.effect(GPUEffectDescriptor(kind: .scanline, parameters: SIMD4(0, 0.7, 0, 0), speed: Float(1 / period),
                                          startTime: start, duration: Float(period * Double(passes))),
                      in: Rect2D(x: box.x - margin, y: box.y, width: box.width + 2 * margin, height: box.height),
                      color: ink.opacity(0.85))
        }
    }

    /// The trace of a request on the top trailing corner. It stays for a minute.
    static func trace(_ out: inout PrimitiveEmitter, _ box: Rect2D, litAt time: Double, outset: Float = 1.5) {
        let r = box.expanded(outset), arm: Float = 8, width: Float = 2
        for part in [Rect2D(x: r.maxX - arm, y: r.y, width: arm, height: width),
                     Rect2D(x: r.maxX - width, y: r.y + width, width: width, height: arm - width)] {
            if time > 0 { lit(&out, part, ink, from: time, for: AgentRequestTracker.traceAge) }
            else { out.roundedRect(part, fill: ink) }
        }
    }
}
