import AppKit
import HandCore
import SwiftUI

let arguments = CommandLine.arguments
if arguments.contains("--watchdog") { Watchdog.run() }
if let i = arguments.firstIndex(of: "--classify") { classify(Array(arguments[(i + 1)...])) }

/// Developer check: runs the real tracker on picture files and prints the pose it sees.
func classify(_ files: [String]) -> Never {
    let tracker = HandTracker()
    for file in files {
        let name = (file as NSString).lastPathComponent
        guard let image = NSImage(contentsOfFile: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            print("\(name): cannot read"); continue
        }
        do {
            _ = try tracker.hands(in: image)
            let start = ProcessInfo.processInfo.systemUptime
            let hands = try tracker.hands(in: image)
            let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
            let seen = hands.map { h in
                let gap = h.size.flatMap { s in h.pinch(.index, size: s) }.map { String(format: "%.2f", $0) } ?? "-"
                return "\(h.pose.rawValue) (\(h.side.rawValue), \(h.points.count) points, thumb-index \(gap))"
            }
            print("\(name): \(seen.isEmpty ? "no hand" : seen.joined(separator: " + ")) in \(Int(ms)) ms")
        } catch { print("\(name): \(error)") }
    }
    exit(0)
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = Model()
    private var item: NSStatusItem!
    private var window: NSWindow?
    private var hotKey: HotKey?

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        model.statusChanged = { [weak self] in self?.updateIcon() }
        updateIcon()
        hotKey = HotKey { [weak self] in
            guard let self else { return }
            model.toggle()
            if !model.isOn && model.problem != nil { open(.start) }
        }
        model.hotKeyWorks = hotKey!.works

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(turnOff), name: name, object: nil)
        }
        if !Permissions.all || !model.settings.onboarded { open(.start) }
    }

    func applicationDidChangeScreenParameters(_ n: Notification) { model.displaysChanged() }
    func applicationWillTerminate(_ n: Notification) { model.turnOff() }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { open(.settings); return false }
    @objc private func turnOff() { model.turnOff() }

    private func updateIcon() {
        let (symbol, text) = if !model.isOn { ("hand.raised.slash", "off") }
            else if model.live.mode == .paused || model.live.mode == .waiting { ("hand.raised", "waiting or paused") }
            else { ("hand.point.up.left.fill", "on") }
        item?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "AirCursor, \(text)")
        item?.button?.toolTip = "AirCursor: \(text)"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let toggle = NSMenuItem(title: model.isOn ? "Turn off" : "Turn on", action: #selector(toggleControl), keyEquivalent: "h")
        toggle.keyEquivalentModifierMask = [.control, .option]
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(.separator())
        for page in Model.Page.allCases {
            let i = NSMenuItem(title: page.rawValue, action: #selector(openPage(_:)), keyEquivalent: "")
            i.representedObject = page
            i.target = self
            menu.addItem(i)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit AirCursor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func toggleControl() {
        model.toggle()
        if model.problem != nil { open(.start) }
    }
    @objc private func openPage(_ i: NSMenuItem) { if let p = i.representedObject as? Model.Page { open(p) } }

    private func open(_ page: Model.Page) {
        model.page = page
        if window == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "AirCursor"
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: MainView(model: model))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
