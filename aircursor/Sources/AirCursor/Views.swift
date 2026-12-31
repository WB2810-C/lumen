import AVFoundation
import HandCore
import SwiftUI

struct Glass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

struct MainView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Picker("Page", selection: $model.page) {
                    ForEach(Model.Page.allCases) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Toggle("Hand control", isOn: Binding(get: { model.isOn }, set: { _ in model.toggle() }))
                    .toggleStyle(.switch)
                    .fixedSize()
            }
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            if !model.hotKeyWorks {
                Label("Control+Option+H is taken by another app. Use the menu bar icon to switch off.",
                      systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            switch model.page {
            case .start: StartPage(model: model)
            case .settings: SettingsPage(model: model)
            case .calibrate: CalibratePage(model: model)
            case .check: CheckPage(model: model)
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .padding(.top, 16)
        .frame(width: 640, height: 580)
        .background(Glass().ignoresSafeArea())
        .tint(Color(nsColor: cyan))
        .preferredColorScheme(.dark)
    }
}

struct StartPage: View {
    @ObservedObject var model: Model

    private let gestures = [
        ("hand.raised", "Open palm, half a second", "Start tracking"),
        ("hand.point.up", "Index finger up, move your hand", "Move the cursor"),
        ("hand.pinch", "Thumb and index together, then apart", "Click (twice for a double click)"),
        ("hand.draw", "Hold that pinch and move", "Drag"),
        ("contextualmenu.and.cursorarrow", "Thumb and middle finger together", "Right click"),
        ("arrow.up.and.down", "Index and middle finger up, move", "Scroll"),
        ("pause.circle", "Fist", "Pause, so you can reposition your hand"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            permission("Camera", "To see your hand. Pictures stay in memory and are never saved or sent.",
                       model.cameraAllowed, Permissions.askCamera)
            permission("Accessibility", "To move the cursor and click.",
                       model.mouseAllowed, Permissions.askAccessibility)
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 9) {
                ForEach(gestures, id: \.1) { symbol, what, result in
                    GridRow {
                        Image(systemName: symbol).foregroundStyle(Color(nsColor: cyan)).frame(width: 24)
                        Text(what)
                        Text(result).foregroundStyle(.secondary)
                    }
                }
            }
            Text("Point up, not at the camera: a finger aimed at the lens looks folded. Control+Option+H switches everything on or off.")
                .font(.callout).foregroundStyle(.secondary)
            if model.cameraAllowed && model.mouseAllowed && !model.settings.onboarded {
                Button("Calibrate for my hand") { model.page = .calibrate }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func permission(_ name: String, _ why: String, _ granted: Bool, _ ask: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(granted ? .green : .orange).font(.title2)
            VStack(alignment: .leading) {
                Text(name).bold()
                Text(why).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted { Button("Allow…", action: ask) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(granted ? "Allowed" : "Not allowed yet")
    }
}

struct SettingsPage: View {
    @ObservedObject var model: Model

    var body: some View {
        Form {
            Picker("Camera", selection: $model.settings.cameraID) {
                Text("Automatic").tag(String?.none)
                ForEach(Pipeline.cameras, id: \.uniqueID) { Text($0.localizedName).tag(String?.some($0.uniqueID)) }
            }
            Picker("Hand", selection: $model.settings.hand) {
                Text("Either").tag(Side.unknown)
                Text("Left").tag(Side.left)
                Text("Right").tag(Side.right)
            }
            slider("Cursor speed", $model.settings.engine.sensitivity, 0.4...3)
            slider("Pinch distance", $model.settings.engine.pinchClose, 0.15...0.4)
            slider("Scroll speed", $model.settings.engine.scrollSpeed, 0.3...3)
            Toggle("Reverse scroll direction", isOn: $model.settings.engine.invertScroll)
            Toggle("Show hand skeleton", isOn: $model.settings.showSkeleton)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func slider(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        LabeledContent(name) {
            Slider(value: value, in: range) { Text(name) }.labelsHidden()
            Text(value.wrappedValue, format: .number.precision(.fractionLength(2))).monospacedDigit().frame(width: 40)
        }
    }
}

struct CalibratePage: View {
    @ObservedObject var model: Model

    private var instruction: (String, String) {
        guard let c = model.calibration else {
            return ("Calibration takes about half a minute", "It learns the size of your hand, your pinch and how far you like to move.")
        }
        if c.tooFar { return ("Come a little closer", "Your hand is too small in the picture.") }
        switch c.step {
        case .openHand: return ("Show your open palm", "Fingers up, thumb out to the side.")
        case .pinch: return ("Pinch thumb and index three times", "Open your hand again after each one.")
        case .range: return ("Point up and sweep left and right", "Only as far as feels easy.")
        case .done: return ("Done", "")
        }
    }

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Text(instruction.0).font(.title2).bold()
            Text(instruction.1).foregroundStyle(.secondary)
            if model.calibrating {
                ProgressView(value: min(model.calibration?.progress ?? 0, 1)).frame(width: 300)
                Button("Cancel", action: model.cancelCalibration)
            } else {
                if model.settings.onboarded { Label("Calibrated", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                Button(model.settings.onboarded ? "Calibrate again" : "Start", action: model.calibrate)
                    .buttonStyle(.borderedProminent)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

struct CheckPage: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                row("Gesture", model.isOn ? model.live.mode.rawValue : "off")
                row("Camera", model.isOn ? String(format: "%.0f pictures per second", model.live.fps) : "–")
                row("Processing, middle value", ms(model.live.median))
                row("Processing, 95 out of 100", ms(model.live.p95) + "   (goal: under 30 ms)")
                row("Clicks since reset", "\(model.clicks)")
                row("Crash protection", model.watchdogWorks ? "running" : "NOT running")
            }
            Text("Processing runs from receiving a picture to moving the cursor. The delay inside the camera itself comes on top.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Measure stillness", action: model.measureStillness).disabled(!model.isOn)
                Button("Reset", action: model.resetMeasurements)
                Text(model.stillness ?? "").font(.callout)
            }
            Divider()
            TargetTest()
        }
    }

    private func ms(_ v: Double?) -> String { v.map { String(format: "%.1f ms", $0) } ?? "–" }
    private func row(_ name: String, _ value: String) -> some View {
        GridRow { Text(name).foregroundStyle(.secondary); Text(value).monospacedDigit() }
    }
}

/// Twenty targets of 24 points; each click counts as one try.
struct TargetTest: View {
    @State private var tries = 0
    @State private var hits = 0
    @State private var target = CGPoint(x: 0.5, y: 0.5)

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text(tries == 20 ? "Result: \(hits) of 20 (goal: 18 or more)" : "Click the dot. \(hits) hit, \(tries) of 20 tries")
                    .monospacedDigit()
                Spacer()
                Button("Start over") { tries = 0; hits = 0 }
            }
            GeometryReader { g in
                let at = CGPoint(x: 12 + target.x * (g.size.width - 24), y: 12 + target.y * (g.size.height - 24))
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.25))
                    if tries < 20 {
                        Circle().fill(Color(nsColor: violet)).frame(width: 24, height: 24).position(at)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { p in
                    guard tries < 20 else { return }
                    tries += 1
                    if hypot(p.x - at.x, p.y - at.y) <= 12 { hits += 1 }
                    target = CGPoint(x: .random(in: 0...1), y: .random(in: 0...1))
                }
            }
        }
    }
}
