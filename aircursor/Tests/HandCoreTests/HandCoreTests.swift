import XCTest
@testable import HandCore

/// Plays a made-up hand through the engine at a fixed frame rate.
struct Player {
    enum Shape { case palm, point, two, fist, pinch(Double), middlePinch(Double) }

    var engine = GestureEngine()
    var time = 10.0
    var fps = 30.0
    var at = Vec(0.8, 0.7)
    var scale = 0.2
    var noise = 0.0
    var random = SystemSeeded(state: 42)
    var log: [Action] = []

    struct SystemSeeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ (state >> 31)
        }
    }

    mutating func hand(_ shape: Shape) -> Hand {
        let base: [Finger: Vec] = [.index: Vec(-0.25, -0.95), .middle: Vec(0, -1),
                                   .ring: Vec(0.2, -0.95), .little: Vec(0.4, -0.85)]
        var p: [HandJoint: Vec] = [.wrist: .zero]
        func set(_ f: Finger, _ pip: Double, _ tip: Double) {
            p[f.mcp] = base[f]!; p[f.pip] = base[f]! * pip; p[f.tip] = base[f]! * tip
        }
        func straight(_ f: Finger) { set(f, 1.45, 1.95) }
        func curled(_ f: Finger) { set(f, 1.25, 0.95) }
        Finger.allCases.forEach(curled)
        p[.thumbTip] = Vec(-0.75, -0.9)
        switch shape {
        case .palm: Finger.allCases.forEach(straight)
        case .point: straight(.index)
        case .two: straight(.index); straight(.middle)
        case .fist: p[.thumbTip] = p[.indexTip]! + Vec(0.05, 0)
        case .pinch(let gap): set(.index, 1.35, 1.4); p[.thumbTip] = p[.indexTip]! + Vec(-gap, 0)
        case .middlePinch(let gap):
            straight(.index); set(.middle, 1.35, 1.4); p[.thumbTip] = p[.middleTip]! + Vec(0, gap)
        }
        for (j, v) in p {
            let n = Vec(Double.random(in: -noise...noise, using: &random),
                        Double.random(in: -noise...noise, using: &random))
            p[j] = at + v * scale + n
        }
        return Hand(points: p)
    }

    @discardableResult
    mutating func play(_ shape: Shape?, _ seconds: Double, moving: Vec = .zero) -> [Action] {
        var out: [Action] = []
        for _ in 0..<max(1, Int((seconds * fps).rounded())) {
            time += 1 / fps
            at = at + moving * (1 / fps)
            out += engine.process(shape.map { hand($0) }, at: time)
        }
        log += out
        return out
    }

    mutating func start() { play(.palm, 0.7); play(.point, 0.3); log = [] }
    mutating func click() -> [Action] { play(.pinch(0.1), 0.12) + play(.point, 0.12) }
}

func total(_ a: [Action]) -> Vec {
    a.reduce(.zero) { if case .move(let d) = $1 { return $0 + d } else { return $0 } }
}
func withoutMoves(_ a: [Action]) -> [Action] {
    a.filter { if case .move = $0 { return false } else { return true } }
}

final class EngineTests: XCTestCase {
    func testNothingHappensBeforeOpenPalm() {
        var p = Player()
        p.play(.point, 1, moving: Vec(0.3, 0)); _ = p.click(); p.play(.palm, 0.3)
        XCTAssertEqual(p.log, [])
        XCTAssertFalse(p.engine.isTracking)
        p.play(.palm, 0.4)
        XCTAssertTrue(p.engine.isTracking)
    }

    func testMovesRightAndDown() {
        var p = Player(); p.start()
        let d = total(p.play(.point, 0.5, moving: Vec(0.4, 0.2)))
        XCTAssertGreaterThan(d.x, 100); XCTAssertGreaterThan(d.y, 50)
    }

    func testSameMovementCloseAndFar() {
        var near = Player(), far = Player()
        near.scale = 0.3; far.scale = 0.15
        near.start(); far.start()
        let a = total(near.play(.point, 0.5, moving: Vec(0.6, 0))).x
        let b = total(far.play(.point, 0.5, moving: Vec(0.3, 0))).x
        XCTAssertEqual(a, b, accuracy: a * 0.02)
    }

    func testFastGoesFurtherThanSlow() {
        var slow = Player(), fast = Player()
        slow.start(); fast.start()
        let a = total(slow.play(.point, 2, moving: Vec(0.05, 0))).x
        let b = total(fast.play(.point, 0.2, moving: Vec(0.5, 0))).x
        XCTAssertGreaterThan(b, a * 1.5)
    }

    func testStillHandWithTremorStaysWithinThreePoints() {
        for fps in [30.0, 60.0] {
            var p = Player(); p.fps = fps; p.noise = 0.0015; p.start(); p.play(.point, 0.5)
            var pos = Vec.zero, lo = Vec.zero, hi = Vec.zero
            for a in p.play(.point, 20) {
                guard case .move(let d) = a else { return XCTFail("unexpected \(a)") }
                pos = pos + d
                lo = Vec(min(lo.x, pos.x), min(lo.y, pos.y)); hi = Vec(max(hi.x, pos.x), max(hi.y, pos.y))
            }
            XCTAssertLessThanOrEqual((hi - lo).length, 3, "at \(fps) fps")
        }
    }

    func testClickAndDoubleClick() {
        var p = Player(); p.start()
        XCTAssertEqual(p.click(), [.click(count: 1)])
        XCTAssertEqual(p.click(), [.click(count: 2)])
        XCTAssertEqual(p.click(), [.click(count: 1)])
        p.play(.point, 1)
        XCTAssertEqual(p.click(), [.click(count: 1)])
    }

    func testTwoClicksInDifferentPlacesAreNotADoubleClick() {
        var p = Player(); p.start()
        _ = p.click()
        p.play(.point, 0.2, moving: Vec(0.4, 0))
        XCTAssertEqual(withoutMoves(p.click()), [.click(count: 1)])
    }

    func testHalfPinchAndFlickerDoNotClickTwice() {
        var p = Player(); p.start()
        for _ in 0..<10 { p.play(.pinch(0.32), 0.1); p.play(.point, 0.1) }
        XCTAssertEqual(withoutMoves(p.log), [])
        for _ in 0..<3 { p.play(.pinch(0.22), 0.034); p.play(.pinch(0.28), 0.034) }
        p.play(.point, 0.1)
        XCTAssertEqual(withoutMoves(p.log), [.click(count: 1)])
    }

    func testCursorStaysPutWhilePinchCloses() {
        var p = Player(); p.start()
        for gap in [0.7, 0.5, 0.35, 0.2, 0.1] { p.play(.pinch(gap), 0.034, moving: Vec(0.15, 0.15)) }
        p.play(.point, 0.034)
        XCTAssertEqual(p.log, [.click(count: 1)])
    }

    func testDrag() {
        var p = Player(); p.start()
        p.play(.pinch(0.1), 0.5); p.play(.pinch(0.1), 0.5, moving: Vec(0.3, 0)); p.play(.point, 0.1)
        XCTAssertEqual(withoutMoves(p.log), [.dragBegin, .dragEnd])
        XCTAssertGreaterThan(total(p.log).x, 50)
    }

    func testDragStartsEarlyOnClearMovement() {
        var p = Player(); p.start()
        XCTAssertTrue(p.play(.pinch(0.1), 0.25, moving: Vec(0.4, 0)).contains(.dragBegin))
    }

    func testRightClickQuickAndHeldFiresOnce() {
        for hold in [0.1, 0.8] {
            var p = Player(); p.start()
            p.play(.middlePinch(0.1), hold); p.play(.point, 0.2)
            XCTAssertEqual(withoutMoves(p.log), [.rightClick])
        }
    }

    func testScroll() {
        var p = Player(); p.start()
        let a = p.play(.two, 0.6, moving: Vec(0, 0.3))
        let sum = a.reduce(0.0) { if case .scroll(let d) = $1 { return $0 + d } else { return $0 } }
        XCTAssertGreaterThan(sum, 100)
        XCTAssertEqual(total(a), .zero)
    }

    func testFistPausesAndRepositions() {
        var p = Player(); p.start()
        p.play(.fist, 0.5, moving: Vec(-0.4, 0))
        XCTAssertEqual(p.engine.mode, .paused)
        XCTAssertEqual(p.log, [])
        XCTAssertLessThan(abs(total(p.play(.point, 0.3)).x), 15)
    }

    func testPinchThatTurnsIntoFistDoesNotClick() {
        var p = Player(); p.start()
        p.play(.pinch(0.15), 0.07); p.play(.fist, 0.5); p.play(.point, 0.3)
        XCTAssertEqual(withoutMoves(p.log), [])
    }

    func testLostHandDuringPinchNeverClicks() {
        var p = Player(); p.start()
        p.play(.pinch(0.1), 0.1); p.play(nil, 0.3); p.play(.point, 0.3)
        XCTAssertEqual(withoutMoves(p.log), [])
    }

    func testLostHandReleasesDragQuicklyAndOnce() {
        var p = Player(); p.start()
        p.play(.pinch(0.1), 0.5)
        XCTAssertEqual(p.play(nil, 0.2), [.dragEnd])
        XCTAssertEqual(p.play(nil, 2), [])
        XCTAssertFalse(p.engine.isTracking)
        p.play(.point, 0.5, moving: Vec(0.3, 0))
        XCTAssertEqual(withoutMoves(p.log), [.dragBegin, .dragEnd])
    }

    func testFrozenCameraReleasesDragThroughTick() {
        var p = Player(); p.start(); p.play(.pinch(0.1), 0.5)
        XCTAssertEqual(p.engine.tick(at: p.time + 0.05), [])
        XCTAssertEqual(p.engine.tick(at: p.time + 0.15), [.dragEnd])
    }

    func testOneMissedFrameKeepsDrag() {
        var p = Player(); p.start(); p.play(.pinch(0.1), 0.5)
        XCTAssertEqual(withoutMoves(p.play(nil, 0.034) + p.play(.pinch(0.1), 0.2)), [])
        XCTAssertEqual(p.engine.mode, .dragging)
    }

    func testMouseUseReleasesAndPauses() {
        var p = Player(); p.start(); p.play(.pinch(0.1), 0.5)
        XCTAssertEqual(p.engine.suspend(until: p.time + 1), [.dragEnd])
        XCTAssertEqual(p.play(.point, 0.4, moving: Vec(0.3, 0)) + p.click(), [])
        p.play(.point, 0.6)
        XCTAssertGreaterThan(total(p.play(.point, 0.3, moving: Vec(0.3, 0))).x, 20)
    }

    func testStopReleases() {
        var p = Player(); p.start(); p.play(.pinch(0.1), 0.5)
        XCTAssertEqual(p.engine.stop(), [.dragEnd])
        XCTAssertFalse(p.engine.isTracking)
    }

    func testTrackerJumpDoesNotThrowCursor() {
        var p = Player(); p.start()
        p.at = Vec(1.3, 0.7)
        XCTAssertEqual(total(p.play(.point, 0.3)), .zero)
    }

    /// Random hand-waving: buttons must always end up released, in pairs.
    func testRandomGesturesAlwaysBalance() {
        var p = Player(); p.noise = 0.003; p.start()
        for _ in 0..<3000 {
            let shape: Player.Shape? = [.palm, .point, .two, .fist, nil, .pinch(0.1), .pinch(0.3),
                                        .middlePinch(0.1)].randomElement(using: &p.random)!
            p.play(shape, Double.random(in: 0.03...0.6, using: &p.random),
                   moving: Vec(Double.random(in: -0.5...0.5, using: &p.random), 0))
        }
        p.play(nil, 0.3)
        var held = false
        for a in p.log {
            switch a {
            case .dragBegin: XCTAssertFalse(held); held = true
            case .dragEnd: XCTAssertTrue(held); held = false
            case .click, .rightClick, .scroll: XCTAssertFalse(held)
            case .move: break
            }
        }
        XCTAssertFalse(held)
        XCTAssertTrue(p.log.contains(.dragBegin))
    }
}

final class SupportTests: XCTestCase {
    func testClampKeepsCursorOnADisplay() {
        let d = [Rect(x: 0, y: 0, width: 1440, height: 900), Rect(x: 1440, y: -200, width: 1920, height: 1080)]
        XCTAssertEqual(clamp(Vec(1500, 100), to: d), Vec(1500, 100))
        XCTAssertEqual(clamp(Vec(-50, 950), to: d), Vec(0, 899))
        XCTAssertEqual(clamp(Vec(9999, 100), to: d), Vec(3359, 100))
    }

    func testPercentiles() {
        var t = Timings(capacity: 100)
        XCTAssertNil(t.percentile(0.5))
        for i in 1...200 { t.add(Double(i)) }
        XCTAssertEqual(t.percentile(0.5), 150); XCTAssertEqual(t.percentile(0.95), 195)
    }

    func testSelectorKeepsTheSameHandAndSide() {
        var p = Player()
        var a = p.hand(.point); a.side = .left
        p.at = Vec(0.3, 0.7); p.scale = 0.3
        var b = p.hand(.point); b.side = .right
        var s = HandSelector()
        XCTAssertEqual(s.select([a], at: 0)?.side, .left)
        XCTAssertEqual(s.select([b, a], at: 0.1)?.side, .left)
        s = HandSelector(preferred: .right)
        XCTAssertEqual(s.select([a, b], at: 0)?.side, .right)
        XCTAssertEqual(s.select([a], at: 0.1)?.side, .left, "a wrong label must not lose the only hand")
    }

    func testCalibration() {
        var p = Player(), c = Calibrator()
        func feed(_ s: Player.Shape, _ sec: Double, _ v: Vec = .zero) {
            for _ in 0..<Int(sec * 30) { p.time += 1 / 30; p.at = p.at + v * (1 / 30); c.process(p.hand(s), at: p.time) }
        }
        feed(.palm, 2.2); XCTAssertEqual(c.step, .pinch)
        for _ in 0..<3 { feed(.pinch(0.08), 0.3); feed(.palm, 0.3) }
        XCTAssertEqual(c.step, .range)
        feed(.point, 2, Vec(0.15, 0)); feed(.point, 4.2, Vec(-0.07, 0))
        XCTAssertEqual(c.step, .done)
        let r = c.result(applyingTo: EngineConfig(), screenWidth: 1440)!
        XCTAssertEqual(r.pinchClose, 0.305, accuracy: 0.03)
        XCTAssertEqual(r.sensitivity, 1.2, accuracy: 0.1)
    }

    func testFarAwayHandIsReported() {
        var p = Player(); p.scale = 0.08
        var c = Calibrator()
        c.process(p.hand(.palm), at: 1)
        XCTAssertTrue(c.tooFar)
    }
}
