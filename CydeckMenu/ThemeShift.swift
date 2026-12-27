import AppKit
import CydeckCore
import Swiftal

/// A change from one theme to the other on an open panel. The old screen leaves to one hot point on the shaft of the
/// DEM machine. The window takes its new size while only that point shows, and the new screen comes out of the point.
/// CYDECK is a tube that goes dark and lights up. DEM is a machine that folds and rises (`HistoryAssembly`).
struct ThemeShift: Equatable, Sendable {
    enum Phase: Sendable { case leaving, entering }

    var phase: Phase
    /// Start of the phase as if it had run from its very beginning, and the time of its last frame.
    var start: Double
    var end: Double
    /// How far the point lies below its usual place in the window, because the edge of the display moved the window.
    var drop: CGFloat = 0

    /// The longest wait for the first picture of the new screen.
    static let patience = 2.0

    /// The new screen is not ready yet. Only the point shows.
    var isWaiting: Bool { phase == .entering && end == .infinity }

    /// How far the tube is lit (`0...1`) in the clock of `CRTTransition`.
    func light(at now: Double) -> Double {
        let p = min(1, max(0, (now - start) / (phase == .leaving ? Tube.off : Tube.on)))
        return phase == .leaving ? 1 - p : p
    }

    /// The CYDECK half. The power transition of Swiftal always closes on the center of the view, so Core Animation
    /// carries the picture from there to the shaft with the same curve. Neither needs a layout pass or a timer.
    enum Tube {
        static let off = 0.34, on = 0.40
        /// Metal shows a picture a few frames after its time, and Core Animation at once. The dark tube waits this long,
        /// so that its last light has left the screen before the window and the slide change.
        static let latency = 0.05
        /// The slide runs between these two values of `light`. The picture itself opens from 0.3 to 0.8 (`expand` in the
        /// shader). The slide closes later than that, because a slide that is ahead cuts off the top of the picture.
        static let sliding = 0.15...0.65
        static let slideKey = "cydeck.themeSlide"

        static func transition(_ shift: ThemeShift) -> CRTTransition {
            let leaving = shift.phase == .leaving
            return CRTTransition(kind: leaving ? .powerOff : .powerOn,
                                 timeline: GPUTimeline(startTime: shift.start, duration: Float(leaving ? off : on)))
        }

        /// Carries the center of the picture up by `rise` points while it closes, and back while it opens.
        @MainActor static func slide(_ shift: ThemeShift, rise: CGFloat, on view: NSView, at now: Double) {
            guard let layer = view.layer else { return }
            let up = view.superview?.isFlipped == true ? -rise : rise, leaving = shift.phase == .leaving
            let length = leaving ? off : on, first = leaving ? 1 - sliding.upperBound : sliding.lowerBound
            let animation = CABasicAnimation(keyPath: "transform.translation.y")
            animation.fromValue = leaving ? 0 : up
            animation.toValue = leaving ? up : 0
            animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + shift.start - now + first * length
            animation.duration = (sliding.upperBound - sliding.lowerBound) * length
            // Exactly `smoothstep`, the curve of the shader.
            animation.timingFunction = CAMediaTimingFunction(controlPoints: 1 / 3, 0, 2 / 3, 1)
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: slideKey)
        }

        @MainActor static func stop(on host: SwiftalHostView) {
            host.stopCRTTransition()
            host.metalView.layer?.removeAnimation(forKey: slideKey)
        }
    }

    /// The point between the two screens. The pictures of the old and the new screen cannot change places in the same
    /// frame as the window, so for that moment this layer shows the point that both of them end and start with.
    @MainActor enum HotPoint {
        static let name = "cydeck.themePoint"
        static let fading = 0.05
        /// The new screen shows its own point by then.
        static let handover = 0.07
        private static let radius: CGFloat = 24

        static func layer(on host: NSView) -> CALayer? { host.layer?.sublayers?.first { $0.name == name } }

        /// `shaft` is the distance from the top of the window.
        static func place(on host: NSView, shaft: CGFloat) {
            layer(on: host)?.position = CGPoint(x: host.bounds.midX, y: host.isFlipped ? shaft : host.bounds.height - shaft)
        }

        static func show(on host: NSView, shaft: CGFloat, after delay: Double) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            if layer(on: host) == nil {
                let point = CAGradientLayer()
                (point.name, point.type, point.zPosition, point.opacity) = (name, .radial, 1, 0)
                point.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
                (point.startPoint, point.endPoint) = (CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1))
                let ivory = HistoryFoundry.ivory, cool = RGB(hex: 0x35F6FF).rgba, warm = RGB(hex: 0xFFA83E).rgba
                point.colors = [ivory, ivory, cool.opacity(0.35), warm.opacity(0.2), warm.opacity(0)].map {
                    CGColor(srgbRed: CGFloat($0.r), green: CGFloat($0.g), blue: CGFloat($0.b), alpha: CGFloat($0.a))
                }
                point.locations = [0, 0.1, 0.17, 0.42, 1]
                host.layer?.addSublayer(point)
            }
            place(on: host, shaft: shaft)
            fade(on: host, to: 1, after: delay)
        }

        static func fade(on host: NSView, to opacity: Float, after delay: Double) {
            guard let point = layer(on: host) else { return }
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = point.presentation()?.opacity ?? point.opacity
            animation.toValue = opacity
            animation.beginTime = point.convertTime(CACurrentMediaTime(), from: nil) + max(0, delay)
            animation.duration = fading
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            point.add(animation, forKey: "opacity")
        }

        static func remove(from host: NSView) { layer(on: host)?.removeFromSuperlayer() }
    }
}
