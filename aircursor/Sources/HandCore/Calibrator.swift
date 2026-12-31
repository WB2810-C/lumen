import Foundation

/// Learns pinch distance and comfortable range from a few seconds of movement.
public struct Calibrator {
    public enum Step: Equatable, Sendable { case openHand, pinch, range, done }

    public private(set) var step = Step.openHand
    public private(set) var progress = 0.0
    public private(set) var tooFar = false

    private var time: Double?
    private var openGaps: [Double] = []
    private var open = 0.0
    private var lowest = Double.infinity
    private var pinches: [Double] = []
    private var elapsed = 0.0
    private var origin: Vec?
    private var minX = 0.0, maxX = 0.0
    private var sizes: [Double] = []

    public init() {}

    public mutating func process(_ hand: Hand?, at now: Double) {
        let dt = min(now - (time ?? now), 0.1)
        time = now
        guard let hand, let size = hand.size else { return }
        tooFar = size < 0.12
        guard !tooFar else { return }
        switch step {
        case .openHand:
            guard hand.pose == .palm, let gap = hand.pinch(.index, size: size) else { return }
            openGaps.append(gap)
            sizes.append(size)
            elapsed += dt
            progress = elapsed / 2
            if progress >= 1 { open = median(openGaps); next(.pinch) }
        case .pinch:
            guard let gap = hand.pinch(.index, size: size) else { return }
            if gap < open * 0.5 { lowest = min(lowest, gap) }
            if gap > open * 0.65, lowest < .infinity {
                pinches.append(lowest)
                lowest = .infinity
                progress = Double(pinches.count) / 3
                if pinches.count == 3 { next(.range) }
            }
        case .range:
            guard hand.pose == .point, let p = hand.points[.indexMCP] else { return }
            if origin == nil { origin = p }
            let x = (p.x - origin!.x) / median(sizes)
            minX = min(minX, x)
            maxX = max(maxX, x)
            elapsed += dt
            progress = elapsed / 6
            if progress >= 1 { next(.done) }
        case .done: break
        }
    }

    private mutating func next(_ s: Step) { step = s; elapsed = 0; progress = s == .done ? 1 : 0 }

    private func median(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }

    /// The new settings, with everything calibration does not cover left alone.
    public func result(applyingTo config: EngineConfig, screenWidth: Double) -> EngineConfig? {
        guard step == .done else { return nil }
        var c = config
        let closed = median(pinches)
        c.pinchClose = min(max(closed + 0.25 * (open - closed), 0.15), 0.4)
        // One comfortable sweep at normal speed should cross the main display.
        c.sensitivity = min(max(screenWidth / (max(maxX - minX, 0.3) * 800), 0.4), 3)
        return c
    }
}
