import AppKit
import QuartzCore
import SwiftUI

// Shared motion: each theme's timing tokens, and the pieces every animated surface builds on (an entrance that staggers, a single
// shimmer, lines of text that rise, Core Animation layers that pause in place). All of them follow MotionGate: full motion as drawn,
// a short cross-fade when motion is reduced, nothing when it is off. Continuous motion never runs outside `MotionGate.ambientRuns`.

// MARK: Tokens

/// A theme's motion language as timing tokens (animated setup spec §4): `quick` for a press or a hover, `standard` for a selection or a
/// focus that moves, `page` for a change of place, `emphasis` for a launch or a hand-off. A theme's root will put its own in the environment;
/// the setup's last steps take the chosen theme's.
struct ThemeMotion {
    enum Ambient: Sendable { case bannerLight, kenBurns, goldDust }

    var quick: Animation?
    var standard: Animation?
    var page: Animation?
    var emphasis: Animation?
    var pageTransition: AnyTransition
    /// The theme's continuous motion where it has one, off unless the person turns it on (Console: on).
    var ambient: Ambient?

    static let neutral = ThemeMotion(quick: .snappy(duration: 0.15), standard: .smooth(duration: 0.25), page: .smooth(duration: 0.3),
                                     emphasis: .smooth(duration: 0.45), pageTransition: .opacity, ambient: nil)

    static func tokens(for theme: StudioTheme) -> ThemeMotion {
        switch theme {
        case .applePremium:
            // Restrained, system-like: no overshoot anywhere
            ThemeMotion(quick: .snappy(duration: 0.15), standard: .smooth(duration: 0.25), page: .smooth(duration: 0.22), emphasis: .smooth(duration: 0.45),
                        pageTransition: AnyTransition(BlurReplaceTransition.blurReplace(.downUp)), ambient: nil)
        case .nextGenConsole:
            // Console-like, focus first: a slight overshoot
            ThemeMotion(quick: .snappy(duration: 0.12), standard: .spring(duration: 0.28, bounce: 0.18), page: .spring(duration: 0.32, bounce: 0.1),
                        emphasis: .spring(duration: 0.5, bounce: 0.12), pageTransition: .scale(scale: 0.96).combined(with: .opacity), ambient: .kenBurns)
        case .luxuryGaming:
            // Unhurried: an expo-out curve, no springs
            ThemeMotion(quick: .easeOut(duration: 0.2), standard: .timingCurve(0.22, 1, 0.36, 1, duration: 0.35), page: .timingCurve(0.22, 1, 0.36, 1, duration: 0.45),
                        emphasis: .timingCurve(0.22, 1, 0.36, 1, duration: 0.6), pageTransition: .opacity, ambient: nil)
        case .neoJapanese:
            // Editorial: motion follows the rules and the columns
            ThemeMotion(quick: .easeOut(duration: 0.15), standard: .easeOut(duration: 0.22), page: .easeOut(duration: 0.28), emphasis: .easeInOut(duration: 0.5),
                        pageTransition: .asymmetric(insertion: .offset(x: 24).combined(with: .opacity), removal: .offset(x: -16).combined(with: .opacity)),
                        ambient: nil)
        }
    }

    /// The tokens as the gate allows them: reduced, every change is a short cross-fade; off, none is animated.
    func resolved(for level: MotionGate.Level) -> ThemeMotion {
        switch level {
        case .full: self
        case .reduced:
            ThemeMotion(quick: .easeInOut(duration: 0.15), standard: .easeInOut(duration: 0.15), page: .easeInOut(duration: 0.15),
                        emphasis: .easeInOut(duration: 0.15), pageTransition: .opacity, ambient: nil)
        case .off:
            ThemeMotion(quick: nil, standard: nil, page: nil, emphasis: nil, pageTransition: .identity, ambient: nil)
        }
    }
}

extension EnvironmentValues {
    /// The motion tokens of the theme on screen (a theme's root sets its own, resolved through the gate).
    @Entry var themeMotion = ThemeMotion.neutral
    /// How the content of a new page comes in; nil: it is there at once (reduced motion, or no motion).
    @Entry var motionEntrance: MotionEntrance?
}

// MARK: Entrance

/// How a page's parts arrive: from an offset, faded, one after another (`stagger` apart, in the order given by `entrance(_:)`, at most
/// `maxStagger` steps, so the page has arrived within a fixed time however many parts it has). Enter slower than leave: the animation here
/// is the entering one. Every frame of it costs the whole window's update, so it is kept short.
struct MotionEntrance: Equatable {
    var offset: CGSize
    var scale: CGFloat = 1
    var duration: Double = 0.45
    var stagger: Double = 0.06
    /// A spring with this bounce, or a smooth curve when nil.
    var bounce: Double? = nil
    /// An expo-out curve in place of the spring (Luxury Gaming).
    var expoOut = false

    static let maxStagger = 3

    func animation(at index: Int) -> Animation {
        let base: Animation = expoOut ? .timingCurve(0.22, 1, 0.36, 1, duration: duration)
            : bounce.map { .spring(duration: duration, bounce: $0) } ?? .smooth(duration: duration)
        return base.delay(Double(min(index, Self.maxStagger)) * stagger)
    }
}

private struct EntranceModifier: ViewModifier {
    let index: Int
    @Environment(\.motionEntrance) private var entrance
    /// Nil until the view appeared: it is drawn at the entrance's start when there is one, else where it rests.
    @State private var arrived: Bool?

    func body(content: Content) -> some View {
        let atRest = arrived ?? (entrance == nil)
        let from = entrance ?? MotionEntrance(offset: .zero)
        // Opacity and transforms only, the transforms as visual effects: they move what is drawn and leave the controls' geometry where it
        // rests, so the window does not work out its drag regions again at every frame (that, and a blur, were most of a step change's CPU)
        content
            .opacity(atRest ? 1 : 0)
            .visualEffect { [atRest, from] effect, _ in
                effect
                    .offset(atRest ? .zero : from.offset)
                    .scaleEffect(atRest ? 1 : from.scale)
            }
            .onAppear {
                guard arrived == nil else { return }
                if let entrance { withAnimation(entrance.animation(at: index)) { arrived = true } } else { arrived = true }
            }
    }
}

extension View {
    /// Arrives with the page's entrance, `index` places after the first part.
    func entrance(_ index: Int) -> some View { modifier(EntranceModifier(index: index)) }
}

// MARK: Symbols

extension AnyTransition {
    /// A symbol drawing itself in (a check that is done), or a fade with less motion.
    static func drawOn(_ full: Bool) -> AnyTransition {
        full ? AnyTransition(SymbolEffectTransition.symbolEffect(.drawOn)) : .opacity
    }
}

// MARK: One shimmer

private struct ShimmerOnce: ViewModifier {
    let trigger: Int
    var cornerRadius: CGFloat
    var color: Color

    func body(content: Content) -> some View {
        content.overlay {
            GeometryReader { proxy in
                let width = proxy.size.width
                LinearGradient(colors: [color.opacity(0), color.opacity(0.55), color.opacity(0)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: max(40, width * 0.45))
                    .keyframeAnimator(initialValue: -1.0, trigger: trigger) { band, x in
                        band.offset(x: x * width).opacity(x <= -1 ? 0 : 1)
                    } keyframes: { _ in
                        MoveKeyframe(-0.5)
                        LinearKeyframe(1.1, duration: 0.7)
                        MoveKeyframe(-1)
                    }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .blendMode(.plusLighter)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

extension View {
    /// One band of light across the view each time `trigger` changes: a hint, never a loop.
    func shimmerOnce(trigger: Int, cornerRadius: CGFloat, color: Color = .white) -> some View {
        modifier(ShimmerOnce(trigger: trigger, cornerRadius: cornerRadius, color: color))
    }
}

// MARK: Lines that rise

/// Draws a text's lines rising into place one after another as `progress` goes from 0 to 1. Only the drawing moves: the text, its
/// layout and what VoiceOver reads are the text's own.
struct RisingLines: TextRenderer {
    var progress: Double
    var rise: CGFloat = 14

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let count = max(1, layout.count)
        let span = 0.6   // each line takes this part of the whole
        let gap = count > 1 ? (1 - span) / Double(count - 1) : 0
        for (index, line) in layout.enumerated() {
            let local = min(1, max(0, (progress - Double(index) * gap) / span))
            let eased = 1 - pow(1 - local, 3)
            var lineContext = context
            lineContext.opacity = eased
            lineContext.translateBy(x: 0, y: (1 - eased) * rise)
            lineContext.draw(line)
        }
    }
}

// MARK: Core Animation layers that pause in place

/// A layer-backed view for continuous motion the window server plays: a frame costs the app nothing, and it stays smooth while the main
/// thread is busy. `running` false pauses every animation below `root` where it is (Technical Q&A QA1673), so a hidden window costs nothing,
/// and a scene built while paused stands still where its layers rest (reduced motion). Subclasses build the scene in `build(in:size:now:)`.
class AmbientLayerView: NSView {
    /// Holds the scene, with the origin at the top left.
    let root = CALayer()
    private var builtSize = CGSize.zero

    var running = false {
        didSet { if running != oldValue { applyRunning() } }
    }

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

    var backingScale: CGFloat { window?.backingScaleFactor ?? 2 }

    /// Builds the scene again (its size, its scale or what it shows changed).
    func rebuild() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        builtSize = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.frame = bounds
        root.sublayers = nil
        // The scene starts from the clock the root keeps, paused or not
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
