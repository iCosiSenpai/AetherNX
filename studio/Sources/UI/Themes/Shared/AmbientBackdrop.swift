import AppKit
import CoreImage
import QuartzCore
import SwiftUI

// The ambient light of the themes (AmbientLight): Core Animation layers the window server plays at 15–30 frames a second, so a frame costs
// the app nothing. Everything holds where it is when `running` is false (MotionGate.themeAmbientRuns: full motion, the window seen, AetherNX
// in front, no game running, some input lately). Nothing is drawn unless the setting asks for it. Every light is a small picture or a
// gradient the layers move, turn and fade: no filter, no mask, no redraw. Next-Gen Console's picture itself pans in ConsoleKit (`KenBurnsView`).

/// One theme's ambient light over its picture. `gain` is AmbientLight's strength (0.5 subtle, 1 full). `tint` is the picture's colours
/// (ArtworkTint), or nil while it is read or when it has none: the theme's own colours then.
struct AmbientBackdrop: NSViewRepresentable {
    let kind: ThemeMotion.Ambient
    let gain: CGFloat
    var tint: ArtworkTint?
    let running: Bool

    func makeNSView(context: Context) -> AmbientBackdropView { AmbientBackdropView() }

    func updateNSView(_ view: AmbientBackdropView, context: Context) {
        view.scene = AmbientBackdropView.Scene(kind: kind, gain: gain, tint: tint)
        view.running = running
    }
}

final class AmbientBackdropView: AmbientLayerView {
    struct Scene: Equatable {
        var kind: ThemeMotion.Ambient
        var gain: CGFloat
        var tint: ArtworkTint?
    }

    var scene: Scene? {
        didSet { if scene != oldValue { rebuild() } }
    }

    /// The light that leans towards the pointer, where the theme has one: moved here, without a SwiftUI update.
    private var pointerLight: CALayer?
    private var tracking: NSTrackingArea?

    override func build(in root: CALayer, size: CGSize, now: CFTimeInterval) {
        pointerLight = nil
        guard let scene, scene.gain > 0 else { return }
        switch scene.kind {
        case .bannerLight: addBannerLight(to: root, size: size, now: now, scene: scene)
        case .kenBurns: addStageLight(to: root, size: size, now: now, scene: scene)
        case .goldDust: addSpotlight(to: root, size: size, now: now, scene: scene)
        case .dappledLight: addDappledLight(to: root, size: size, now: now, scene: scene)
        }
    }

    // MARK: The four lights

    /// Apple Premium: a glow in the picture's colour that wanders over the banner's right, a clean band of light crossing it every eight
    /// seconds, and a soft reflection under the pointer.
    private func addBannerLight(to root: CALayer, size: CGSize, now: CFTimeInterval, scene: Scene) {
        let light = Self.light(scene.tint, fallback: NSColor(srgbRed: 0.55, green: 0.78, blue: 1, alpha: 1))
        addWanderer(to: root, color: light.vivid, alpha: 0.62 * scene.gain, size: CGSize(width: size.width * 0.85, height: size.height * 1.7),
                    at: CGPoint(x: size.width * 0.72, y: size.height * 0.3), by: CGSize(width: size.width * 0.13, height: size.height * 0.16), period: 14, breath: 7, now: now)
        root.addSublayer(Self.band(alpha: 0.34 * scene.gain, size: size, width: max(140, size.width * 0.22), angle: 0.32, seconds: 2.8, period: 8, delay: 1, now: now))
        addPointerLight(to: root, color: .white, alpha: 0.26 * scene.gain, diameter: size.height * 1.5)
    }

    /// Next-Gen Console: the picture's own colours as light in the air. Two glows wander, three beams fall from the right and sway, a band
    /// crosses the window, motes drift through it all, and a light follows the pointer. The title's side stays the darker one.
    private func addStageLight(to root: CALayer, size: CGSize, now: CFTimeInterval, scene: Scene) {
        let light = Self.light(scene.tint, fallback: NSColor(srgbRed: 0.35, green: 0.62, blue: 1, alpha: 1))
        addWanderer(to: root, color: light.vivid, alpha: 0.5 * scene.gain, size: CGSize(width: size.width * 0.85, height: size.height * 1.15),
                    at: CGPoint(x: size.width * 0.74, y: size.height * 0.34), by: CGSize(width: size.width * 0.13, height: size.height * 0.1), period: 16, breath: 8, now: now)
        addWanderer(to: root, color: light.dominant, alpha: 0.36 * scene.gain, size: CGSize(width: size.width * 0.8, height: size.height * 0.8),
                    at: CGPoint(x: size.width * 0.38, y: size.height * 0.92), by: CGSize(width: size.width * 0.16, height: size.height * 0.05), period: 22, breath: 11, now: now)
        let beams: [(x: CGFloat, width: CGFloat, angle: CGFloat, alpha: CGFloat, sway: Double, breath: Double)] = [
            (0.98, 0.16, 0.62, 0.30, 13, 6), (0.86, 0.10, 0.50, 0.24, 17, 9), (0.72, 0.13, 0.38, 0.18, 21, 7),
        ]
        for (index, beam) in beams.enumerated() {
            addBeam(to: root, color: light.vivid.blended(withFraction: 0.6, of: .white) ?? .white, alpha: beam.alpha * scene.gain,
                    size: CGSize(width: size.width * beam.width, height: size.height * 1.35), from: CGPoint(x: size.width * beam.x, y: -size.height * 0.12),
                    angle: beam.angle, swing: 0.07, period: beam.sway, breath: beam.breath, phase: Double(index) * 1.9, now: now)
        }
        root.addSublayer(Self.band(alpha: 0.17 * scene.gain, size: size, width: size.width * 0.2, angle: 0.3, seconds: 3, period: 10, delay: 1.5, now: now))
        addMotes(to: root, size: size, color: light.vivid.blended(withFraction: 0.65, of: .white) ?? .white, count: 40 * scene.gain, scale: 0.7, alpha: 0.6)
        addPointerLight(to: root, color: light.vivid.blended(withFraction: 0.5, of: .white) ?? .white, alpha: 0.2 * scene.gain, diameter: size.height * 0.9)
    }

    /// Luxury Gaming: a warm spotlight that sways over the card as in a showroom, gold dust floating up through it, and a glint of gold
    /// crossing the picture.
    private func addSpotlight(to root: CALayer, size: CGSize, now: CFTimeInterval, scene: Scene) {
        let gold = NSColor(srgbRed: 1, green: 0.82, blue: 0.5, alpha: 1)
        addWanderer(to: root, color: gold, alpha: 0.3 * scene.gain, size: CGSize(width: size.width * 0.95, height: size.height * 0.9),
                    at: CGPoint(x: size.width * 0.62, y: size.height * 0.2), by: CGSize(width: size.width * 0.1, height: size.height * 0.06), period: 17, breath: 8, now: now)
        for (index, beam) in [(x: 0.80, angle: 0.34, alpha: 0.42, period: 12.0), (x: 0.42, angle: -0.22, alpha: 0.28, period: 16.0)].enumerated() {
            addBeam(to: root, color: gold, alpha: beam.alpha * scene.gain, size: CGSize(width: size.width * 0.34, height: size.height * 1.15),
                    from: CGPoint(x: size.width * beam.x, y: -size.height * 0.1), angle: beam.angle, swing: 0.13, period: beam.period, breath: 7 + Double(index) * 3,
                    phase: Double(index) * 2.2, now: now)
        }
        root.addSublayer(Self.band(alpha: 0.2 * scene.gain, color: gold, size: size, width: size.width * 0.16, angle: 0.36, seconds: 3.2, period: 11, delay: 2, now: now))
        addMotes(to: root, size: size, color: gold, count: 46 * scene.gain, scale: 0.62, alpha: 0.8)
        addPointerLight(to: root, color: gold, alpha: 0.18 * scene.gain, diameter: size.height * 0.8)
    }

    /// Neo Japanese: sunlight through leaves. The leaves' soft shadows sway over the paper in two layers, a warm light breathes behind them,
    /// and a few petals fall across the hero.
    private func addDappledLight(to root: CALayer, size: CGSize, now: CFTimeInterval, scene: Scene) {
        addWanderer(to: root, color: NSColor(srgbRed: 1, green: 0.78, blue: 0.42, alpha: 1), alpha: 0.42 * scene.gain,
                    size: CGSize(width: size.width * 0.9, height: size.height * 1.4), at: CGPoint(x: size.width * 0.3, y: size.height * 0.2),
                    by: CGSize(width: size.width * 0.1, height: size.height * 0.1), period: 18, breath: 9, now: now)
        guard let leaves = Self.leaves else { return }
        let layers: [(width: CGFloat, x: CGFloat, y: CGFloat, alpha: CGFloat, travel: CGFloat, turn: Double, period: Double)] = [
            (1.15, 0.30, 0.22, 0.20, 0.035, 0.05, 9), (0.85, 0.80, 0.16, 0.15, 0.05, -0.07, 13),
        ]
        for (index, part) in layers.enumerated() {
            let shade = CALayer()
            shade.contents = leaves
            shade.opacity = Float(part.alpha * scene.gain)
            shade.bounds = CGRect(x: 0, y: 0, width: size.width * part.width, height: size.width * part.width * CGFloat(leaves.height) / CGFloat(leaves.width))
            shade.position = CGPoint(x: size.width * part.x, y: size.height * part.y)
            // Leaves in a light wind: a turn, a drift across and a smaller one down, each with its own time, so no two passes look the same
            shade.add(Self.wave("transform.rotation.z", around: 0, by: part.turn, period: part.period, phase: Double(index), from: now), forKey: "turn")
            shade.add(Self.wave("position.x", around: shade.position.x, by: size.width * part.travel, period: part.period * 1.37, phase: Double(index) * 2, from: now), forKey: "across")
            shade.add(Self.wave("position.y", around: shade.position.y, by: size.height * part.travel, period: part.period * 0.81, phase: Double(index) + 1, from: now), forKey: "down")
            root.addSublayer(shade)
        }
        // The hero ends where its rules do: the light gives way to the paper before its left and right edges, so it never looks cut out
        for (x, from, to) in [(CGFloat(0), CGFloat(0), CGFloat(1)), (size.width - Self.paperEdge, 1, 0)] {
            let edge = CAGradientLayer()
            let paper = NSColor(NeoPalette.paper)
            edge.colors = [1, 0.62, 0.2, 0].map { paper.withAlphaComponent($0).cgColor }
            edge.locations = [0, 0.3, 0.7, 1]
            edge.startPoint = CGPoint(x: from, y: 0.5)
            edge.endPoint = CGPoint(x: to, y: 0.5)
            edge.frame = CGRect(x: x, y: 0, width: Self.paperEdge, height: size.height)
            root.addSublayer(edge)
        }
        addPetals(to: root, size: size, count: 9 * scene.gain)
    }

    private static let paperEdge: CGFloat = 90

    // MARK: The pieces

    /// The two colours a light is made of: the picture's vivid and dominant ones, raised until they read as light on a dark ground.
    static func light(_ tint: ArtworkTint?, fallback: NSColor) -> (vivid: NSColor, dominant: NSColor) {
        func lit(_ color: NSColor) -> NSColor {
            guard let rgb = color.usingColorSpace(.sRGB) else { return fallback }
            let hue = rgb.hueComponent, saturation = rgb.saturationComponent
            // A grey picture gives white light; a coloured one keeps its hue at full brightness, never so saturated that it looks painted on
            return NSColor(colorSpace: .sRGB, hue: hue, saturation: saturation < 0.12 ? saturation : min(0.72, max(0.42, saturation)), brightness: 1, alpha: 1)
        }
        guard let tint else { return (fallback, fallback) }
        return (lit(tint.vivid.color), lit(tint.dominant.color))
    }

    /// A soft radial light: `color` at its centre, fading to nothing at the edge of `size`.
    static func glow(_ color: NSColor, alpha: CGFloat, size: CGSize) -> CAGradientLayer {
        let layer = CAGradientLayer()
        layer.type = .radial
        layer.colors = [1, 0.62, 0.22, 0].map { color.withAlphaComponent(alpha * $0).cgColor }
        layer.locations = [0, 0.3, 0.65, 1]
        layer.startPoint = CGPoint(x: 0.5, y: 0.5)
        layer.endPoint = CGPoint(x: 1, y: 1)
        layer.bounds = CGRect(origin: .zero, size: size)
        return layer
    }

    /// A glow that wanders around `at` and breathes: it travels as far as `by` on each side, across and down at different times.
    private func addWanderer(to root: CALayer, color: NSColor, alpha: CGFloat, size: CGSize, at: CGPoint, by: CGSize, period: Double, breath: Double, now: CFTimeInterval) {
        let glow = Self.glow(color, alpha: alpha, size: size)
        glow.position = at
        glow.add(Self.wave("position.x", around: at.x, by: by.width, period: period, phase: 0, from: now), forKey: "across")
        glow.add(Self.wave("position.y", around: at.y, by: by.height, period: period * 1.3, phase: 1.1, from: now), forKey: "down")
        glow.add(Self.wave("opacity", around: 0.76, by: 0.24, period: breath, phase: 0.4, from: now), forKey: "breathe")
        root.addSublayer(glow)
    }

    /// A beam of light from a point above the picture, hanging from its top, that swings and breathes.
    private func addBeam(to root: CALayer, color: NSColor, alpha: CGFloat, size: CGSize, from: CGPoint, angle: CGFloat, swing: Double, period: Double, breath: Double,
                         phase: Double, now: CFTimeInterval) {
        guard let picture = Self.beam(color) else { return }
        let beam = CALayer()
        beam.contents = picture
        beam.bounds = CGRect(origin: .zero, size: size)
        beam.anchorPoint = CGPoint(x: 0.5, y: 0)
        beam.position = from
        beam.opacity = Float(alpha)
        beam.setValue(angle, forKeyPath: "transform.rotation.z")
        beam.add(Self.wave("transform.rotation.z", around: angle, by: swing, period: period, phase: phase, from: now), forKey: "swing")
        beam.add(Self.wave("opacity", around: alpha * 0.72, by: alpha * 0.28, period: breath, phase: phase, from: now), forKey: "breathe")
        root.addSublayer(beam)
    }

    /// One band of light crossing the picture from left to right in `seconds`, every `period` seconds, first after `delay`; out of sight between.
    static func band(alpha: CGFloat, color: NSColor = .white, size: CGSize, width: CGFloat, angle: CGFloat, seconds: Double, period: Double, delay: Double, now: CFTimeInterval) -> CALayer {
        let band = CAGradientLayer()
        band.colors = [0, 0.35, 1, 0.35, 0].map { color.withAlphaComponent(alpha * $0).cgColor }
        band.locations = [0, 0.3, 0.5, 0.7, 1]
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        // Long enough to cross the whole height at its angle, and starting clear of the left edge
        let height = size.height / cos(angle) + width * sin(angle)
        let clear = width / 2 + size.height * tan(angle) / 2 + 8
        band.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        band.position = CGPoint(x: -clear, y: size.height / 2)
        band.setAffineTransform(CGAffineTransform(rotationAngle: angle))
        let sweep = CAKeyframeAnimation(keyPath: "position.x")
        sweep.values = [-clear, size.width + clear, size.width + clear]
        sweep.keyTimes = [0, NSNumber(value: seconds / period), 1]
        sweep.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .linear)]
        sweep.duration = period
        sweep.repeatCount = .infinity
        sweep.beginTime = now + delay
        sweep.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 60)   // it moves fast: 30 frames a second would show steps
        band.add(sweep, forKey: "band")
        return band
    }

    /// Specks of light floating up, about `count` at a time, each fading in, twinkling by its own size and fading out. They are there from the
    /// first frame: an emitter with no begin time of its own has been running all along.
    private func addMotes(to root: CALayer, size: CGSize, color: NSColor, count: CGFloat, scale: CGFloat, alpha: CGFloat) {
        let lifetime: CGFloat = 11
        let mote = CAEmitterCell()
        mote.name = "mote"
        mote.contents = Self.image(width: 14, height: 14, scale: backingScale) { context, rect in
            let colors = [1, 0.75, 0.16, 0].map { NSColor.white.withAlphaComponent($0).cgColor } as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 0.18, 0.42, 1]) {
                context.drawRadialGradient(gradient, startCenter: CGPoint(x: rect.midX, y: rect.midY), startRadius: 0,
                                           endCenter: CGPoint(x: rect.midX, y: rect.midY), endRadius: rect.width / 2, options: [])
            }
        }
        mote.contentsScale = backingScale
        mote.color = color.withAlphaComponent(alpha).cgColor
        mote.alphaRange = Float(alpha * 0.5)
        mote.alphaSpeed = -Float(alpha / lifetime)
        mote.birthRate = Float(count / lifetime)
        mote.lifetime = Float(lifetime)
        mote.lifetimeRange = 3
        mote.velocity = 14
        mote.velocityRange = 9
        mote.emissionLongitude = -.pi / 2   // up: the root's origin is at the top left
        mote.emissionRange = .pi / 3
        mote.xAcceleration = 0.8
        mote.scale = scale
        mote.scaleRange = scale * 0.7
        let field = CAEmitterLayer()
        field.frame = CGRect(origin: .zero, size: size)
        field.emitterShape = .rectangle
        field.emitterMode = .volume
        field.emitterPosition = CGPoint(x: size.width / 2, y: size.height * 0.55)
        field.emitterSize = CGSize(width: size.width, height: size.height * 0.9)
        field.emitterCells = [mote]
        field.renderMode = .additive
        root.addSublayer(field)
    }

    /// Petals crossing the hero as they fall, about `count` at a time.
    private func addPetals(to root: CALayer, size: CGSize, count: CGFloat) {
        let speed: CGFloat = 34
        let lifetime = max(8, size.height / speed + 4)
        let cells = [1.25, 0.9].enumerated().map { index, scale in
            let petal = CAEmitterCell()
            petal.name = "petal\(index)"
            petal.contents = Self.petal(scale: backingScale)
            petal.contentsScale = backingScale
            petal.birthRate = Float(count / lifetime / 2)
            petal.lifetime = Float(lifetime)
            petal.velocity = speed * scale
            petal.velocityRange = 10
            petal.emissionLongitude = .pi / 2 + 0.35   // down and to the left, as the wind takes them
            petal.emissionRange = .pi / 9
            petal.xAcceleration = index == 0 ? 1.6 : -1.2
            petal.spin = index == 0 ? 0.9 : -0.7
            petal.spinRange = 1.1
            petal.scale = scale
            petal.scaleRange = 0.25
            petal.alphaRange = 0.25
            return petal
        }
        let fall = CAEmitterLayer()
        fall.frame = CGRect(origin: .zero, size: size)
        fall.emitterShape = .line
        fall.emitterMode = .surface
        fall.emitterPosition = CGPoint(x: size.width * 0.55, y: -14)
        fall.emitterSize = CGSize(width: size.width * 1.1, height: 1)
        fall.emitterCells = cells
        root.addSublayer(fall)
    }

    // MARK: The pointer

    private func addPointerLight(to root: CALayer, color: NSColor, alpha: CGFloat, diameter: CGFloat) {
        let light = Self.glow(color, alpha: alpha, size: CGSize(width: diameter, height: diameter))
        light.position = CGPoint(x: root.bounds.midX, y: root.bounds.midY)
        light.opacity = 0   // seen only while the pointer is over the picture
        root.addSublayer(light)
        pointerLight = light
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) { movePointerLight(event, visible: true) }
    override func mouseEntered(with event: NSEvent) { movePointerLight(event, visible: true) }
    override func mouseExited(with event: NSEvent) { movePointerLight(event, visible: false) }

    /// The light follows with a little delay, as a reflection does: one property of one layer, animated by the window server. Not while the
    /// scene holds still (reduced motion, a game in front): the root's clock is stopped then.
    private func movePointerLight(_ event: NSEvent, visible: Bool) {
        guard let pointerLight, running || !visible else { return }
        let point = convert(event.locationInWindow, from: nil)
        CATransaction.begin()
        CATransaction.setAnimationDuration(visible ? 0.45 : 0.9)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        if visible { pointerLight.position = CGPoint(x: point.x, y: isFlipped ? point.y : bounds.height - point.y) }
        pointerLight.opacity = visible ? 1 : 0
        CATransaction.commit()
    }

    // MARK: The pictures, drawn once

    /// A beam: bright at the top, gone at the bottom, soft on both sides and a little wider as it falls.
    static func beam(_ color: NSColor) -> CGImage? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        let key = String(format: "%.2f %.2f %.2f", rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
        if let known = beams[key] { return known }
        let width = 96, height = 256
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            let down = Double(row) / Double(height - 1)
            let half = 0.16 + 0.30 * down   // half the beam's width, of the picture's
            let strength = pow(1 - down, 1.25) * min(1, down * 8 + 0.2)
            for column in 0..<width {
                let across = (Double(column) / Double(width - 1) - 0.5) / half
                let alpha = strength * exp(-across * across * 2.4)
                let index = (row * width + column) * 4
                bytes[index] = UInt8(alpha * rgb.redComponent * 255)
                bytes[index + 1] = UInt8(alpha * rgb.greenComponent * 255)
                bytes[index + 2] = UInt8(alpha * rgb.blueComponent * 255)
                bytes[index + 3] = UInt8(alpha * 255)
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        if beams.count > 24 { beams.removeAll() }   // a colour per game looked at: a long evening of browsing keeps only the last ones
        beams[key] = image
        return image
    }

    private static var beams: [String: CGImage] = [:]

    /// The shadow of a branch in leaf, out of focus as a shadow from far away is: branches with their leaves, blurred.
    static let leaves: CGImage? = {
        let size = CGSize(width: 900, height: 560)
        guard let sharp = image(width: size.width, height: size.height, scale: 1, draw: { context, _ in
            var random = SeededRandom(state: 0x5EED)
            context.setFillColor(NSColor(srgbRed: 0.16, green: 0.13, blue: 0.08, alpha: 1).cgColor)
            context.setStrokeColor(NSColor(srgbRed: 0.16, green: 0.13, blue: 0.08, alpha: 1).cgColor)
            for _ in 0..<9 {
                var point = CGPoint(x: random.next(in: 60...(size.width - 60)), y: random.next(in: 40...150))
                var angle = random.next(in: 0.2...(Double.pi - 0.2))
                context.setLineWidth(random.next(in: 3...6))
                for _ in 0..<13 {
                    let next = CGPoint(x: point.x + cos(angle) * 30, y: point.y + sin(angle) * 27)
                    context.move(to: point)
                    context.addLine(to: next)
                    context.strokePath()
                    for side in [-1.0, 1.0] {
                        let length = random.next(in: 26...46), turn = angle + side * random.next(in: 0.5...1.2)
                        context.saveGState()
                        context.translateBy(x: next.x, y: next.y)
                        context.rotate(by: turn)
                        context.fillEllipse(in: CGRect(x: 2, y: -length * 0.19, width: length, height: length * 0.38))
                        context.restoreGState()
                    }
                    point = next
                    angle += random.next(in: -0.34...0.34)
                }
            }
        }) else { return nil }
        let blurred = CIImage(cgImage: sharp).applyingGaussianBlur(sigma: 6)
        return CIContext().createCGImage(blurred, from: CGRect(origin: .zero, size: size))
    }()

    /// A petal: a drop with a notch, in the pink of a late cherry.
    private static func petal(scale: CGFloat) -> CGImage? {
        image(width: 16, height: 13, scale: scale) { context, rect in
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 1, y: rect.midY))
            path.addCurve(to: CGPoint(x: 14.5, y: 3), control1: CGPoint(x: 4, y: 0.5), control2: CGPoint(x: 10.5, y: -0.5))
            path.addLine(to: CGPoint(x: 12.4, y: rect.midY))
            path.addLine(to: CGPoint(x: 14.5, y: 10))
            path.addCurve(to: CGPoint(x: 1, y: rect.midY), control1: CGPoint(x: 10.5, y: 13.5), control2: CGPoint(x: 4, y: 12.5))
            path.closeSubpath()
            context.addPath(path)
            context.setFillColor(NSColor(srgbRed: 0.93, green: 0.58, blue: 0.6, alpha: 0.92).cgColor)
            context.fillPath()
        }
    }
}

/// The same numbers at each run (SplitMix64): the leaves' shadow is one picture, not a new one each time.
private struct SeededRandom {
    var state: UInt64

    mutating func next(in range: ClosedRange<Double>) -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return range.lowerBound + Double((z ^ (z >> 31)) >> 11) / Double(1 << 53) * (range.upperBound - range.lowerBound)
    }
}
