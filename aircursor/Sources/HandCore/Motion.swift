import Foundation

/// One Euro filter: calm when the hand is slow, quick when it is fast.
public struct OneEuro {
    public var minCutoff: Double
    public var beta: Double
    private var value: Vec?
    public private(set) var velocity = Vec.zero

    public init(minCutoff: Double = 1.5, beta: Double = 3) {
        self.minCutoff = minCutoff
        self.beta = beta
    }

    public mutating func reset() { value = nil; velocity = .zero }

    public mutating func filter(_ new: Vec, dt: Double) -> Vec {
        guard let old = value, dt > 0 else { value = new; return new }
        func alpha(_ cutoff: Double) -> Double { let r = 2 * Double.pi * cutoff * dt; return r / (r + 1) }
        let raw = (new - old) * (1 / dt)
        velocity = velocity + (raw - velocity) * alpha(3)
        let out = old + (new - old) * alpha(minCutoff + beta * velocity.length)
        value = out
        return out
    }
}

/// Turns knuckle positions into relative movement measured in hand sizes,
/// so the distance to the camera makes no difference.
public struct HandMotion {
    /// Tremor smaller than this does not move the cursor at all.
    static let slack = 0.012
    static let maxJump = 0.8
    static let maxGap = 0.15

    private var filter = OneEuro()
    private var size: Double?
    private var last: (raw: Vec, time: Double)?
    private var travelled = Vec.zero
    private var output = Vec.zero

    public init() {}
    public var speed: Double { filter.velocity.length }

    public mutating func reset() { self = HandMotion() }

    public mutating func update(knuckle: Vec, size newSize: Double, at time: Double) -> Vec {
        guard let prev = last, let oldSize = size, time > prev.time, time - prev.time < Self.maxGap else {
            reset()
            size = newSize
            last = (knuckle, time)
            _ = filter.filter(travelled, dt: 0)
            return .zero
        }
        let dt = time - prev.time
        let s = oldSize + (newSize - oldSize) * (1 - exp(-dt / 0.3))
        let step = (knuckle - prev.raw) * (1 / s)
        // The tracker jumped to something else: start again from there.
        guard step.length < Self.maxJump else {
            reset()
            size = newSize
            last = (knuckle, time)
            _ = filter.filter(travelled, dt: 0)
            return .zero
        }
        size = s
        last = (knuckle, time)
        travelled = travelled + step
        let gap = filter.filter(travelled, dt: dt) - output
        guard gap.length > Self.slack else { return .zero }
        let delta = gap * ((gap.length - Self.slack) / gap.length)
        output = output + delta
        return delta
    }

    /// Screen points per hand size, rising with speed.
    public static func gain(speed: Double) -> Double {
        let t = min(max((speed - 0.3) / 2.7, 0), 1)
        return 220 + 1280 * t * t * (3 - 2 * t)
    }
}

public struct Rect: Equatable, Sendable {
    public var x, y, width, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    func nearest(to p: Vec) -> Vec {
        Vec(min(max(p.x, x), x + width - 1), min(max(p.y, y), y + height - 1))
    }
}

/// Keeps the cursor on a real display, also with several displays of different sizes.
public func clamp(_ p: Vec, to displays: [Rect]) -> Vec {
    displays.map { $0.nearest(to: p) }.min { ($0 - p).length < ($1 - p).length } ?? p
}

/// Rolling timing numbers for the diagnostics page.
public struct Timings {
    private var values: [Double] = []
    private var next = 0
    private let capacity: Int
    public init(capacity: Int = 600) { self.capacity = capacity }
    public var count: Int { values.count }
    public mutating func add(_ v: Double) {
        if values.count < capacity { values.append(v) } else { values[next] = v }
        next = (next + 1) % capacity
    }
    /// Nearest-rank percentile, p in 0...1.
    public func percentile(_ p: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let rank = Int((p * Double(values.count)).rounded(.up))
        return values.sorted()[min(max(rank, 1), values.count) - 1]
    }
}
