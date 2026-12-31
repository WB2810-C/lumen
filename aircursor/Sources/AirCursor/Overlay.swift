import AppKit
import HandCore
import QuartzCore

let cyan = NSColor(red: 0.25, green: 0.9, blue: 1, alpha: 1)
let violet = NSColor(red: 0.62, green: 0.45, blue: 1, alpha: 1)

/// A see-through window that never takes clicks or focus, on every Space and over full-screen apps.
final class GlassPanel: NSPanel {
    init(size: CGFloat, height: CGFloat? = nil) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: size, height: height ?? size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView!.wantsLayer = true
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The glowing ring around the normal cursor.
final class Ring {
    private let panel = GlassPanel(size: 120)
    private let ring = CAShapeLayer()
    private let progress = CAShapeLayer()
    private let arrows = CAShapeLayer()
    private var shown: Mode?
    private let center = CGPoint(x: 60, y: 60)

    init() {
        let root = panel.contentView!.layer!
        for (layer, color, width) in [(ring, cyan, 1.5), (progress, violet, 3), (arrows, cyan, 2)] as [(CAShapeLayer, NSColor, CGFloat)] {
            layer.frame = root.bounds
            layer.fillColor = nil
            layer.strokeColor = color.cgColor
            layer.lineWidth = width
            layer.lineCap = .round
            layer.shadowColor = color.cgColor
            layer.shadowRadius = 5
            layer.shadowOpacity = 0.9
            layer.shadowOffset = .zero
            root.addSublayer(layer)
        }
        ring.path = circle(16)
        let arc = CGMutablePath()
        arc.addArc(center: center, radius: 16, startAngle: .pi / 2, endAngle: -1.5 * .pi, clockwise: true)
        progress.path = arc
        progress.strokeEnd = 0
        let a = CGMutablePath()
        a.addLines(between: [CGPoint(x: 54, y: 84), CGPoint(x: 60, y: 90), CGPoint(x: 66, y: 84)])
        a.addLines(between: [CGPoint(x: 54, y: 36), CGPoint(x: 60, y: 30), CGPoint(x: 66, y: 36)])
        arrows.path = a
    }

    private func circle(_ r: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: 60 - r, y: 60 - r, width: 2 * r, height: 2 * r), transform: nil)
    }

    func hide() { panel.orderOut(nil); shown = nil }

    func update(_ s: Snapshot) {
        guard s.mode != .waiting, let main = NSScreen.screens.first else { return hide() }
        // Mouse coordinates start at the top of the main display, windows at the bottom.
        panel.setFrameOrigin(NSPoint(x: s.position.x - 60, y: main.frame.maxY - s.position.y - 60))
        if !panel.isVisible { panel.orderFrontRegardless() }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        progress.strokeEnd = s.pinch
        CATransaction.commit()
        if s.mode != shown { change(to: s.mode) }
        if s.clicked { ripple() }
    }

    private func change(to mode: Mode) {
        shown = mode
        let (scale, dash, opacity): (CGFloat, [NSNumber]?, Float) = switch mode {
        case .dragging: (0.7, nil, 1)
        case .pinching, .rightClick: (0.85, nil, 1)
        case .paused: (1.1, [2, 6], 0.5)
        case .ready: (1.1, nil, 0.5)
        default: (1, nil, 1)
        }
        ring.lineDashPattern = dash
        ring.lineWidth = mode == .dragging ? 4 : 1.5
        ring.opacity = opacity
        arrows.opacity = mode == .scrolling ? 1 : 0
        let spring = CASpringAnimation(keyPath: "transform.scale")
        spring.fromValue = ring.presentation()?.value(forKeyPath: "transform.scale") ?? 1
        spring.toValue = scale
        spring.stiffness = 400
        spring.damping = 18
        spring.duration = spring.settlingDuration
        for layer in [ring, progress] {
            layer.setValue(scale, forKeyPath: "transform.scale")
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { layer.add(spring, forKey: "scale") }
        }
    }

    private func ripple() {
        let wave = CAShapeLayer()
        wave.frame = ring.frame
        wave.path = circle(16)
        wave.fillColor = nil
        wave.strokeColor = cyan.cgColor
        wave.lineWidth = 2
        wave.opacity = 0
        panel.contentView!.layer!.addSublayer(wave)
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.8
        grow.toValue = 3
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.9
        fade.toValue = 0
        let both = CAAnimationGroup()
        both.animations = [grow, fade]
        both.duration = 0.4
        both.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { wave.removeFromSuperlayer() }
        wave.add(both, forKey: "ripple")
        CATransaction.commit()
    }
}

/// Optional hand skeleton in the bottom right corner. Shows points only, never the camera picture.
final class Skeleton {
    private let panel = GlassPanel(size: 200, height: 150)
    private let bones = CAShapeLayer()
    private static let chains: [[HandJoint]] = [
        [.wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip],
        [.wrist, .indexMCP, .indexPIP, .indexDIP, .indexTip],
        [.indexMCP, .middleMCP, .ringMCP, .littleMCP, .wrist],
        [.middleMCP, .middlePIP, .middleDIP, .middleTip],
        [.ringMCP, .ringPIP, .ringDIP, .ringTip],
        [.littleMCP, .littlePIP, .littleDIP, .littleTip],
    ]

    init() {
        let root = panel.contentView!.layer!
        root.backgroundColor = NSColor(white: 0.05, alpha: 0.6).cgColor
        root.cornerRadius = 16
        bones.frame = root.bounds
        bones.strokeColor = cyan.cgColor
        bones.fillColor = nil
        bones.lineWidth = 2
        bones.lineJoin = .round
        bones.shadowColor = violet.cgColor
        bones.shadowOpacity = 1
        bones.shadowRadius = 4
        bones.shadowOffset = .zero
        root.addSublayer(bones)
    }

    func hide() { panel.orderOut(nil) }

    func update(_ s: Snapshot) {
        guard let area = NSScreen.screens.first?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: area.maxX - 216, y: area.minY + 16))
        if !panel.isVisible { panel.orderFrontRegardless() }
        let path = CGMutablePath()
        if let hand = s.hand {
            let k = min(200 / s.aspect, 150)
            func place(_ v: Vec) -> CGPoint { CGPoint(x: 100 + (v.x - s.aspect / 2) * k, y: 150 - v.y * k) }
            for chain in Self.chains {
                let p = chain.compactMap { hand.points[$0] }.map(place)
                if p.count > 1 { path.addLines(between: p) }
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bones.path = path
        CATransaction.commit()
    }
}
