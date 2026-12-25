import CoreImage
import QuartzCore
import SwiftUI
import UIKit

// The light of the looks: each draws its own over the picture of the game it shows, as in AetherNX Studio (AmbientBackdrop.swift there, whose scenes
// these are, set for a phone). Core Animation layers that the system's render server plays at 15 to 30 frames a second, so a frame costs the app
// nothing: every light is a small picture or a gradient that moves, turns and fades, with no filter, no mask and no redraw.
// It holds still where it is, drawing nothing new, whenever `AmbientGate` or the look's motion says so: Reduce Motion or Motion not Full, Low Power Mode, a hot
// device, the app not in front, a sheet over the page, a game running, or a minute and a half without a touch.

/// Whether anything may move now, whatever the look: power, heat, and a person who is there.
@MainActor @Observable
final class AmbientGate {
    static let shared = AmbientGate()

    /// How long the light goes on after the last touch.
    static let staysAwake: Duration = .seconds(90)

    private(set) var isPowered = AmbientGate.power
    private(set) var isAwake = true
    @ObservationIgnored private var rest: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    var allows: Bool { isPowered && isAwake }

    private static var power: Bool {
        let info = ProcessInfo.processInfo
        return !info.isLowPowerModeEnabled && info.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
    }

    private init() {
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isPowered = Self.power }
            })
        }
        touched()
    }

    /// Someone looked at another game, scrolled, or came back to the page.
    func touched() {
        rest?.cancel()
        if !isAwake { isAwake = true }
        rest = Task { [weak self] in
            try? await Task.sleep(for: Self.staysAwake)
            guard !Task.isCancelled else { return }
            self?.isAwake = false
        }
    }
}

extension EnvironmentValues {
    /// Something covers the page (a sheet, a game): its light holds still.
    @Entry var ambientHeld = false
}

/// The light of the look on screen, over a game's picture. `active` false for one that is beside the current one: it is not drawn at all.
struct AmbientLight: View {
    var game: GameFolder?
    var gain: CGFloat = 1
    var active = true
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @Environment(\.ambientHeld) private var held
    @Environment(\.scenePhase) private var phase
    @State private var isShown = false

    var body: some View {
        let gate = AmbientGate.shared
        ZStack {
            if active {
                AmbientBackdrop(scene: .init(theme: palette.theme, gain: gain, tint: Artwork.tint(game?.iconURL)),
                                running: isShown && !held && phase == .active && motion.level == .full && gate.allows)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { isShown = true; gate.touched() }
        .onDisappear { isShown = false }
    }
}

/// The picture of a game that pans and grows very slowly, for a page the picture fills (Next-Gen Console).
struct PanningPicture: View {
    let game: GameFolder
    @Environment(\.motion) private var motion
    @Environment(\.ambientHeld) private var held
    @Environment(\.scenePhase) private var phase
    @State private var isShown = false

    var body: some View {
        Group {
            if let url = game.iconURL, let image = Artwork.image(url, pixels: 1024)?.cgImage {
                PanningLayer(image: image, running: isShown && !held && phase == .active && motion.level == .full && AmbientGate.shared.allows)
            } else {
                GameIcon.ground(of: game)
            }
        }
        .accessibilityHidden(true)
        .onAppear { isShown = true }
        .onDisappear { isShown = false }
    }
}

private struct PanningLayer: UIViewRepresentable {
    let image: CGImage
    let running: Bool

    func makeUIView(context: Context) -> PanningLayerView { PanningLayerView() }

    func updateUIView(_ view: PanningLayerView, context: Context) {
        view.image = image
        view.running = running
    }
}

private final class PanningLayerView: AmbientLayerView {
    var image: CGImage? {
        didSet { if image !== oldValue { rebuild() } }
    }

    override func build(in root: CALayer, size: CGSize, now: CFTimeInterval) {
        let picture = CALayer()
        picture.contents = image
        picture.contentsGravity = .resizeAspectFill
        picture.bounds = CGRect(origin: .zero, size: size)
        picture.position = CGPoint(x: size.width / 2, y: size.height / 2)
        picture.setAffineTransform(CGAffineTransform(scaleX: 1.07, y: 1.07))
        // Never closer to an edge than the picture's own growth: at its smallest it still covers the view
        picture.add(Self.wave("transform.scale", around: 1.09, by: 0.04, period: 26, phase: -.pi / 2, from: now), forKey: "grow")
        picture.add(Self.wave("position.x", around: size.width / 2, by: size.width * 0.018, period: 34, phase: 0, from: now), forKey: "across")
        root.addSublayer(picture)
    }
}

private struct AmbientBackdrop: UIViewRepresentable {
    let scene: AmbientBackdropView.Scene
    let running: Bool

    func makeUIView(context: Context) -> AmbientBackdropView { AmbientBackdropView() }

    func updateUIView(_ view: AmbientBackdropView, context: Context) {
        view.scene = scene
        view.running = running
    }
}

/// A view whose layers are a scene that can hold still: its clock stops, and the render server has nothing to draw.
class AmbientLayerView: UIView {
    let root = CALayer()
    private var builtSize = CGSize.zero

    var running = false {
        didSet { if running != oldValue { applyRunning() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        root.masksToBounds = true
        layer.addSublayer(root)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != builtSize { rebuild() }
    }

    var backingScale: CGFloat { max(1, traitCollection.displayScale) }

    /// Builds the scene again (its size or what it shows changed).
    func rebuild() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        builtSize = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.frame = bounds
        root.sublayers = nil
        build(in: root, size: bounds.size, now: root.convertTime(CACurrentMediaTime(), from: nil))
        CATransaction.commit()
        applyRunning()
    }

    /// Adds the scene's layers to `root`. `now` is the root's time when the scene starts.
    func build(in root: CALayer, size: CGSize, now: CFTimeInterval) {}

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

    /// A sine around a value as keyframes, `around + by · sin(2π t / period + phase)`, at 15–30 frames a second: slow motion needs no more.
    static func wave(_ keyPath: String, around center: Double, by amplitude: Double, period: Double, phase: Double, from now: CFTimeInterval) -> CAKeyframeAnimation {
        let steps = 24
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = (0...steps).map { center + amplitude * sin(2 * .pi * Double($0) / Double(steps) + phase) }
        animation.calculationMode = .cubic
        animation.duration = period
        animation.repeatCount = .infinity
        animation.beginTime = now
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        animation.isRemovedOnCompletion = false   // iOS takes an endless animation off a layer when the app leaves the screen
        return animation
    }

    /// A small picture for an emitter, drawn at the screen's scale, with the origin at the top left.
    static func image(width: Double, height: Double, scale: CGFloat, draw: (CGContext, CGRect) -> Void) -> CGImage? {
        let pixelsWide = Int((width * scale).rounded(.up)), pixelsHigh = Int((height * scale).rounded(.up))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixelsWide, height: pixelsHigh, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: Double(pixelsHigh))
        context.scaleBy(x: scale, y: -scale)
        draw(context, CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}

private final class AmbientBackdropView: AmbientLayerView {
    struct Scene: Equatable {
        var theme: CompanionTheme
        var gain: CGFloat
        var tint: ArtworkTint?
    }

    var scene: Scene? {
        didSet { if scene != oldValue { rebuild() } }
    }

    override func build(in root: CALayer, size: CGSize, now: CFTimeInterval) {
        guard let scene, scene.gain > 0 else { return }
        switch scene.theme {
        case .applePremium: addBannerLight(to: root, size: size, now: now, scene: scene)
        case .nextGenConsole: addStageLight(to: root, size: size, now: now, scene: scene)
        case .luxuryGaming: addSpotlight(to: root, size: size, now: now, scene: scene)
        case .neoJapanese: addDappledLight(to: root, size: size, now: now, scene: scene)
        }
    }

    // MARK: The four lights

    /// Apple Premium: a glow in the picture's colour that wanders over the banner, and a clean band of light crossing it every eight seconds.
    private func addBannerLight(to root: CALayer, size: CGSize, now: CFTimeInterval, scene: Scene) {
        let light = Self.light(scene.tint, fallback: UIColor(red: 0.55, green: 0.78, blue: 1, alpha: 1))
        addWanderer(to: root, color: light.vivid, alpha: 0.5 * scene.gain, size: CGSize(width: size.width * 1.2, height: size.height),
                    at: CGPoint(x: size.width * 0.7, y: size.height * 0.2), by: CGSize(width: size.width * 0.2, height: size.height * 0.12), period: 14, breath: 7, now: now)
        root.addSublayer(Self.band(alpha: 0.36 * scene.gain, size: size, width: max(90, size.width * 0.3), angle: 0.32, seconds: 2.4, period: 8, delay: 1, now: now))
    }

    /// Next-Gen Console: the picture's own colours as light in the air. Two glows wander, three beams fall and sway, motes drift through them.
    private func addStageLight(to root: CALayer, size: CGSize, now: CFTimeInterval, scene: Scene) {
        let light = Self.light(scene.tint, fallback: UIColor(red: 0.35, green: 0.62, blue: 1, alpha: 1))
        let air = light.vivid.towardsWhite(0.6)
        addWanderer(to: root, color: light.vivid, alpha: 0.42 * scene.gain, size: CGSize(width: size.width * 1.4, height: size.height * 0.7),
                    at: CGPoint(x: size.width * 0.72, y: size.height * 0.2), by: CGSize(width: size.width * 0.2, height: size.height * 0.07), period: 16, breath: 8, now: now)
        addWanderer(to: root, color: light.dominant, alpha: 0.34 * scene.gain, size: CGSize(width: size.width * 1.3, height: size.height * 0.6),
                    at: CGPoint(x: size.width * 0.25, y: size.height * 0.85), by: CGSize(width: size.width * 0.22, height: size.height * 0.05), period: 22, breath: 11, now: now)
        let beams: [(x: CGFloat, width: CGFloat, angle: CGFloat, alpha: CGFloat, sway: Double, breath: Double)] = [
            (1.02, 0.42, 0.44, 0.34, 13, 6), (0.74, 0.26, 0.34, 0.26, 17, 9), (0.42, 0.34, 0.24, 0.18, 21, 7),
        ]
        for (index, beam) in beams.enumerated() {
            addBeam(to: root, color: air, alpha: beam.alpha * scene.gain, size: CGSize(width: size.width * beam.width, height: size.height * 0.95),
                    from: CGPoint(x: size.width * beam.x, y: -size.height * 0.06), angle: beam.angle, swing: 0.08, period: beam.sway, breath: beam.breath,
                    phase: Double(index) * 1.9, now: now)
        }
        addMotes(to: root, size: size, color: air, count: 22 * scene.gain, scale: 0.6, alpha: 0.6)
    }

    /// Luxury Gaming: a warm spotlight that sways over the piece as in a showroom, gold dust floating up through it, and a glint crossing the picture.
    private func addSpotlight(to root: CALayer, size: CGSize, now: CFTimeInterval, scene: Scene) {
        let gold = UIColor(red: 1, green: 0.82, blue: 0.5, alpha: 1)
        addWanderer(to: root, color: gold, alpha: 0.26 * scene.gain, size: CGSize(width: size.width * 1.2, height: size.height * 0.9),
                    at: CGPoint(x: size.width * 0.6, y: size.height * 0.24), by: CGSize(width: size.width * 0.14, height: size.height * 0.06), period: 17, breath: 8, now: now)
        for (index, beam) in [(x: 0.88, angle: 0.36, alpha: 0.44, period: 12.0), (x: 0.3, angle: -0.26, alpha: 0.3, period: 16.0)].enumerated() {
            addBeam(to: root, color: gold, alpha: beam.alpha * scene.gain, size: CGSize(width: size.width * 0.55, height: size.height * 1.15),
                    from: CGPoint(x: size.width * beam.x, y: -size.height * 0.1), angle: beam.angle, swing: 0.13, period: beam.period, breath: 7 + Double(index) * 3,
                    phase: Double(index) * 2.2, now: now)
        }
        root.addSublayer(Self.band(alpha: 0.2 * scene.gain, color: gold, size: size, width: size.width * 0.24, angle: 0.36, seconds: 3, period: 11, delay: 2, now: now))
        addMotes(to: root, size: size, color: gold, count: 26 * scene.gain, scale: 0.55, alpha: 0.85)
    }

    /// Neo Japanese: sunlight through leaves. The leaves' soft shadows sway over the paper in two layers, a warm light breathes behind them, and a few petals fall.
    private func addDappledLight(to root: CALayer, size: CGSize, now: CFTimeInterval, scene: Scene) {
        addWanderer(to: root, color: UIColor(red: 1, green: 0.78, blue: 0.42, alpha: 1), alpha: 0.4 * scene.gain,
                    size: CGSize(width: size.width * 1.3, height: size.height), at: CGPoint(x: size.width * 0.3, y: size.height * 0.2),
                    by: CGSize(width: size.width * 0.14, height: size.height * 0.08), period: 18, breath: 9, now: now)
        if let leaves = Self.leaves {
            let layers: [(width: CGFloat, x: CGFloat, y: CGFloat, alpha: CGFloat, travel: CGFloat, turn: Double, period: Double)] = [
                (1.9, 0.35, 0.16, 0.20, 0.05, 0.05, 9), (1.4, 0.85, 0.42, 0.13, 0.07, -0.07, 13),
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
                shade.add(Self.wave("position.y", around: shade.position.y, by: size.height * part.travel * 0.4, period: part.period * 0.81, phase: Double(index) + 1, from: now), forKey: "down")
                root.addSublayer(shade)
            }
        }
        addPetals(to: root, size: size, count: 8 * scene.gain)
    }

    // MARK: The pieces

    /// The two colours a light is made of: the picture's vivid and dominant ones, raised until they read as light on a dark ground.
    static func light(_ tint: ArtworkTint?, fallback: UIColor) -> (vivid: UIColor, dominant: UIColor) {
        func lit(_ color: UIColor) -> UIColor {
            var hue: CGFloat = 0, saturation: CGFloat = 0
            guard color.getHue(&hue, saturation: &saturation, brightness: nil, alpha: nil) else { return fallback }
            // A grey picture gives white light; a coloured one keeps its hue at full brightness, never so saturated that it looks painted on
            return UIColor(hue: hue, saturation: saturation < 0.12 ? saturation : min(0.72, max(0.42, saturation)), brightness: 1, alpha: 1)
        }
        guard let tint else { return (fallback, fallback) }
        return (lit(tint.vivid.uiColor), lit(tint.dominant.uiColor))
    }

    /// A soft radial light: `color` at its centre, fading to nothing at the edge of `size`.
    static func glow(_ color: UIColor, alpha: CGFloat, size: CGSize) -> CAGradientLayer {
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
    private func addWanderer(to root: CALayer, color: UIColor, alpha: CGFloat, size: CGSize, at: CGPoint, by: CGSize, period: Double, breath: Double, now: CFTimeInterval) {
        let glow = Self.glow(color, alpha: alpha, size: size)
        glow.position = at
        glow.add(Self.wave("position.x", around: at.x, by: by.width, period: period, phase: 0, from: now), forKey: "across")
        glow.add(Self.wave("position.y", around: at.y, by: by.height, period: period * 1.3, phase: 1.1, from: now), forKey: "down")
        glow.add(Self.wave("opacity", around: 0.76, by: 0.24, period: breath, phase: 0.4, from: now), forKey: "breathe")
        root.addSublayer(glow)
    }

    /// A beam of light from a point above the picture, hanging from its top, that swings and breathes.
    private func addBeam(to root: CALayer, color: UIColor, alpha: CGFloat, size: CGSize, from: CGPoint, angle: CGFloat, swing: Double, period: Double, breath: Double,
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
    static func band(alpha: CGFloat, color: UIColor = .white, size: CGSize, width: CGFloat, angle: CGFloat, seconds: Double, period: Double, delay: Double, now: CFTimeInterval) -> CALayer {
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
        sweep.isRemovedOnCompletion = false
        band.add(sweep, forKey: "band")
        return band
    }

    /// Specks of light floating up, about `count` at a time, each fading in, twinkling by its own size and fading out. They are there from the
    /// first frame: an emitter with no begin time of its own has been running all along.
    private func addMotes(to root: CALayer, size: CGSize, color: UIColor, count: CGFloat, scale: CGFloat, alpha: CGFloat) {
        let lifetime: CGFloat = 11
        let mote = CAEmitterCell()
        mote.name = "mote"
        mote.contents = Self.image(width: 14, height: 14, scale: backingScale) { context, rect in
            let colors = [1, 0.75, 0.16, 0].map { UIColor.white.withAlphaComponent($0).cgColor } as CFArray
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

    // MARK: The pictures, drawn once

    /// A beam: bright at the top, gone at the bottom, soft on both sides and a little wider as it falls.
    static func beam(_ color: UIColor) -> CGImage? {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: nil) else { return nil }
        let key = String(format: "%.2f %.2f %.2f", red, green, blue)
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
                bytes[index] = UInt8(alpha * red * 255)
                bytes[index + 1] = UInt8(alpha * green * 255)
                bytes[index + 2] = UInt8(alpha * blue * 255)
                bytes[index + 3] = UInt8(alpha * 255)
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        if beams.count > 12 { beams.removeAll() }   // a colour per game looked at: browsing a large library keeps only the last ones
        beams[key] = image
        return image
    }

    private static var beams: [String: CGImage] = [:]

    /// The shadow of a branch in leaf, out of focus as a shadow from far away is: branches with their leaves, blurred.
    static let leaves: CGImage? = {
        let size = CGSize(width: 900, height: 560)
        guard let sharp = image(width: size.width, height: size.height, scale: 1, draw: { context, _ in
            var random = SeededRandom(state: 0x5EED)
            context.setFillColor(UIColor(red: 0.16, green: 0.13, blue: 0.08, alpha: 1).cgColor)
            context.setStrokeColor(UIColor(red: 0.16, green: 0.13, blue: 0.08, alpha: 1).cgColor)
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
            context.setFillColor(UIColor(red: 0.93, green: 0.58, blue: 0.6, alpha: 0.92).cgColor)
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

extension ArtworkTint.RGB {
    fileprivate var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }
}

extension UIColor {
    /// This colour with `share` of white in it.
    fileprivate func towardsWhite(_ share: CGFloat) -> UIColor {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        getRed(&red, green: &green, blue: &blue, alpha: nil)
        return UIColor(red: red + (1 - red) * share, green: green + (1 - green) * share, blue: blue + (1 - blue) * share, alpha: 1)
    }
}
