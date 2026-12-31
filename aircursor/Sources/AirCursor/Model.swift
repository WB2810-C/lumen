import AppKit
import HandCore
import SwiftUI

/// Everything the windows show. Lives on the main thread.
final class Model: ObservableObject {
    enum Page: String, CaseIterable, Identifiable {
        case start = "Start", settings = "Settings", calibrate = "Calibrate", check = "Diagnostics"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .start: "hand.wave"
            case .settings: "slider.horizontal.3"
            case .calibrate: "scope"
            case .check: "gauge.with.needle"
            }
        }
    }

    @Published var page = Page.start
    @Published var settings = Settings.load() {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            pipeline.apply(settings)
            if !settings.showSkeleton { skeleton.hide() }
            if isOn, settings.cameraID != oldValue.cameraID { pipeline.start(cameraID: settings.cameraID) }
        }
    }
    @Published private(set) var isOn = false
    @Published private(set) var problem: String?
    @Published private(set) var cameraAllowed = Permissions.camera
    @Published private(set) var mouseAllowed = Permissions.accessibility
    @Published private(set) var calibrating = false
    @Published private(set) var calibration: Calibrator?
    /// Refreshed a few times per second; the ring gets every frame.
    @Published private(set) var live = Snapshot()
    @Published private(set) var clicks = 0
    @Published private(set) var stillness: String?

    var hotKeyWorks = true
    var statusChanged: (() -> Void)?

    private let watchdog = Watchdog()
    private lazy var pipeline = Pipeline(mouse: MouseOutput(watchdog: watchdog))
    private let ring = Ring()
    private let skeleton = Skeleton()
    private lazy var physicalMouse = PhysicalMouse { [weak self] in self?.mouseUsed() }
    private var lastMouseUse = 0.0
    private var lastRefresh = 0.0
    private var stillStart: Double?
    private var stillBox: (lo: Vec, hi: Vec)?
    private var permissionTimer: Timer?

    var watchdogWorks: Bool { watchdog.isRunning }

    init() {
        pipeline.onSnapshot = { [weak self] in self?.show($0) }
        pipeline.onCameraProblem = { [weak self] in
            self?.turnOff()
            self?.problem = $0
            self?.statusChanged?()
        }
        pipeline.apply(settings)
        permissionTimer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.checkPermissions() }
        checkPermissions()
    }

    private func checkPermissions() {
        let camera = Permissions.camera, mouse = Permissions.accessibility
        if camera != cameraAllowed { cameraAllowed = camera }
        if mouse != mouseAllowed { mouseAllowed = mouse }
        if isOn && !(camera && mouse) {
            turnOff()
            problem = "A permission was taken away, so hand control is off."
            statusChanged?()
        }
    }

    func displaysChanged() { pipeline.displaysChanged() }

    func toggle() { isOn ? turnOff() : turnOn() }

    func turnOn() {
        guard !isOn else { return }
        problem = nil
        checkPermissions()
        if !(cameraAllowed && mouseAllowed) {
            problem = "Allow the camera and Accessibility first."
        } else if !physicalMouse.start() {
            problem = "macOS did not let AirCursor notice your mouse. Switch Accessibility off and on again, then reopen AirCursor."
        } else {
            isOn = true
            pipeline.start(cameraID: settings.cameraID)
        }
        statusChanged?()
    }

    func turnOff() {
        pipeline.stop()
        isOn = false
        calibrating = false
        calibration = nil
        stillStart = nil
        live = Snapshot()
        ring.hide()
        skeleton.hide()
        statusChanged?()
    }

    private func mouseUsed() {
        let now = ProcessInfo.processInfo.systemUptime
        guard isOn, now - lastMouseUse > 0.1 else { return }
        lastMouseUse = now
        pipeline.physicalMouseUsed()
    }

    // MARK: calibration and measuring

    func calibrate() {
        if !isOn { turnOn() }
        guard isOn else { return }
        calibrating = true
        calibration = Calibrator()
        pipeline.setCalibrating(true)
    }

    func cancelCalibration() {
        calibrating = false
        calibration = nil
        pipeline.setCalibrating(false)
    }

    func resetMeasurements() {
        clicks = 0
        stillness = nil
        pipeline.resetMeasurements()
    }

    func measureStillness() {
        stillness = "Point and hold still for 5 seconds…"
        stillBox = nil
        stillStart = ProcessInfo.processInfo.systemUptime + 1
    }

    private func updateStillness(_ s: Snapshot, _ now: Double) {
        guard let start = stillStart, now >= start else { return }
        guard s.mode == .moving else {
            stillness = "Stopped: keep your index finger up. Try again."
            stillStart = nil
            return
        }
        let p = s.position
        let box = stillBox ?? (p, p)
        stillBox = (Vec(min(box.lo.x, p.x), min(box.lo.y, p.y)), Vec(max(box.hi.x, p.x), max(box.hi.y, p.y)))
        if now - start >= 5, let b = stillBox {
            stillness = String(format: "Cursor moved within %.1f points (goal: 3 or less)", (b.hi - b.lo).length)
            stillStart = nil
        }
    }

    private func show(_ s: Snapshot) {
        guard isOn else { return }
        if calibrating {
            ring.hide()
            calibration = s.calibration
            let width = NSScreen.main.map { Double($0.frame.width) } ?? 1440
            if let result = s.calibration?.result(applyingTo: settings.engine, screenWidth: width) {
                settings.engine = result
                settings.onboarded = true
                calibrating = false
                pipeline.setCalibrating(false)
            }
        } else {
            ring.update(s)
        }
        if settings.showSkeleton { skeleton.update(s) }
        if s.clicked { clicks += 1 }
        let now = ProcessInfo.processInfo.systemUptime
        updateStillness(s, now)
        if now - lastRefresh > 0.2 || s.mode != live.mode {
            lastRefresh = now
            let changed = s.mode != live.mode
            live = s
            if changed { statusChanged?() }
        }
    }
}
