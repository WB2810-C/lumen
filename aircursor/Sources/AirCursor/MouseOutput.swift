import AppKit
import CoreGraphics
import HandCore

/// Sends real mouse events. Call from one queue only.
final class MouseOutput {
    /// Marks our own events, so using the real mouse can be told apart.
    static let tag: Int64 = 0x41495243

    private let source = CGEventSource(stateID: .hidSystemState)
    private let watchdog: Watchdog
    private(set) var position = Vec.zero
    private var displays: [Rect] = []
    private var leftHeld = false
    private var lastClickAt = Vec.zero
    private var scrollRest = 0.0

    init(watchdog: Watchdog) {
        self.watchdog = watchdog
        sync()
    }

    /// Reads where the cursor really is, and which displays there are.
    func sync() {
        if let p = CGEvent(source: nil)?.location { position = Vec(p.x, p.y) }
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        displays = ids.prefix(Int(count)).map {
            let b = CGDisplayBounds($0)
            return Rect(x: b.minX, y: b.minY, width: b.width, height: b.height)
        }
    }

    func perform(_ action: Action) {
        switch action {
        case .move(let d):
            let old = position
            position = clamp(position + d, to: displays)
            mouse(leftHeld ? .leftMouseDragged : .mouseMoved, delta: position - old)
        case .click(let count):
            // The hand always shifts a little between two pinches; a double click has to hit one spot.
            if count == 2, (position - lastClickAt).length < 40 {
                position = lastClickAt
                mouse(.mouseMoved)
            }
            lastClickAt = position
            mouse(.leftMouseDown, clicks: count)
            mouse(.leftMouseUp, clicks: count)
        case .rightClick:
            mouse(.rightMouseDown, button: .right, clicks: 1)
            mouse(.rightMouseUp, button: .right, clicks: 1)
        case .dragBegin:
            leftHeld = true
            watchdog.leftHeld(true)
            mouse(.leftMouseDown, clicks: 1)
        case .dragEnd:
            guard leftHeld else { return }
            leftHeld = false
            mouse(.leftMouseUp, clicks: 1)
            watchdog.leftHeld(false)
        case .scroll(let dy):
            scrollRest += dy
            let whole = scrollRest.rounded(.towardZero)
            guard whole != 0 else { return }
            scrollRest -= whole
            let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1,
                            wheel1: Int32(whole), wheel2: 0, wheel3: 0)
            send(e)
        }
    }

    private func mouse(_ type: CGEventType, button: CGMouseButton = .left, clicks: Int = 0, delta: Vec = .zero) {
        let e = CGEvent(mouseEventSource: source, mouseType: type,
                        mouseCursorPosition: CGPoint(x: position.x, y: position.y), mouseButton: button)
        if clicks > 0 { e?.setIntegerValueField(.mouseEventClickState, value: Int64(clicks)) }
        if delta != .zero {
            e?.setIntegerValueField(.mouseEventDeltaX, value: Int64(delta.x.rounded()))
            e?.setIntegerValueField(.mouseEventDeltaY, value: Int64(delta.y.rounded()))
        }
        send(e)
    }

    private func send(_ e: CGEvent?) {
        e?.setIntegerValueField(.eventSourceUserData, value: Self.tag)
        e?.post(tap: .cghidEventTap)
    }
}

/// A second copy of the app that only waits. If the main app dies while a button
/// is held down, the pipe closes and this copy lets the button go.
final class Watchdog {
    private var pipe: Pipe?
    private var process: Process?

    init() {
        signal(SIGPIPE, SIG_IGN)
        guard let executable = Bundle.main.executableURL else { return }
        let pipe = Pipe(), process = Process()
        process.executableURL = executable
        process.arguments = ["--watchdog"]
        process.standardInput = pipe
        do {
            try process.run()
            self.pipe = pipe
            self.process = process
        } catch { NSLog("AirCursor: the watchdog did not start: \(error)") }
    }

    var isRunning: Bool { process?.isRunning ?? false }

    func leftHeld(_ held: Bool) {
        try? pipe?.fileHandleForWriting.write(contentsOf: Data([held ? 1 : 0]))
    }

    /// Runs in the second copy.
    static func run() -> Never {
        // Quitting the app must not take the watchdog down before it has done its job.
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        signal(SIGHUP, SIG_IGN)
        var held = false
        var byte: UInt8 = 0
        while true {
            let n = read(STDIN_FILENO, &byte, 1)
            if n == 1 { held = byte == 1; continue }
            if n < 0 && errno == EINTR { continue }
            break
        }
        if held {
            let at = CGEvent(source: nil)?.location ?? .zero
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: at, mouseButton: .left)?
                .post(tap: .cghidEventTap)
            print("released")
            // Give the event time to leave this process.
            usleep(100_000)
        } else {
            print("nothing held")
        }
        exit(0)
    }
}
