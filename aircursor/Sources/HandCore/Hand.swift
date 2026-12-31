import Foundation

public struct Vec: Equatable, Sendable {
    public var x, y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public static let zero = Vec(0, 0)
    public static func + (a: Vec, b: Vec) -> Vec { Vec(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec, b: Vec) -> Vec { Vec(a.x - b.x, a.y - b.y) }
    public static func * (a: Vec, k: Double) -> Vec { Vec(a.x * k, a.y * k) }
    public var length: Double { (x * x + y * y).squareRoot() }
}

public enum HandJoint: Int, CaseIterable, Sendable {
    case wrist
    case thumbCMC, thumbMP, thumbIP, thumbTip
    case indexMCP, indexPIP, indexDIP, indexTip
    case middleMCP, middlePIP, middleDIP, middleTip
    case ringMCP, ringPIP, ringDIP, ringTip
    case littleMCP, littlePIP, littleDIP, littleTip
}

public enum Finger: CaseIterable, Sendable {
    case index, middle, ring, little
    var mcp: HandJoint { [.index: .indexMCP, .middle: .middleMCP, .ring: .ringMCP, .little: .littleMCP][self]! }
    var pip: HandJoint { [.index: .indexPIP, .middle: .middlePIP, .ring: .ringPIP, .little: .littlePIP][self]! }
    var tip: HandJoint { [.index: .indexTip, .middle: .middleTip, .ring: .ringTip, .little: .littleTip][self]! }
}

public enum Side: String, Codable, Sendable { case left, right, unknown }

public enum Pose: String, Sendable { case palm, fist, point, twoFingers, other }

/// One detected hand. Coordinates are mirrored (hand right = x up), y points down,
/// and one unit is the image height. Joints the tracker was unsure about are left out.
public struct Hand: Sendable {
    public var points: [HandJoint: Vec]
    public var side: Side

    public init(points: [HandJoint: Vec], side: Side = .unknown) {
        self.points = points
        self.side = side
    }

    /// Converts a tracker point (0...1, origin bottom left, not mirrored).
    public static func normalize(x: Double, y: Double, aspect: Double) -> Vec {
        Vec((1 - x) * aspect, 1 - y)
    }

    func distance(_ a: HandJoint, _ b: HandJoint) -> Double? {
        guard let p = points[a], let q = points[b] else { return nil }
        return (p - q).length
    }

    /// Palm length, or an estimate from its width when the palm is tilted.
    public var size: Double? {
        guard let length = distance(.wrist, .middleMCP), points[.indexMCP] != nil else { return nil }
        let size = max(length, 1.25 * (distance(.indexMCP, .littleMCP) ?? 0))
        return size > 0.03 ? size : nil
    }

    public func isExtended(_ f: Finger) -> Bool {
        guard let tip = distance(f.tip, .wrist), let pip = distance(f.pip, .wrist) else { return false }
        return tip > 1.12 * pip
    }

    /// Fingertip is back at the height of its own knuckle: the finger is in the palm.
    public func isFolded(_ f: Finger) -> Bool {
        guard let tip = distance(f.tip, .wrist), let mcp = distance(f.mcp, .wrist) else { return false }
        return tip < 1.1 * mcp
    }

    /// Distance between thumb and fingertip, in hand sizes.
    public func pinch(_ f: Finger, size: Double) -> Double? {
        distance(.thumbTip, f.tip).map { $0 / size }
    }

    public var pose: Pose {
        let extended = Finger.allCases.filter(isExtended)
        if extended.count == 4 {
            guard let size, let gap = pinch(.index, size: size), gap > 0.45 else { return .other }
            return .palm
        }
        if extended == [.index] { return .point }
        if extended == [.index, .middle] { return .twoFingers }
        if extended.isEmpty, isFolded(.index), Finger.allCases.filter(isFolded).count >= 3 { return .fist }
        return .other
    }
}

/// Keeps following the same hand when two are visible.
public struct HandSelector {
    public var preferred: Side = .unknown
    private var last: (wrist: Vec, time: Double)?

    public init(preferred: Side = .unknown) { self.preferred = preferred }

    public mutating func select(_ hands: [Hand], at time: Double) -> Hand? {
        let clear = hands.filter { $0.size != nil }
        // Left/right is often guessed wrong, so it only decides between hands, never rejects the only one.
        let matching = clear.filter { $0.side == preferred }
        let usable = matching.isEmpty ? clear : matching
        let chosen: Hand?
        if let last, time - last.time < 1 {
            chosen = usable.min {
                ($0.points[.wrist]! - last.wrist).length < ($1.points[.wrist]! - last.wrist).length
            }
        } else {
            chosen = usable.max { $0.size! < $1.size! }
        }
        if let chosen { last = (chosen.points[.wrist]!, time) }
        return chosen
    }
}
