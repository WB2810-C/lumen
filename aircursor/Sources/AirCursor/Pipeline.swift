import AVFoundation
import HandCore

/// What the screens need to know after each frame.
struct Snapshot {
    var mode = Mode.waiting
    var pinch = 0.0
    var position = Vec.zero
    var clicked = false
    var hand: Hand?
    var aspect = 4.0 / 3.0
    var fps = 0.0
    var median: Double?
    var p95: Double?
    var calibration: Calibrator?
}

/// Camera frame in, mouse event out. Everything here runs on one queue.
/// Frames are looked at in memory and then dropped; nothing is written anywhere.
final class Pipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onSnapshot: ((Snapshot) -> Void)?
    var onCameraProblem: ((String) -> Void)?

    private let queue = DispatchQueue(label: "aircursor.pipeline", qos: .userInteractive)
    /// Starting and stopping a camera blocks, so it never happens on the queue that handles frames.
    private let cameraQueue = DispatchQueue(label: "aircursor.camera")
    private let tracker = HandTracker()
    private let mouse: MouseOutput
    private var session: AVCaptureSession?
    private var engine = GestureEngine()
    private var selector = HandSelector()
    private var calibrator: Calibrator?
    private var timer: DispatchSourceTimer?
    private var timings = Timings()
    private var frameTimes: [Double] = []
    private var lastFrame = 0.0
    private var observers: [NSObjectProtocol] = []

    init(mouse: MouseOutput) { self.mouse = mouse }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    static var cameras: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                                         mediaType: .video, position: .unspecified).devices
    }

    func apply(_ s: Settings) {
        queue.async {
            self.engine.config = s.engine
            if self.selector.preferred != s.hand { self.selector = HandSelector(preferred: s.hand) }
        }
    }

    func start(cameraID: String?) {
        queue.async {
            self.teardown()
            guard let device = Self.cameras.first(where: { $0.uniqueID == cameraID })
                    ?? AVCaptureDevice.default(for: .video) else { return self.problem("No camera found.") }
            do { try self.open(device) } catch { self.problem("The camera did not start: \(error.localizedDescription)") }
        }
    }

    /// Returns only when every button has been released.
    func stop() { queue.sync { teardown() } }

    func physicalMouseUsed() {
        queue.async {
            self.run(self.engine.suspend(until: Self.now + 1))
            self.mouse.sync()
        }
    }

    func displaysChanged() { queue.async { self.mouse.sync() } }

    func setCalibrating(_ on: Bool) {
        queue.async {
            self.run(self.engine.stop())
            self.calibrator = on ? Calibrator() : nil
        }
    }

    func resetMeasurements() { queue.async { self.timings = Timings() } }

    // MARK: camera

    private func open(_ device: AVCaptureDevice) throws {
        let session = AVCaptureSession()
        session.beginConfiguration()
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else {
            throw NSError(domain: "AirCursor", code: 1, userInfo: [NSLocalizedDescriptionKey: "it is not available"])
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()

        // Highest frame rate up to 60, then the smallest picture that is still sharp enough.
        func rate(_ f: AVCaptureDevice.Format) -> Double { min(f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0, 60) }
        func height(_ f: AVCaptureDevice.Format) -> Int32 { CMVideoFormatDescriptionGetDimensions(f.formatDescription).height }
        let best = device.formats.filter { height($0) >= 480 }.max {
            let a = rate($0).rounded(), b = rate($1).rounded()
            return a != b ? a < b : height($0) > height($1)
        }
        if let best, let range = best.videoSupportedFrameRateRanges.max(by: { $0.maxFrameRate < $1.maxFrameRate }) {
            try device.lockForConfiguration()
            device.activeFormat = best
            let wanted = range.maxFrameRate > 60 && range.minFrameRate <= 60
                ? CMTime(value: 1, timescale: 60) : range.minFrameDuration
            device.activeVideoMinFrameDuration = wanted
            device.unlockForConfiguration()
        }

        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: nil) { [weak self] n in
                let e = n.userInfo?[AVCaptureSessionErrorKey] as? Error
                self?.queue.async { self?.problem("The camera stopped: \(e?.localizedDescription ?? "unknown reason")") }
            },
            center.addObserver(forName: .AVCaptureDeviceWasDisconnected, object: device, queue: nil) { [weak self] _ in
                self?.queue.async { self?.problem("The camera was disconnected.") }
            },
        ]
        self.session = session
        lastFrame = Self.now
        mouse.sync()
        cameraQueue.async { session.startRunning() }

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.05, repeating: 0.05)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    private func teardown() {
        run(engine.stop())
        timer?.cancel()
        timer = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let old = session { cameraQueue.async { old.stopRunning() } }
        session = nil
        frameTimes = []
        calibrator = nil
    }

    private func problem(_ text: String) {
        teardown()
        DispatchQueue.main.async { self.onCameraProblem?(text) }
    }

    private func tick() {
        let now = Self.now
        run(engine.tick(at: now))
        // Opening a camera can take a few seconds, so allow for that.
        if now - lastFrame > 8 { problem("The camera is not sending pictures.") }
    }

    // MARK: frames

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        let received = Self.now
        guard let session, output === session.outputs.first, let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        lastFrame = received
        frameTimes = frameTimes.filter { received - $0 < 1 } + [received]

        let hand: Hand?
        do { hand = selector.select(try tracker.hands(in: buffer), at: received) }
        catch { return problem("Hand tracking failed: \(error.localizedDescription)") }

        var actions: [Action] = []
        if calibrator != nil { calibrator!.process(hand, at: received) }
        else { actions = engine.process(hand, at: received) }
        run(actions)
        timings.add((Self.now - received) * 1000)

        let snapshot = Snapshot(
            mode: engine.mode, pinch: engine.pinchProgress, position: mouse.position,
            clicked: actions.contains { if case .click = $0 { true } else { $0 == .rightClick } },
            hand: hand,
            aspect: Double(CVPixelBufferGetWidth(buffer)) / Double(CVPixelBufferGetHeight(buffer)),
            fps: Double(frameTimes.count), median: timings.percentile(0.5), p95: timings.percentile(0.95),
            calibration: calibrator)
        DispatchQueue.main.async { self.onSnapshot?(snapshot) }
    }

    private func run(_ actions: [Action]) { actions.forEach(mouse.perform) }
}
