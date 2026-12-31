import Foundation

public struct EngineConfig: Codable, Equatable, Sendable {
    public var sensitivity = 1.0
    /// Thumb to fingertip distance, in hand sizes, that counts as a pinch.
    public var pinchClose = 0.25
    public var scrollSpeed = 1.0
    public var invertScroll = false
    public var pinchOpen: Double { pinchClose + 0.12 }
    public init() {}
}

public enum Action: Equatable, Sendable {
    /// Relative cursor movement in screen points.
    case move(Vec)
    case click(count: Int)
    case rightClick
    case dragBegin
    case dragEnd
    /// Positive moves the content down.
    case scroll(Double)
}

public enum Mode: String, Sendable {
    case waiting, ready, moving, pinching, dragging, rightClick, scrolling, paused
}

/// Turns hands into mouse actions. Only one gesture is active at a time.
///
/// A click is sent when the pinch opens again, not when it closes. That way a hand that
/// was only on its way to a fist, or that vanishes halfway, never clicks.
public struct GestureEngine {
    static let palmHold = 0.5
    static let dragHold = 0.3
    static let dragDistance = 0.15
    static let rightHold = 0.25
    static let minPinch = 0.03
    static let lostGrace = 0.12
    static let standbyAfter = 1.0
    static let poseDwell = 0.06
    static let maxPinchSpeed = 2.5
    static let doubleClick = 0.6

    private enum Pinch: Equatable {
        case none
        case left(since: Double)
        case dragging
        case right(since: Double)
        /// Finished or cancelled: wait until the fingers are apart again.
        case blocked
    }

    public var config: EngineConfig
    public private(set) var mode = Mode.waiting
    /// 0 = fingers apart, 1 = pinched. For the ring.
    public private(set) var pinchProgress = 0.0

    private var motion = HandMotion()
    private var pinch = Pinch.none
    private var tracking = false
    private var palmSince: Double?
    private var palmSeen = 0.0
    private var pose = (raw: Pose.other, since: 0.0)
    private var lastSeen: Double?
    private var tipsSeen = 0.0
    private var pinchTravel = Vec.zero
    private var closing: (index: Double, middle: Double, time: Double)?
    private var lockedUntil = 0.0
    private var suspendedUntil = 0.0
    private var lastClick: Double?
    private var travelSinceClick = Vec.zero

    public init(config: EngineConfig = EngineConfig()) { self.config = config }

    public var isTracking: Bool { tracking }

    /// Lets go of everything and waits for an open palm again.
    public mutating func stop() -> [Action] {
        let actions = cancelPinch()
        let keep = config
        let suspended = suspendedUntil
        self = GestureEngine(config: keep)
        suspendedUntil = suspended
        return actions
    }

    /// The physical mouse was used: let go and stay quiet until then.
    public mutating func suspend(until time: Double) -> [Action] {
        suspendedUntil = max(suspendedUntil, time)
        return cancelPinch()
    }

    /// Call regularly, also when no camera frames arrive.
    public mutating func tick(at time: Double) -> [Action] {
        guard let seen = lastSeen, time - seen > Self.lostGrace else { return [] }
        let actions = cancelPinch()
        pinchProgress = 0
        palmSince = nil
        motion.reset()
        closing = nil
        if time - seen > Self.standbyAfter { tracking = false; lastSeen = nil }
        mode = tracking ? .ready : .waiting
        return actions
    }

    public mutating func process(_ hand: Hand?, at time: Double) -> [Action] {
        guard let hand, let size = hand.size, let knuckle = hand.points[.indexMCP] else {
            return tick(at: time)
        }
        // A gap in the frames counts as a lost hand, even if nobody called tick.
        var actions = tick(at: time)
        lastSeen = time

        let raw = hand.pose
        if raw != pose.raw { pose = (raw, time) }
        let settled = time - pose.since >= Self.poseDwell
        let step = motion.update(knuckle: knuckle, size: size, at: time)

        if time < suspendedUntil { mode = tracking ? .ready : .waiting; pinchProgress = 0; return actions }
        guard tracking else {
            waitForPalm(raw, at: time)
            return actions
        }

        let index = hand.pinch(.index, size: size)
        let middle = hand.pinch(.middle, size: size)
        if index != nil && middle != nil { tipsSeen = time }
        watchClosing(index, middle, at: time)
        actions += updatePinch(hand, index, middle, step: step, at: time)

        switch pinch {
        case .left: mode = .pinching
        case .right: mode = .rightClick
        case .dragging:
            mode = .dragging
            if !actions.contains(.dragBegin) { actions += move(step) }
        case .none, .blocked:
            switch raw {
            case .point:
                mode = .moving
                if time >= lockedUntil && pinch == .none { actions += move(step) }
            case .twoFingers where settled:
                mode = .scrolling
                if time >= lockedUntil && pinch == .none && step.y != 0 {
                    actions.append(.scroll(step.y * 900 * config.scrollSpeed * (config.invertScroll ? -1 : 1)))
                }
            case .fist where settled: mode = .paused
            default: if settled { mode = .ready }
            }
        }
        return actions
    }

    private mutating func waitForPalm(_ raw: Pose, at time: Double) {
        mode = .waiting
        if raw == .palm {
            if palmSince == nil { palmSince = time }
            palmSeen = time
            if time - palmSince! >= Self.palmHold {
                tracking = true
                palmSince = nil
                mode = .ready
                pinch = .blocked
            }
        } else if time - palmSeen > 0.1 {
            palmSince = nil
        }
    }

    private mutating func move(_ step: Vec) -> [Action] {
        guard step != .zero else { return [] }
        travelSinceClick = travelSinceClick + step
        return [.move(step * (HandMotion.gain(speed: motion.speed) * config.sensitivity))]
    }

    /// Holds the cursor still as soon as thumb and finger race towards each other.
    private mutating func watchClosing(_ index: Double?, _ middle: Double?, at time: Double) {
        guard let index, let middle else { closing = nil; return }
        if let c = closing, time > c.time {
            let dt = time - c.time
            func racing(_ now: Double, _ before: Double) -> Bool {
                now < config.pinchClose + 0.35 && (before - now) / dt > 1.5
            }
            if racing(index, c.index) || racing(middle, c.middle) { lockedUntil = time + 0.15 }
        }
        closing = (index, middle, time)
        let nearest = min(index, middle)
        pinchProgress = min(max(1 - (nearest - config.pinchClose) / 0.35, 0), 1)
        if nearest < config.pinchOpen { lockedUntil = max(lockedUntil, time + 0.05) }
    }

    private mutating func updatePinch(_ hand: Hand, _ index: Double?, _ middle: Double?,
                                      step: Vec, at time: Double) -> [Action] {
        guard let index, let middle else {
            // Fingertips hidden for a moment is fine, for longer it is not.
            return pinch != .none && time - tipsSeen > Self.lostGrace ? cancelPinch() : []
        }
        let isOpen = min(index, middle) > config.pinchOpen
        switch pinch {
        case .none:
            guard motion.speed < Self.maxPinchSpeed else { return [] }
            if index < config.pinchClose, index <= middle, !hand.isFolded(.index) {
                pinch = .left(since: time)
                pinchTravel = .zero
            } else if middle < config.pinchClose, middle < index - 0.08, !hand.isFolded(.middle) {
                pinch = .right(since: time)
            }
            return []

        case .left(let since):
            if hand.isFolded(.index) || hand.pose == .fist { return cancelPinch() }
            pinchTravel = pinchTravel + step
            if index > config.pinchOpen {
                pinch = .none
                guard time - since >= Self.minPinch else { return [] }
                return [.click(count: countClick(at: time))]
            }
            if time - since >= Self.dragHold || pinchTravel.length > Self.dragDistance {
                pinch = .dragging
                lastClick = nil
                return [.dragBegin]
            }
            return []

        case .dragging:
            guard index > config.pinchOpen else { return [] }
            pinch = .none
            return [.dragEnd]

        case .right(let since):
            // The middle finger folds back normally after a right click, so only the index tells a fist.
            if hand.isFolded(.index) || hand.pose == .fist { return cancelPinch() }
            let released = middle > config.pinchOpen
            guard released || time - since >= Self.rightHold else { return [] }
            pinch = released ? .none : .blocked
            lastClick = nil
            return time - since >= Self.minPinch ? [.rightClick] : []

        case .blocked:
            if isOpen { pinch = .none }
            return []
        }
    }

    private mutating func countClick(at time: Double) -> Int {
        if let last = lastClick, time - last < Self.doubleClick, travelSinceClick.length < 0.15 {
            lastClick = nil
            return 2
        }
        lastClick = time
        travelSinceClick = .zero
        return 1
    }

    private mutating func cancelPinch() -> [Action] {
        guard pinch != .none else { return [] }
        let wasDragging = pinch == .dragging
        pinch = .blocked
        return wasDragging ? [.dragEnd] : []
    }
}
