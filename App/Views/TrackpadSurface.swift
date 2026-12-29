import AppKit
import SwiftUI

/// Transparent layer over the round clickpad that turns trackpad input into remote input:
/// - two-finger scroll  → one directional step per `stepDistance` of finger travel (momentum ignored)
/// - one-finger tap     → Select (works with or without "Tap to click")
/// - two-finger swipe right starting at the trackpad's left edge → Back
/// - physical click     → the zone under the pointer (edges = arrows, middle = Select), hold supported
struct TrackpadSurface: NSViewRepresentable {
    var centerRadius: CGFloat
    var stepDistance: CGFloat
    var onDown: (HIDCommand) -> Void
    var onUp: (HIDCommand) -> Void
    var onTap: (HIDCommand) -> Void

    func makeNSView(context: Context) -> SurfaceView {
        let view = SurfaceView()
        view.allowedTouchTypes = [.indirect]
        view.wantsRestingTouches = false
        return view
    }

    func updateNSView(_ view: SurfaceView, context: Context) {
        view.centerRadius = centerRadius
        view.stepDistance = stepDistance
        view.onDown = onDown
        view.onUp = onUp
        view.onTap = onTap
    }

    final class SurfaceView: NSView {
        var centerRadius: CGFloat = 39
        var onDown: (HIDCommand) -> Void = { _ in }
        var onUp: (HIDCommand) -> Void = { _ in }
        var onTap: (HIDCommand) -> Void = { _ in }

        // Scroll → steps
        var stepDistance = SwipeSensitivity.medium.stepDistance
        private var accumulated = CGPoint.zero

        // Touch tracking
        private var touchStart: [NSObject: NSPoint] = [:]  // keyed by touch identity (compared with isEqual)
        private var touchStartTime = Date.distantPast
        private var maxFingers = 0
        private var tapMoved = false
        private var clickedDuringTouch = false
        private var edgeSwipe: (startX: CGFloat, fired: Bool)?
        private var pendingTap: DispatchWorkItem?

        // Physical click
        private var clickCommand: HIDCommand?

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { false }  // keep keyboard focus on the remote
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        // MARK: Scroll

        override func scrollWheel(with event: NSEvent) {
            // Ignore inertial scrolling so one flick doesn't race through a whole menu.
            guard event.momentumPhase.isEmpty else { return }
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) { accumulated = .zero }
            if edgeSwipe != nil { return }  // this gesture is a Back swipe

            // Convert to the direction the fingers moved (screen coords, y down).
            let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
            accumulated.x += event.scrollingDeltaX * sign * scale
            accumulated.y += event.scrollingDeltaY * sign * scale

            while max(abs(accumulated.x), abs(accumulated.y)) >= stepDistance {
                if abs(accumulated.x) > abs(accumulated.y) {
                    onTap(accumulated.x > 0 ? .right : .left)
                    accumulated.x -= stepDistance * (accumulated.x > 0 ? 1 : -1)
                    accumulated.y = 0
                } else {
                    onTap(accumulated.y > 0 ? .down : .up)
                    accumulated.y -= stepDistance * (accumulated.y > 0 ? 1 : -1)
                    accumulated.x = 0
                }
            }
        }

        // MARK: Touches (taps and edge swipe)

        private func key(_ touch: NSTouch) -> NSObject {
            touch.identity as! NSObject
        }

        private func activeTouches(_ event: NSEvent) -> Set<NSTouch> {
            event.touches(matching: .touching, in: self)
        }

        /// 0 is the trackpad's left edge, 1 its right.
        private func averageX(_ touches: Set<NSTouch>) -> CGFloat {
            touches.map(\.normalizedPosition.x).reduce(0, +) / CGFloat(touches.count)
        }

        override func touchesBegan(with event: NSEvent) {
            let touches = activeTouches(event)
            if touchStart.isEmpty {
                touchStartTime = Date()
                maxFingers = 0
                tapMoved = false
                clickedDuringTouch = false
                edgeSwipe = nil
            }
            for t in touches where touchStart[key(t)] == nil {
                touchStart[key(t)] = t.normalizedPosition
            }
            maxFingers = max(maxFingers, touches.count)
            if touches.count == 2, edgeSwipe == nil {
                let x = averageX(touches)
                if x < 0.2 { edgeSwipe = (x, false) }
            }
        }

        override func touchesMoved(with event: NSEvent) {
            let touches = activeTouches(event)
            for t in touches {
                if let start = touchStart[key(t)],
                   hypot(t.normalizedPosition.x - start.x, t.normalizedPosition.y - start.y) > 0.03 {
                    tapMoved = true
                }
            }
            if var swipe = edgeSwipe, !swipe.fired, touches.count >= 2 {
                if averageX(touches) - swipe.startX > 0.2 {
                    swipe.fired = true
                    edgeSwipe = swipe
                    onTap(.menu)
                }
            }
        }

        override func touchesEnded(with event: NSEvent) { touchesFinished(event) }
        override func touchesCancelled(with event: NSEvent) { touchesFinished(event, cancelled: true) }

        private func touchesFinished(_ event: NSEvent, cancelled: Bool = false) {
            let remaining = activeTouches(event)
            touchStart = touchStart.filter { id, _ in remaining.contains { key($0) == id } }
            guard remaining.isEmpty else { return }
            touchStart.removeAll()

            let isTap = !cancelled && maxFingers == 1 && !tapMoved && !clickedDuringTouch
                && Date().timeIntervalSince(touchStartTime) < 0.3
            if isTap {
                // If "Tap to click" is on, a mouseDown follows and takes over; otherwise fire after a beat.
                let work = DispatchWorkItem { [weak self] in
                    self?.pendingTap = nil
                    self?.onTap(.select)
                }
                pendingTap = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
            }
            DispatchQueue.main.async { [weak self] in self?.edgeSwipe = nil }
        }

        // MARK: Clicks

        private func zone(at point: NSPoint) -> HIDCommand? {
            let dx = point.x - bounds.midX
            let dy = point.y - bounds.midY
            let r = hypot(dx, dy)
            if r <= centerRadius { return .select }
            if r > min(bounds.width, bounds.height) / 2 { return nil }
            if abs(dx) > abs(dy) { return dx > 0 ? .right : .left }
            return dy > 0 ? .down : .up
        }

        override func mouseDown(with event: NSEvent) {
            if let pendingTap {
                // A "Tap to click" tap: always Select, wherever it landed.
                pendingTap.cancel()
                self.pendingTap = nil
                clickCommand = .select
            } else {
                if !touchStart.isEmpty { clickedDuringTouch = true }
                clickCommand = zone(at: convert(event.locationInWindow, from: nil))
            }
            if let clickCommand { onDown(clickCommand) }
        }

        override func mouseUp(with event: NSEvent) {
            if let clickCommand { onUp(clickCommand) }
            clickCommand = nil
        }
    }
}
