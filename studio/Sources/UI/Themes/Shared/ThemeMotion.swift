import AppKit
import QuartzCore
import SwiftUI

// Shared motion: each theme's timing tokens, and the pieces every animated surface builds on (an entrance that staggers, a single
// shimmer, lines of text that rise, Core Animation layers that pause in place). All of them follow MotionGate: full motion as drawn,
// a short cross-fade when motion is reduced, nothing when it is off. Continuous motion never runs outside `MotionGate.ambientRuns`.

// MARK: Tokens

/// A theme's motion language as timing tokens (animated setup spec §4): `quick` for a press or a hover, `standard` for a selection or a
/// focus that moves, `page` for a change of place, `emphasis` for a launch or a hand-off. A theme's root puts its own in the environment
/// (`themeMotion(_:)`), resolved through the gate; the setup's last steps take the chosen theme's.
struct ThemeMotion {
    enum Ambient: Sendable, CaseIterable { case bannerLight, kenBurns, goldDust

        /// The Settings › Appearance switch of an ambient a theme has only when the person turns it on (spec §4): Apple Premium's banner
        /// light and Luxury Gaming's gold dust, off by default. Console's Ken Burns is part of its theme. No dot in a key (`@AppStorage`).
        var preferenceKey: String? {
            switch self {
            case .bannerLight: "studioBannerLight"
            case .goldDust: "studioGoldDust"
            case .kenBurns: nil
            }
        }

        /// The optional ambients the person turned on.
        static func chosen(in defaults: UserDefaults = .standard) -> Set<Ambient> {
            Set(allCases.filter { $0.preferenceKey.map(defaults.bool(forKey:)) ?? false })
        }
    }

    var quick: Animation?
    var standard: Animation?
    var page: Animation?
    var emphasis: Animation?
    /// How one page gives way to the next (`MotionStack`); nil: the new page is there at once.
    var pageMove: PageMove?
    /// How the parts of a page arrive (`entrance(_:)`); nil: they are there at once.
    var entrance: MotionEntrance?
    /// The theme's continuous motion where it has one (Console's Ken Burns: on; none in the other themes, whose motion is all finite).
    var ambient: Ambient?

    static let neutral = ThemeMotion(quick: .snappy(duration: 0.15), standard: .smooth(duration: 0.25), page: .smooth(duration: 0.3),
                                     emphasis: .smooth(duration: 0.45), pageMove: PageMove(arrive: CGSize(width: 0, height: 6)), entrance: nil, ambient: nil)

    /// `optional`: the ambients the person turned on in Settings › Appearance; a theme takes the one it has (Apple Premium's banner light,
    /// Luxury Gaming's gold dust).
    static func tokens(for theme: StudioTheme, optional: Set<Ambient> = []) -> ThemeMotion {
        switch theme {
        case .applePremium:
            // Restrained, system-like: no overshoot anywhere. A page rises a few points as it fades in, the old one fades
            // (`settling` is `.smooth`'s look without a spring's tail: the highlight and the ring stop updating the window when they stop)
            ThemeMotion(quick: .snappy(duration: 0.15), standard: .settling(0.25), page: .settling(0.22), emphasis: .settling(0.45),
                        pageMove: PageMove(arrive: CGSize(width: 0, height: 8), arriveScale: 0.99, curve: .smooth, duration: 0.22, leaveDuration: 0.15),
                        entrance: MotionEntrance(offset: CGSize(width: 0, height: 6), duration: 0.25, stagger: 0.04),
                        ambient: optional.contains(.bannerLight) ? .bannerLight : nil)
        case .nextGenConsole:
            // Console-like, focus first: a slight overshoot. A grid comes in from 96 %, the page it replaces fades
            ThemeMotion(quick: .snappy(duration: 0.12), standard: .spring(duration: 0.28, bounce: 0.18), page: .spring(duration: 0.32, bounce: 0.1),
                        emphasis: .spring(duration: 0.5, bounce: 0.12),
                        pageMove: PageMove(arriveScale: 0.96, curve: .spring(bounce: 0.1), duration: 0.3, leaveDuration: 0.14),
                        entrance: MotionEntrance(offset: .zero, scale: 0.96, duration: 0.32, stagger: 0.05, bounce: 0.1), ambient: .kenBurns)
        case .luxuryGaming:
            // Unhurried: an expo-out curve, no springs. Parts rise a few points, one after another
            ThemeMotion(quick: .easeOut(duration: 0.2), standard: .timingCurve(0.22, 1, 0.36, 1, duration: 0.35), page: .timingCurve(0.22, 1, 0.36, 1, duration: 0.45),
                        emphasis: .timingCurve(0.22, 1, 0.36, 1, duration: 0.6),
                        pageMove: PageMove(arrive: CGSize(width: 0, height: 6), curve: .expoOut, duration: 0.45, leaveDuration: 0.2),
                        entrance: MotionEntrance(offset: CGSize(width: 0, height: 6), duration: 0.45, stagger: 0.06, expoOut: true),
                        ambient: optional.contains(.goldDust) ? .goldDust : nil)
        case .neoJapanese:
            // Editorial: motion follows the rules and the columns. A page turn: the new page comes from the right as the old one fades
            ThemeMotion(quick: .easeOut(duration: 0.15), standard: .easeOut(duration: 0.22), page: .easeOut(duration: 0.28), emphasis: .easeInOut(duration: 0.5),
                        pageMove: PageMove(arrive: CGSize(width: 24, height: 0), curve: .easeOut, duration: 0.28, leaveDuration: 0.15),
                        entrance: MotionEntrance(offset: CGSize(width: 24, height: 0), duration: 0.28, stagger: 0.05, easeOut: true), ambient: nil)
        }
    }

    /// The tokens as the gate allows them: reduced, every change is a short cross-fade and nothing travels; off, nothing is animated.
    func resolved(for level: MotionGate.Level) -> ThemeMotion {
        switch level {
        case .full: self
        case .reduced:
            ThemeMotion(quick: .easeInOut(duration: 0.15), standard: .easeInOut(duration: 0.15), page: .easeInOut(duration: 0.15),
                        emphasis: .easeInOut(duration: 0.15), pageMove: .crossFade, entrance: nil, ambient: nil)
        case .off:
            ThemeMotion(quick: nil, standard: nil, page: nil, emphasis: nil, pageMove: nil, entrance: nil, ambient: nil)
        }
    }
}

extension Animation {
    /// The look of `.smooth` without its tail: a spring keeps the window updating until it has settled, often twice its nominal duration,
    /// where a curve ends on time. For the parts of a page, which arrive many at once.
    static func settling(_ duration: Double) -> Animation { .timingCurve(0.2, 0.85, 0.3, 1, duration: duration) }

    /// A slight overshoot that ends on time (Next-Gen Console's pages and parts): a spring of a page-sized view went on updating the
    /// window, its hover and its drag regions long after it looked still.
    static func overshooting(_ duration: Double) -> Animation { .timingCurve(0.3, 1.22, 0.55, 1, duration: duration) }
}

/// How a page gives way to the next: the new one arrives from an offset and a scale while it fades in, the old one fades out, faster
/// (enter slower than leave). Opacity and transforms only: a frame of it lays out nothing. The themes leave `leave` and `leaveScale` at
/// rest: a page-sized view on the move makes SwiftUI hit-test the pointer's hover again at every frame (measured: 12 % instead of 8 % for
/// Console's page changes every 1.2 s), and two pages moving at once doubled it.
struct PageMove: Equatable {
    enum Curve: Equatable { case smooth, spring(bounce: Double), expoOut, easeOut, easeInOut }

    var arrive: CGSize = .zero
    var arriveScale: CGFloat = 1
    var leave: CGSize = .zero
    var leaveScale: CGFloat = 1
    var curve: Curve = .smooth
    var duration: Double = 0.25
    var leaveDuration: Double = 0.15

    /// Reduced motion: the old page fades out as the new one fades in, nothing moves.
    static let crossFade = PageMove(curve: .easeInOut, duration: 0.15, leaveDuration: 0.12)

    func animation(_ duration: Double) -> Animation {
        switch curve {
        case .smooth: .settling(duration)
        case .spring: .overshooting(duration)
        case .expoOut: .timingCurve(0.22, 1, 0.36, 1, duration: duration)
        case .easeOut: .easeOut(duration: duration)
        case .easeInOut: .easeInOut(duration: duration)
        }
    }

    var arriving: Animation { animation(duration) }
    var leaving: Animation { animation(leaveDuration) }
}

extension EnvironmentValues {
    /// The motion tokens of the theme on screen (a theme's root sets its own, resolved through the gate).
    @Entry var themeMotion = ThemeMotion.neutral
    /// How the content of a new page comes in; nil: it is there at once (reduced motion, or no motion).
    @Entry var motionEntrance: MotionEntrance?
}

extension View {
    /// A theme root's motion: its tokens as the gate allows them now, and the entrance of a page's parts. Sheets the window opens take it too.
    func themeMotion(_ theme: StudioTheme) -> some View { modifier(ThemeMotionScope(theme: theme)) }
}

private struct ThemeMotionScope: ViewModifier {
    let theme: StudioTheme
    @Environment(MotionGate.self) private var gate
    @AppStorage(ThemeMotion.Ambient.bannerLight.preferenceKey ?? "") private var bannerLight = false
    @AppStorage(ThemeMotion.Ambient.goldDust.preferenceKey ?? "") private var goldDust = false

    func body(content: Content) -> some View {
        let optional: Set<ThemeMotion.Ambient> = Set([bannerLight ? .bannerLight : nil, goldDust ? .goldDust : nil].compactMap { $0 })
        let motion = ThemeMotion.tokens(for: theme, optional: optional).resolved(for: gate.level)
        content
            .environment(\.themeMotion, motion)
            .environment(\.motionEntrance, motion.entrance)
    }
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
    /// A slight overshoot that ends on time when set (Next-Gen Console), else a settling curve.
    var bounce: Double? = nil
    /// An expo-out curve in place of the spring (Luxury Gaming).
    var expoOut = false
    /// An ease-out curve, no spring (Neo Japanese).
    var easeOut = false

    static let maxStagger = 3

    func animation(at index: Int) -> Animation {
        let base: Animation = expoOut ? .timingCurve(0.22, 1, 0.36, 1, duration: duration)
            : easeOut ? .easeOut(duration: duration)
            : bounce != nil ? .overshooting(duration) : .settling(duration)
        return base.delay(Double(min(index, Self.maxStagger)) * stagger)
    }
}

private struct EntranceModifier: ViewModifier {
    let index: Int
    /// This part's own offset in place of the entrance's (a cover that slides in from the left while the text rises).
    var offset: CGSize?
    @Environment(\.motionEntrance) private var entrance
    /// Nil until the view appeared: it is drawn at the entrance's start when there is one, else where it rests.
    @State private var arrived: Bool?

    func body(content: Content) -> some View {
        let atRest = arrived ?? (entrance == nil)
        let from = entrance.map { MotionEntrance(offset: offset ?? $0.offset, scale: $0.scale) } ?? MotionEntrance(offset: .zero)
        // Opacity and transforms only, the transforms as visual effects: they move what is drawn and leave the controls' geometry where it
        // rests, so the window does not work out its drag regions again at every frame (that, and a blur, were most of a step change's CPU)
        // No hit until it rests: a hit test of a moving view (the pointer's hover above all) is done again at every frame
        content
            .opacity(atRest ? 1 : 0)
            .visualEffect { [atRest, from] effect, _ in
                effect
                    .offset(atRest ? .zero : from.offset)
                    .scaleEffect(atRest ? 1 : from.scale)
            }
            .allowsHitTesting(atRest)
            .onAppear {
                guard arrived == nil else { return }
                if let entrance { withAnimation(entrance.animation(at: index)) { arrived = true } } else { arrived = true }
            }
    }
}

extension View {
    /// Arrives with the page's entrance, `index` places after the first part (from `offset` when given, else the entrance's own).
    func entrance(_ index: Int, from offset: CGSize? = nil) -> some View { modifier(EntranceModifier(index: index, offset: offset)) }
}

// MARK: Pages that give way to each other

/// One page per key (a place, a game), the new one arriving and the old one leaving with the theme's `PageMove`. The key changes at once
/// (a route set anywhere, with no animation); the stack then keeps the old page, the same view, under the new one until it has faded, so a
/// change re-lays out once and its frames only draw. Without motion the new page is simply there. The leaving page takes no click and is
/// hidden from VoiceOver.
struct MotionStack<Key: Hashable, Page: View>: View {
    let key: Key
    var alignment: Alignment = .topLeading
    /// The move from the theme's tokens: its page move by default; reduced motion and no motion are already in the tokens.
    var move: (ThemeMotion) -> PageMove? = { $0.pageMove }
    @ViewBuilder var page: (Key) -> Page
    @Environment(\.themeMotion) private var motion
    /// The key drawn on top; it follows `key` one update later, together with `leaving`, so the old page is never dropped and made again.
    @State private var shown: Key?
    @State private var leaving: Key?
    @State private var leavingGone = false
    /// The key that arrives with motion (one that came by a change, not the first page).
    @State private var arriving: Key?

    var body: some View {
        let current = shown ?? key
        let move = motion.page == nil ? nil : self.move(motion)
        ZStack(alignment: alignment) {
            ForEach(keys(current), id: \.self) { item in
                let isLeaving = item != current
                page(item)
                    .modifier(PageMoveEffect(move: move, arrives: item == arriving, leaving: isLeaving, gone: isLeaving && leavingGone))
                    .allowsHitTesting(!isLeaving)
                    .accessibilityHidden(isLeaving)
                    .zIndex(isLeaving ? 0 : 1)
            }
        }
        .onChange(of: key) { previous, new in
            let old = shown ?? previous
            guard old != new else { return }
            let move = motion.page == nil ? nil : self.move(motion)
            MotionStackTransaction.withoutAnimation {
                leaving = move == nil ? nil : old
                leavingGone = false
                arriving = move == nil ? nil : new
                shown = new
            }
            guard let move else { return }
            withAnimation(move.leaving) { leavingGone = true } completion: {
                guard leaving == old else { return }
                MotionStackTransaction.withoutAnimation { leaving = nil }
            }
        }
    }

    private func keys(_ current: Key) -> [Key] {
        if let leaving, leaving != current { [leaving, current] } else { [current] }
    }
}

enum MotionStackTransaction {
    /// A change that lays out once and animates nothing (the parts that move then animate their own state).
    static func withoutAnimation(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }
}

/// A page of a `MotionStack`: arriving from the move's offset and scale (once, as it appears), leaving toward its other ones.
private struct PageMoveEffect: ViewModifier {
    let move: PageMove?
    let arrives: Bool
    let leaving: Bool
    let gone: Bool
    /// Nil until the page appeared; false while it arrives.
    @State private var arrived: Bool?

    func body(content: Content) -> some View {
        let move = move ?? PageMove()
        let atRest = arrived ?? !arrives
        let offset = gone ? move.leave : atRest ? .zero : move.arrive
        let scale = gone ? move.leaveScale : atRest ? 1 : move.arriveScale
        content
            .opacity(gone || !atRest ? 0 : 1)
            .visualEffect { [offset, scale] effect, _ in effect.offset(offset).scaleEffect(scale) }
            .allowsHitTesting(atRest && !leaving)   // as a part's entrance: no hover hit test of a page on the move
            .onAppear {
                guard arrived == nil else { return }
                if arrives, let animation = self.move?.arriving {
                    withAnimation(animation) { arrived = true }
                } else {
                    arrived = true
                }
            }
    }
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
    /// A band is crossing: the overlay exists only then.
    @State private var crossing = false

    func body(content: Content) -> some View {
        content
            .overlay {
                // There only while it crosses: a still overlay made the window draw the view under it again at every frame of anything
                // moving nearby. Normal blending: a blend mode flattened the whole card into one picture the CPU drew again at every frame.
                if crossing {
                    ShimmerBand(color: color) { crossing = false }
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onChange(of: trigger) { _, _ in crossing = true }
    }
}

/// One band of light from before the left edge to past the right one, once, as it appears.
private struct ShimmerBand: View {
    let color: Color
    let done: () -> Void
    @State private var x = -0.5

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            LinearGradient(colors: [color.opacity(0), color.opacity(0.45), color.opacity(0)], startPoint: .leading, endPoint: .trailing)
                .frame(width: max(40, width * 0.45))
                .offset(x: x * width)
        }
        .onAppear { withAnimation(.linear(duration: 0.7)) { x = 1.1 } completion: { done() } }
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

// MARK: The optional ambients of the themes

/// Apple Premium's banner light or Luxury Gaming's gold dust (spec §4), in Core Animation layers the window server plays at 15–30 frames a
/// second: no app CPU while they move, nothing at all while `running` is false (`MotionGate.themeAmbientRuns`: full motion, the window seen,
/// AetherNX in front, no game running, input in the last minute), when they hold where they are. A theme draws one only while its tokens
/// carry it (the person turned it on, and motion is full).
struct ThemeAmbientLayer: NSViewRepresentable {
    let kind: ThemeMotion.Ambient
    let running: Bool
    /// The specks' colour (gold dust); the light is white.
    var color: Color = .white

    func makeNSView(context: Context) -> ThemeAmbientView { ThemeAmbientView() }

    func updateNSView(_ view: ThemeAmbientView, context: Context) {
        view.scene = ThemeAmbientView.Scene(kind: kind, color: color)
        view.running = running
    }
}

final class ThemeAmbientView: AmbientLayerView {
    struct Scene: Equatable {
        var kind: ThemeMotion.Ambient
        var color: Color
    }

    var scene: Scene? {
        didSet { if scene != oldValue { rebuild() } }
    }

    override func build(in root: CALayer, size: CGSize, now: CFTimeInterval) {
        switch scene?.kind {
        case .bannerLight: addLight(to: root, size: size, now: now)
        case .goldDust: addDust(to: root, size: size, color: NSColor(scene?.color ?? .white).cgColor)
        case .kenBurns, nil: break
        }
    }

    /// One soft band of light crossing the banner in 7 s, then 11 s of rest: felt more than seen.
    private func addLight(to root: CALayer, size: CGSize, now: CFTimeInterval) {
        let band = CAGradientLayer()
        band.colors = [NSColor.white.withAlphaComponent(0).cgColor, NSColor.white.withAlphaComponent(0.11).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        band.bounds = CGRect(x: 0, y: 0, width: max(160, size.width * 0.32), height: size.height * 1.8)
        band.position = CGPoint(x: -size.width * 0.3, y: size.height / 2)
        band.setAffineTransform(CGAffineTransform(rotationAngle: 0.32))
        let sweep = CAKeyframeAnimation(keyPath: "position.x")
        let period = 18.0
        sweep.values = [-size.width * 0.3, size.width * 1.3, size.width * 1.3]
        sweep.keyTimes = [0, NSNumber(value: 7 / period), 1]
        sweep.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .linear)]
        sweep.duration = period
        sweep.repeatCount = .infinity
        sweep.beginTime = now + 2
        sweep.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        band.add(sweep, forKey: "bannerLight")
        root.addSublayer(band)
    }

    /// Twelve specks of gold at a time, at 15–35 % opacity, rising slowly and fading as they go.
    private func addDust(to root: CALayer, size: CGSize, color: CGColor) {
        let cell = CAEmitterCell()
        cell.name = "gold"
        cell.contents = Self.image(width: 6, height: 6, scale: backingScale) { context, rect in
            let colors = [NSColor.white.cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) {
                context.drawRadialGradient(gradient, startCenter: CGPoint(x: rect.midX, y: rect.midY), startRadius: 0,
                                           endCenter: CGPoint(x: rect.midX, y: rect.midY), endRadius: rect.width / 2, options: [])
            }
        }
        cell.contentsScale = backingScale
        cell.color = color.copy(alpha: 0.25)
        cell.alphaRange = 0.1          // 0.15–0.35
        cell.birthRate = 1             // with a 12 s life: twelve at a time
        cell.lifetime = 12
        cell.velocity = 5
        cell.velocityRange = 3
        cell.emissionLongitude = 0     // up, in the flipped root
        cell.emissionRange = .pi / 4
        cell.scale = 0.5
        cell.scaleRange = 0.3
        cell.alphaSpeed = -0.012
        let field = CAEmitterLayer()
        field.frame = CGRect(origin: .zero, size: size)
        field.emitterShape = .rectangle
        field.emitterMode = .volume
        field.emitterPosition = CGPoint(x: size.width / 2, y: size.height / 2)
        field.emitterSize = size
        field.emitterCells = [cell]
        field.renderMode = .additive
        root.addSublayer(field)
    }
}
