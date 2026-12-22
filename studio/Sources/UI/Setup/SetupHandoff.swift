import SwiftUI

// The setup's last moment: Start, and the brand glyph in the stage's header flies to the theme's own brand mark (the Apple sidebar,
// the Console bar, the Luxury bar, the Neo navigation), while the stage fades and the theme comes forward. Each end publishes its
// glyph's bounds as an anchor; the window reads both and moves one glyph between them. Sturdier than a matched geometry across two
// trees that come and go.

/// Where the brand glyph is: in the stage's header, and in the theme on screen.
struct BrandAnchors: Equatable {
    var stage: Anchor<CGRect>?
    var theme: Anchor<CGRect>?
}

struct BrandAnchorKey: PreferenceKey {
    static let defaultValue = BrandAnchors()

    static func reduce(value: inout BrandAnchors, nextValue: () -> BrandAnchors) {
        let next = nextValue()
        if value.stage == nil { value.stage = next.stage }
        if value.theme == nil { value.theme = next.theme }
    }
}

enum BrandAnchorRole { case stage, theme }

extension View {
    /// Publishes this glyph's bounds for the setup's hand-off.
    func brandAnchor(_ role: BrandAnchorRole) -> some View {
        anchorPreference(key: BrandAnchorKey.self, value: .bounds) { bounds in
            role == .stage ? BrandAnchors(stage: bounds) : BrandAnchors(theme: bounds)
        }
    }
}

/// The glyph in flight, over the whole window, while the stage hands off. With no brand mark on screen (Apple Premium's sidebar
/// hidden), it rises and fades where it was.
struct SetupHandoffFlight: View {
    let anchors: BrandAnchors
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            if let from = anchors.stage.map({ proxy[$0] }), from.width > 0 {
                FlyingGlyph(from: from, to: anchors.theme.map { proxy[$0] }, color: color)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct FlyingGlyph: View {
    let from: CGRect
    let to: CGRect?
    let color: Color
    @State private var landed = false
    @Environment(MotionGate.self) private var gate

    var body: some View {
        let target = to ?? from.offsetBy(dx: 0, dy: -24)
        let scale = landed ? target.height / max(1, from.height) : 1
        BrandGlyph().fill(color)
            .frame(width: from.width, height: from.height)
            .scaleEffect(scale)
            .position(x: landed ? target.midX : from.midX, y: landed ? target.midY : from.midY)
            .opacity(landed && to == nil ? 0 : 1)
            .onAppear { withAnimation(gate.animation(.smooth(duration: 0.6))) { landed = true } }
    }
}
