import AppKit
import QuartzCore
import SwiftUI

// The moving backdrop. Its scene is BackdropPainter's, built from Core Animation layers and emitters whose animations the window server plays:
// a frame costs AetherNX nothing. Drawing the scene in a SwiftUI Canvas every frame cost more than a whole core on an M-series Mac, because each
// frame laid out the whole window again. BackdropPainter still draws the scene when it stands still (animations off, Reduce Motion, the swatches).

/// The theme's lights and motif, moving. `running` false holds the scene where it is (the window is not in front).
struct MovingBackdrop: NSViewRepresentable {
    let theme: Theme
    let dark: Bool
    let running: Bool

    func makeNSView(context: Context) -> BackdropLayerView { BackdropLayerView() }

    func updateNSView(_ view: BackdropLayerView, context: Context) {
        view.scene = BackdropLayerView.Scene(theme: theme, dark: dark)
        view.running = running
    }
}

final class BackdropLayerView: NSView {
    struct Scene: Equatable {
        var theme: Theme
        var dark: Bool
    }

    var scene: Scene? {
        didSet { if scene != oldValue { rebuild() } }
    }

    var running = true {
        didSet { if running != oldValue { applyRunning() } }
    }

    /// Holds the scene's layers, with the origin at the top left like BackdropPainter's.
    private let root = CALayer()
    private var builtSize = CGSize.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        root.isGeometryFlipped = true
        root.masksToBounds = true
        layer?.addSublayer(root)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        if bounds.size != builtSize { rebuild() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        rebuild()
    }

    private func rebuild() {
        guard let scene, bounds.width > 1, bounds.height > 1 else { return }
        builtSize = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.frame = bounds
        root.sublayers = nil
        // Start the scene from the clock the root keeps, paused or not
        let now = root.convertTime(CACurrentMediaTime(), from: nil)
        BackdropLayers(scene: scene, size: bounds.size, scale: window?.backingScaleFactor ?? 2, now: now).build(into: root)
        CATransaction.commit()
        applyRunning()
    }

    /// Pauses and resumes every animation below the root where it is (Technical Q&A QA1673).
    private func applyRunning() {
        if running, root.speed == 0 {
            let pausedAt = root.timeOffset
            root.speed = 1
            root.timeOffset = 0
            root.beginTime = 0
            root.beginTime = root.convertTime(CACurrentMediaTime(), from: nil) - pausedAt
        } else if !running, root.speed != 0 {
            let pausedAt = root.convertTime(CACurrentMediaTime(), from: nil)
            root.speed = 0
            root.timeOffset = pausedAt
        }
    }
}

/// Builds a theme's moving scene: the lights, then the motif.
private struct BackdropLayers {
    let scene: BackdropLayerView.Scene
    let size: CGSize
    let scale: CGFloat
    /// The root's time when the scene starts.
    let now: CFTimeInterval

    private var palette: Theme.Palette { scene.theme.palette(dark: scene.dark) }
    private var dark: Bool { scene.dark }
    private var w: Double { size.width }
    private var h: Double { size.height }
    private func random(_ index: Int, _ channel: Int) -> Double { BackdropPainter.random(index, channel) }

    func build(into root: CALayer) {
        lights(into: root)
        switch scene.theme.motif {
        case .stars: stars(into: root); shootingStars(into: root)
        case .grid: grid(into: root)
        case .petals: petals(into: root)
        case .bubbles: rays(into: root); bubbles(into: root)
        case .sparks: sparks(into: root)
        case .fireflies: fireflies(into: root)
        case .none: break
        }
    }

    // MARK: Lights

    private func lights(into root: CALayer) {
        let reach = max(w, h)
        // As BackdropPainter.lights: where each light rests, how far it wanders, its size and period
        let rests: [(x: Double, y: Double, dx: Double, dy: Double, r: Double, period: Double)] = [
            (0.18, 0.12, 0.16, 0.11, 0.62, 36), (0.86, 0.30, 0.12, 0.16, 0.55, 45), (0.48, 0.95, 0.22, 0.08, 0.70, 53),
        ]
        for (i, color) in palette.lights.enumerated() where i < rests.count {
            let rest = rests[i]
            let radius = reach * rest.r
            let light = CAGradientLayer()
            light.type = .radial
            light.colors = [cg(color), cg(color.opacity(0))]
            light.startPoint = CGPoint(x: 0.5, y: 0.5)
            light.endPoint = CGPoint(x: 1, y: 1)
            light.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
            light.position = CGPoint(x: w * rest.x, y: h * rest.y)
            light.add(wave("position.x", around: w * rest.x, by: w * rest.dx, period: rest.period, phase: Double(i)), forKey: "x")
            light.add(wave("position.y", around: h * rest.y, by: h * rest.dy, period: rest.period / 0.8, phase: Double(i) * 2 + .pi / 2), forKey: "y")
            root.addSublayer(light)
        }
    }

    // MARK: Aether

    private func stars(into root: CALayer) {
        let count = dark ? 140 : 46
        let groups = 8
        // Stars twinkle in groups that keep different times; within a group, dim and bright ones
        var paths = [[CGMutablePath]](repeating: [CGMutablePath(), CGMutablePath()], count: groups)
        for g in 0..<groups { paths[g] = [CGMutablePath(), CGMutablePath()] }
        for i in 0..<count {
            let x = random(i, 1) * w, y = random(i, 2) * h * (dark ? 1 : 0.8)
            let radius = 0.5 + random(i, 5) * (dark ? 1.3 : 1.0)
            paths[i % groups][random(i, 6) < 0.5 ? 0 : 1].addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
            if i % 23 == 0 { cross(at: CGPoint(x: x, y: y), arm: radius * 5, index: i, into: root) }
        }
        let low = dark ? 0.25 : 0.12, high = dark ? 0.85 : 0.42
        for g in 0..<groups {
            for (b, path) in paths[g].enumerated() {
                let layer = CAShapeLayer()
                layer.contentsScale = scale
                layer.frame = CGRect(origin: .zero, size: size)
                layer.path = path
                layer.fillColor = cg(palette.motif.opacity(b == 0 ? 0.55 : 1))
                layer.opacity = Float(high)
                layer.add(wave("opacity", around: (low + high) / 2, by: (high - low) / 2, period: 2.5 + Double(g) * 0.9, phase: Double(g) * 1.7), forKey: "twinkle")
                root.addSublayer(layer)
            }
        }
    }

    /// A bright star's cross of light, growing and shrinking as it twinkles.
    private func cross(at point: CGPoint, arm: Double, index: Int, into root: CALayer) {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -arm, y: 0)); path.addLine(to: CGPoint(x: arm, y: 0))
        path.move(to: CGPoint(x: 0, y: -arm)); path.addLine(to: CGPoint(x: 0, y: arm))
        let layer = CAShapeLayer()
        layer.contentsScale = scale
        layer.path = path
        layer.position = point
        layer.strokeColor = cg(palette.motif.opacity(dark ? 0.5 : 0.25))
        layer.lineWidth = 0.6
        let period = 2.5 + random(index, 3) * 6
        layer.add(wave("transform.scale", around: 0.55, by: 0.45, period: period, phase: random(index, 4) * 6.28), forKey: "grow")
        layer.add(wave("opacity", around: 0.6, by: 0.4, period: period, phase: random(index, 4) * 6.28), forKey: "fade")
        root.addSublayer(layer)
    }

    /// Now and then a star crosses the sky: three of them, on periods that rarely meet.
    private func shootingStars(into root: CALayer) {
        let alpha = dark ? 0.9 : 0.5
        for (k, period) in [7.0, 11.0, 17.0].enumerated() {
            let start = CGPoint(x: w * (0.05 + 0.6 * random(k, 11)), y: h * (0.04 + 0.3 * random(k, 12)))
            let angle = 0.35 + 0.25 * random(k, 13)
            let distance = w * 0.4
            // A container turned along the path; the streak runs along its x axis
            let track = CALayer()
            track.position = start
            track.setAffineTransform(CGAffineTransform(rotationAngle: angle))
            let streak = CAGradientLayer()
            streak.colors = [cg(palette.motif.opacity(0)), cg(palette.motif.opacity(alpha))]
            streak.startPoint = CGPoint(x: 0, y: 0.5)
            streak.endPoint = CGPoint(x: 1, y: 0.5)
            streak.anchorPoint = CGPoint(x: 1, y: 0.5)
            streak.bounds = CGRect(x: 0, y: 0, width: 150, height: 1.6)
            streak.cornerRadius = 0.8
            streak.opacity = 0
            let head = CALayer()
            head.backgroundColor = cg(palette.motif.opacity(alpha))
            head.frame = CGRect(x: 150 - 3, y: -1, width: 3.6, height: 3.6)
            head.cornerRadius = 1.8
            streak.addSublayer(head)
            track.addSublayer(streak)

            let visible = 0.16
            let move = CAKeyframeAnimation(keyPath: "position.x")
            move.values = [0, distance, distance]
            move.keyTimes = [0, NSNumber(value: visible), 1]
            let tail = CAKeyframeAnimation(keyPath: "bounds.size.width")
            tail.values = [0, 150, 150]
            tail.keyTimes = [0, NSNumber(value: visible / 3), 1]
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 0, 0]
            fade.keyTimes = [0, NSNumber(value: visible / 2), NSNumber(value: visible), 1]
            let group = CAAnimationGroup()
            group.animations = [move, tail, fade]
            group.duration = period
            group.repeatCount = .infinity
            group.beginTime = now + 2 + Double(k) * 3
            streak.add(group, forKey: "fly")
            root.addSublayer(track)
        }
    }

    // MARK: Arcade

    private func grid(into root: CALayer) {
        let horizon = h * 0.64
        let strength = dark ? 0.55 : 0.32
        // The glow of the horizon
        let band = CAGradientLayer()
        band.frame = CGRect(x: 0, y: horizon - h * 0.12, width: w, height: h * 0.24)
        band.colors = [cg(palette.motif.opacity(0)), cg(palette.motif.opacity(dark ? 0.22 : 0.12)), cg(palette.motif.opacity(0))]
        root.addSublayer(band)
        // Lines into the distance, meeting at the middle of the horizon, fading towards it
        let rays = CGMutablePath()
        let columns = 24
        for c in 0...columns {
            let spread = (Double(c) / Double(columns) - 0.5) * w * 3.2
            rays.move(to: CGPoint(x: w / 2, y: horizon)); rays.addLine(to: CGPoint(x: w / 2 + spread, y: h))
        }
        let fan = CAShapeLayer()
        fan.contentsScale = scale
        fan.frame = CGRect(origin: .zero, size: size)
        fan.path = rays
        fan.strokeColor = cg(palette.motif.opacity(strength * 0.8))
        fan.lineWidth = 0.8
        let fanMask = CAGradientLayer()
        fanMask.frame = fan.bounds
        fanMask.colors = [NSColor.clear.cgColor, NSColor.clear.cgColor, NSColor.white.cgColor]
        fanMask.locations = [0, NSNumber(value: horizon / h), 1]
        fan.mask = fanMask
        root.addSublayer(fan)
        // Lines across, coming towards the viewer: each runs from its place to the next one's, and the next takes over
        let rows = 16
        let period = 1 / 0.18
        let line = CGMutablePath()
        line.move(to: .zero); line.addLine(to: CGPoint(x: w, y: 0))
        for k in 0..<rows {
            let samples = 12
            let zs = (0...samples).map { (Double(k) + Double($0) / Double(samples)) / Double(rows) }
            let row = CAShapeLayer()
            row.contentsScale = scale
            row.path = line
            row.frame = CGRect(x: 0, y: 0, width: w, height: 0)
            row.strokeColor = cg(palette.motif)
            row.position = CGPoint(x: w / 2, y: horizon + (h - horizon) * pow(zs[0], 2.4))
            row.opacity = Float(strength * zs[0])
            row.lineWidth = 0.6 + zs[0]
            let move = CAKeyframeAnimation(keyPath: "position.y")
            move.values = zs.map { horizon + (h - horizon) * pow($0, 2.4) }
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = zs.map { strength * $0 }
            let thicken = CAKeyframeAnimation(keyPath: "lineWidth")
            thicken.values = zs.map { 0.6 + $0 }
            let group = CAAnimationGroup()
            group.animations = [move, fade, thicken]
            group.duration = period
            group.repeatCount = .infinity
            row.add(group, forKey: "travel")
            root.addSublayer(row)
        }
    }

    // MARK: Sakura, Lagoon, Ember: emitters

    /// An emitter along a line across the window, and a second one that scatters particles over the whole window for a moment at the start,
    /// so the scene does not begin empty. Here an emitter's angle counts from straight up, clockwise: 0 up, π/2 right, π down.
    private func emitter(at y: Double, cell: CAEmitterCell) -> CALayer {
        let layers = CALayer()
        layers.frame = CGRect(origin: .zero, size: size)
        let line = CAEmitterLayer()
        line.frame = layers.bounds
        line.emitterShape = .line
        line.emitterPosition = CGPoint(x: w / 2, y: y)
        line.emitterSize = CGSize(width: w * 1.1, height: 1)
        line.emitterCells = [cell]
        line.renderMode = .unordered
        layers.addSublayer(line)

        let seed = CAEmitterCell()
        seed.contents = cell.contents
        seed.contentsScale = cell.contentsScale
        seed.color = cell.color
        seed.alphaRange = cell.alphaRange
        seed.velocity = cell.velocity
        seed.velocityRange = cell.velocityRange
        seed.emissionLongitude = cell.emissionLongitude
        seed.emissionRange = cell.emissionRange
        seed.xAcceleration = cell.xAcceleration
        seed.spin = cell.spin
        seed.spinRange = cell.spinRange
        seed.scale = cell.scale
        seed.scaleRange = cell.scaleRange
        // As many as the line keeps on screen, each with part of a life left, fading as it goes
        let moment = 0.25
        seed.birthRate = cell.birthRate * cell.lifetime / Float(moment) * 0.6
        seed.lifetime = cell.lifetime / 2
        seed.lifetimeRange = cell.lifetime / 2
        seed.alphaSpeed = min(cell.alphaSpeed, -1 / cell.lifetime)
        seed.beginTime = now
        seed.duration = moment
        let scatter = CAEmitterLayer()
        scatter.frame = layers.bounds
        scatter.emitterShape = .rectangle
        scatter.emitterPosition = CGPoint(x: w / 2, y: h / 2)
        scatter.emitterSize = size
        scatter.emitterCells = [seed]
        scatter.renderMode = .unordered
        layers.addSublayer(scatter)
        return layers
    }

    private func petals(into root: CALayer) {
        let cell = CAEmitterCell()
        cell.contents = image(width: 12, height: 7.2) { context, rect in
            context.setFillColor(cg(palette.motif))
            context.fillEllipse(in: rect)
        }
        cell.contentsScale = scale
        let speed = 25.0
        cell.lifetime = Float((h + 60) / 14)
        cell.birthRate = Float(30 / ((h + 60) / speed))
        cell.velocity = speed
        cell.velocityRange = 11
        cell.emissionLongitude = .pi
        cell.emissionRange = 0.25
        cell.xAcceleration = 3
        cell.spin = 0.9
        cell.spinRange = 1.4
        cell.scale = 1.1
        cell.scaleRange = 0.4
        cell.alphaRange = 0.15
        cell.color = cg(Color.white.opacity(dark ? 0.55 : 0.5))
        root.addSublayer(emitter(at: -30, cell: cell))
    }

    private func bubbles(into root: CALayer) {
        let radius = 7.5
        let cell = CAEmitterCell()
        cell.contents = image(width: radius * 2, height: radius * 2) { context, rect in
            context.setStrokeColor(cg(palette.motif))
            context.setLineWidth(0.8 * 2)
            context.strokeEllipse(in: rect.insetBy(dx: 0.8, dy: 0.8))
            context.setFillColor(cg(palette.motif.opacity(0.9)))
            context.fillEllipse(in: CGRect(x: rect.minX + rect.width * 0.28, y: rect.minY + rect.height * 0.22, width: rect.width * 0.2, height: rect.height * 0.2))
        }
        cell.contentsScale = scale
        let speed = 23.0
        let lifetime = (h + 40) / speed
        cell.lifetime = Float(lifetime)
        cell.lifetimeRange = Float(lifetime * 0.3)
        cell.birthRate = Float(34 / lifetime)
        cell.velocity = speed
        cell.velocityRange = 13
        cell.emissionLongitude = 0
        cell.emissionRange = 0.06
        cell.scale = 0.6
        cell.scaleRange = 0.4
        let alpha = dark ? 0.42 : 0.34
        cell.color = cg(Color.white.opacity(alpha))
        cell.alphaSpeed = Float(-alpha * 0.7 / lifetime)
        root.addSublayer(emitter(at: h + 20, cell: cell))
    }

    /// Light coming down through the water, swaying slowly.
    private func rays(into root: CALayer) {
        for i in 0..<5 {
            let x = w * (0.1 + 0.2 * Double(i) + 0.05 * random(i, 21))
            let width = 2 * (14 + 26 * random(i, 22)) + (70 + 90 * random(i, 23))
            let strength = dark ? 0.22 : 0.26
            let ray = CAGradientLayer()
            ray.colors = [cg(palette.motif.opacity(strength)), cg(palette.motif.opacity(0))]
            ray.anchorPoint = CGPoint(x: 0.5, y: 0)
            ray.bounds = CGRect(x: 0, y: 0, width: width, height: h * 0.9)
            ray.position = CGPoint(x: x, y: -10)
            // Soft sides instead of a blur
            let sides = CAGradientLayer()
            sides.frame = ray.bounds
            sides.startPoint = CGPoint(x: 0, y: 0.5)
            sides.endPoint = CGPoint(x: 1, y: 0.5)
            sides.colors = [NSColor.clear.cgColor, NSColor.white.cgColor, NSColor.clear.cgColor]
            ray.mask = sides
            ray.add(wave("transform.rotation.z", around: 0, by: 0.06, period: 2 * .pi / 0.18, phase: Double(i) * 1.3), forKey: "sway")
            ray.add(wave("opacity", around: 0.8, by: 0.2, period: 2 * .pi / 0.4, phase: Double(i) * 2.1), forKey: "shimmer")
            root.addSublayer(ray)
        }
    }

    private func sparks(into root: CALayer) {
        let radius = 2.1
        let cell = CAEmitterCell()
        // A spark with a short trail below it, since sparks rise
        cell.contents = image(width: radius * 2, height: radius * 9) { context, rect in
            let dot = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.width)
            context.setFillColor(cg(palette.motif.opacity(0.35)))
            context.fill(CGRect(x: rect.midX - rect.width * 0.25, y: dot.midY, width: rect.width * 0.5, height: rect.height - dot.height / 2))
            context.setFillColor(cg(palette.motif))
            context.fillEllipse(in: dot)
        }
        cell.contentsScale = scale
        let speed = 38.0
        let lifetime = h * 0.75 / speed
        cell.lifetime = Float(lifetime)
        cell.lifetimeRange = Float(lifetime * 0.4)
        cell.birthRate = Float(46 / lifetime)
        cell.velocity = speed
        cell.velocityRange = 20
        cell.emissionLongitude = 0
        cell.emissionRange = 0.12
        cell.scale = 0.7
        cell.scaleRange = 0.3
        let alpha = dark ? 0.9 : 0.6
        cell.color = cg(Color.white.opacity(alpha))
        cell.alphaSpeed = Float(-alpha / lifetime)
        root.addSublayer(emitter(at: h + 4, cell: cell))
    }

    // MARK: Grove

    private func fireflies(into root: CALayer) {
        for i in 0..<26 {
            let speed = 0.05 + random(i, 1) * 0.08
            let x = w * random(i, 2), y = h * (0.3 + 0.7 * random(i, 4))
            let glow = 10 + random(i, 8) * 8
            let fly = CALayer()
            fly.position = CGPoint(x: x, y: y)
            let halo = CAGradientLayer()
            halo.type = .radial
            halo.colors = [cg(palette.motif.opacity(dark ? 0.45 : 0.3)), cg(palette.motif.opacity(0))]
            halo.startPoint = CGPoint(x: 0.5, y: 0.5)
            halo.endPoint = CGPoint(x: 1, y: 1)
            halo.frame = CGRect(x: -glow, y: -glow, width: glow * 2, height: glow * 2)
            fly.addSublayer(halo)
            let core = CALayer()
            core.backgroundColor = cg(palette.motif.opacity(dark ? 0.95 : 0.7))
            core.frame = CGRect(x: -1.3, y: -1.3, width: 2.6, height: 2.6)
            core.cornerRadius = 1.3
            fly.addSublayer(core)
            fly.add(wave("position.x", around: x, by: w * 0.08, period: 1 / speed, phase: random(i, 3) * 6.28), forKey: "x")
            fly.add(wave("position.y", around: y, by: h * 0.06, period: 2 * .pi / (speed * 5), phase: random(i, 5) * 6.28 + .pi / 2), forKey: "y")
            // On, then dark for a while: the positive half of a sine
            let pulsePeriod = 2 * .pi / (0.5 + random(i, 6) * 0.7)
            let pulse = wave("opacity", around: 0, by: 1, period: pulsePeriod, phase: random(i, 7) * 6.28)
            pulse.values = pulse.values?.map { max(0, ($0 as? Double) ?? 0) }
            fly.add(pulse, forKey: "pulse")
            root.addSublayer(fly)
        }
    }

    // MARK: Helpers

    /// A sine around a value, as keyframes: `around + by * sin(2π t / period + phase)`.
    private func wave(_ keyPath: String, around center: Double, by amplitude: Double, period: Double, phase: Double) -> CAKeyframeAnimation {
        let steps = 24
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = (0...steps).map { center + amplitude * sin(2 * .pi * Double($0) / Double(steps) + phase) }
        animation.calculationMode = .cubic
        animation.duration = period
        animation.repeatCount = .infinity
        animation.beginTime = now
        return animation
    }

    private func cg(_ color: Color) -> CGColor { NSColor(color).cgColor }

    /// A small picture for an emitter, drawn at the screen's scale.
    private func image(width: Double, height: Double, draw: (CGContext, CGRect) -> Void) -> CGImage? {
        let pixelsWide = Int((width * scale).rounded(.up)), pixelsHigh = Int((height * scale).rounded(.up))
        guard let context = CGContext(data: nil, width: pixelsWide, height: pixelsHigh, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // The same top-left origin as the scene
        context.translateBy(x: 0, y: Double(pixelsHigh))
        context.scaleBy(x: scale, y: -scale)
        draw(context, CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
