import AppKit
import QuartzCore
import SwiftUI

/// The walk as a wheel, in the room beside the steps: nine dots on a ring, one per step. The wheel turns to bring the step on screen to the
/// top, the arc behind it grows, and the step's symbol, large in the middle, becomes the next one's: the same object from the first step
/// to the last. Decoration only (the rail says where the walk is): hidden from VoiceOver, never in the way of a click, and left out when the
/// window has no room for it.
struct SetupOrbit: View {
    let step: SetupStep
    let skin: SetupSkin
    let side: CGFloat
    @Environment(MotionGate.self) private var gate

    var body: some View {
        ZStack {
            SetupOrbitLayer(step: step.rawValue, accent: NSColor(skin.accent), line: NSColor(skin.text), dark: skin.dark, level: gate.level, running: gate.ambientRuns)
            Group {
                if step == .welcome {
                    BrandGlyph().fill(skin.brand)
                        .frame(width: side * 0.27, height: side * 0.27)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                } else {
                    Image(systemName: step.symbol)
                        .font(.system(size: side * 0.2, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(skin.accent)
                        .contentTransition(gate.level == .full ? .symbolEffect(.replace.downUp) : .opacity)
                        .transition(.opacity)
                }
            }
            .animation(gate.animation(.smooth(duration: SetupStage.changeWindow)), value: step)
        }
        .frame(width: side, height: side)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Where the wheel goes in a window: its side and its centre, right of the steps' column; nil when there is no room for it beside them.
    nonisolated static func place(in size: CGSize) -> (side: CGFloat, center: CGPoint)? {
        let margins: CGFloat = 144, column = SetupStage.columnWidth - margins
        let columnRight = max(72, (size.width - column) / 2) + 640
        let free = size.width - columnRight
        let side = min(420, free - 56, size.height - 320)
        guard side >= 240 else { return nil }
        return (side, CGPoint(x: columnRight + min(free, 560) / 2, y: size.height * 0.48))
    }
}

private struct SetupOrbitLayer: NSViewRepresentable {
    let step: Int
    let accent: NSColor
    let line: NSColor
    let dark: Bool
    let level: MotionGate.Level
    let running: Bool

    func makeNSView(context: Context) -> SetupOrbitView { SetupOrbitView() }

    func updateNSView(_ view: SetupOrbitView, context: Context) {
        view.scene = SetupOrbitView.Scene(accent: accent, line: line, dark: dark, moves: level == .full)
        view.running = running
        view.show(step, animated: level == .full)
    }
}

/// The wheel's layers. A step change is three animations the window server plays (the wheel's turn, the arc, the dots' colours); between the
/// steps a halo breathes, the wheel floats and three specks go round, only while the stage's ambient motion runs.
final class SetupOrbitView: AmbientLayerView {
    struct Scene: Equatable {
        var accent: NSColor
        var line: NSColor
        var dark: Bool
        var moves: Bool
    }

    var scene: Scene? {
        didSet { if scene != oldValue { rebuild() } }
    }

    private static let count = SetupStep.allCases.count
    private static let gap = 2 * CGFloat.pi / CGFloat(count)
    private var step = 0
    private var wheel: CALayer?
    private var arc: CAShapeLayer?
    private var dots: [CAShapeLayer] = []

    override func build(in root: CALayer, size: CGSize, now: CFTimeInterval) {
        wheel = nil
        arc = nil
        dots = []
        guard let scene else { return }
        let side = min(size.width, size.height), center = CGPoint(x: size.width / 2, y: size.height / 2), radius = side * 0.42
        root.masksToBounds = false
        let stage = CALayer()
        stage.frame = CGRect(origin: .zero, size: size)
        root.addSublayer(stage)

        let halo = AmbientBackdropView.glow(scene.accent, alpha: scene.dark ? 0.34 : 0.2, size: CGSize(width: side * 0.98, height: side * 0.98))
        halo.position = center
        stage.addSublayer(halo)

        // A plate under the symbol, then the inner ring, dashed
        let plate = Self.circle(center, side * 0.225, fill: scene.line.withAlphaComponent(scene.dark ? 0.07 : 0.05), stroke: scene.line.withAlphaComponent(0.16), width: 1)
        stage.addSublayer(plate)
        let inner = Self.circle(center, side * 0.315, fill: nil, stroke: scene.line.withAlphaComponent(0.2), width: 1)
        inner.lineDashPattern = [2, 7]
        inner.lineCap = .round
        stage.addSublayer(inner)

        // The wheel: its ring, the arc of the steps done, and a dot per step, the first at the top when it is not turned
        let wheel = CALayer()
        wheel.frame = CGRect(origin: .zero, size: size)
        stage.addSublayer(wheel)
        wheel.addSublayer(Self.circle(center, radius, fill: nil, stroke: scene.line.withAlphaComponent(0.18), width: 1.5))
        let arc = CAShapeLayer()
        let path = CGMutablePath()
        path.addArc(center: center, radius: radius, startAngle: -.pi / 2, endAngle: -.pi / 2 + 2 * .pi, clockwise: false)
        arc.path = path
        arc.fillColor = nil
        arc.strokeColor = scene.accent.cgColor
        arc.lineWidth = 3
        arc.lineCap = .round
        wheel.addSublayer(arc)
        for index in 0..<Self.count {
            let angle = -CGFloat.pi / 2 + CGFloat(index) * Self.gap
            let dot = Self.circle(.zero, side * 0.019, fill: scene.accent, stroke: scene.accent, width: 1.5)
            dot.position = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            wheel.addSublayer(dot)
            dots.append(dot)
        }
        self.wheel = wheel
        self.arc = arc
        place(step)
        guard scene.moves else { return }

        halo.add(Self.wave("opacity", around: 0.8, by: 0.2, period: 6, phase: 0, from: now), forKey: "breathe")
        halo.add(Self.wave("transform.scale", around: 1, by: 0.05, period: 6, phase: 0, from: now), forKey: "swell")
        stage.add(Self.wave("position.y", around: stage.position.y, by: side * 0.014, period: 7, phase: 1, from: now), forKey: "float")
        for (index, orbit) in [(radius: 0.315, period: 17.0, size: 0.011), (radius: 0.315, period: -26.0, size: 0.008), (radius: 0.475, period: 34.0, size: 0.009)].enumerated() {
            let carrier = CALayer()
            carrier.frame = CGRect(origin: .zero, size: size)
            let speck = Self.circle(.zero, side * orbit.size, fill: scene.accent, stroke: nil, width: 0)
            speck.position = CGPoint(x: center.x + side * orbit.radius, y: center.y)
            speck.opacity = index == 0 ? 1 : 0.65
            carrier.addSublayer(speck)
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            let start = Double(index) * 2.1
            turn.fromValue = start
            turn.toValue = start + (orbit.period > 0 ? 2 : -2) * Double.pi
            turn.duration = abs(orbit.period)
            turn.repeatCount = .infinity
            turn.beginTime = now
            turn.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            carrier.add(turn, forKey: "round")
            stage.addSublayer(carrier)
        }
    }

    /// The step on screen: the wheel turns to it over the time of a step's change and a little more, as something with weight does.
    func show(_ step: Int, animated: Bool) {
        guard step != self.step else { return }
        self.step = step
        CATransaction.begin()
        // Its own clock is the root's: held with it when the window is not seen, so nothing is played for nobody
        CATransaction.setDisableActions(!animated || !running)
        CATransaction.setAnimationDuration(0.7)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.3, 1.25, 0.5, 1))
        place(step)
        CATransaction.commit()
    }

    private func place(_ step: Int) {
        guard let scene, let wheel, let arc else { return }
        wheel.setValue(-CGFloat(step) * Self.gap, forKeyPath: "transform.rotation.z")
        arc.strokeEnd = CGFloat(step) / CGFloat(Self.count)
        for (index, dot) in dots.enumerated() {
            dot.fillColor = index <= step ? scene.accent.cgColor : scene.line.withAlphaComponent(0.001).cgColor
            dot.strokeColor = index <= step ? scene.accent.cgColor : scene.line.withAlphaComponent(0.4).cgColor
            dot.setValue(index == step ? 1.9 : 1, forKeyPath: "transform.scale")
        }
    }

    private static func circle(_ center: CGPoint, _ radius: CGFloat, fill: NSColor?, stroke: NSColor?, width: CGFloat) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.path = CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2), transform: nil)
        layer.fillColor = fill?.cgColor
        layer.strokeColor = stroke?.cgColor
        layer.lineWidth = width
        return layer
    }
}
