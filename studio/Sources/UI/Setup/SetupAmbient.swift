import AppKit
import QuartzCore
import SwiftUI

// The setup's moving backdrop: three soft lights that drift and a sparse field of specks, in Core Animation layers the window server
// plays (a port of 1.3.0's BackdropLayers, d2fd9d6a3). The app's CPU stays at 0 % while it moves, and it stays smooth while the main
// thread reads a library. MotionGate pauses it in place (QA1673) whenever the window is not seen; reduced motion builds it without the
// specks and holds it still; no motion leaves the base colour alone.

/// The colours of a stage: the base, the three lights, and the specks.
struct SetupPalette: Equatable {
    var base: Color
    var lights: [Color]
    var specks: Color?
}

struct SetupAmbient: NSViewRepresentable {
    let palette: SetupPalette
    /// MotionGate.ambientRuns.
    let running: Bool
    let level: MotionGate.Level
    /// Where the camera looks, nil for none (less motion): the scene moves there over 0.9 s in the window server, costing the app nothing.
    let camera: CGSize?
    /// Raised once by the Done step: a short burst of light in `burstColors`.
    let burst: Int
    let burstColors: [Color]

    func makeNSView(context: Context) -> SetupAmbientView { SetupAmbientView() }

    func updateNSView(_ view: SetupAmbientView, context: Context) {
        view.scene = SetupAmbientView.Scene(palette: palette, specks: level == .full, lights: level != .off)
        view.running = running
        view.look(at: camera)
        if burst != view.burstShown {
            view.burstShown = burst
            if burst > 0, running { view.celebrate(burstColors.map { NSColor($0).cgColor }) }
        }
    }
}

final class SetupAmbientView: AmbientLayerView {
    struct Scene: Equatable {
        var palette: SetupPalette
        var specks: Bool
        var lights: Bool
    }

    var scene: Scene? {
        didSet {
            guard let scene, scene != oldValue else { return }
            if let oldValue, oldValue.specks == scene.specks, oldValue.lights == scene.lights {
                crossfade(to: scene.palette)   // a new theme: the colours change, the motion goes on where it is
            } else {
                rebuild()
            }
        }
    }

    var burstShown = 0
    private var lightLayers: [CAGradientLayer] = []
    /// Holds the lights and the specks, a little larger than the window, so the camera can move without showing an edge.
    private let scenery = CALayer()
    private var camera: CGSize?

    override func build(in root: CALayer, size: CGSize, now: CFTimeInterval) {
        lightLayers = []
        guard let scene else { return }
        root.backgroundColor = cg(scene.palette.base)
        scenery.sublayers = nil
        scenery.frame = CGRect(origin: .zero, size: size)
        scenery.setAffineTransform(transform(for: camera))
        root.addSublayer(scenery)
        guard scene.lights else { return }
        let root = scenery
        let w = size.width, h = size.height, reach = max(w, h)
        // Where each light rests, how far it wanders, its size and its period, as 1.3.0's lights
        let rests: [(x: Double, y: Double, dx: Double, dy: Double, r: Double, period: Double)] = [
            (0.18, 0.12, 0.16, 0.11, 0.62, 36), (0.86, 0.30, 0.12, 0.16, 0.55, 45), (0.48, 0.95, 0.22, 0.08, 0.70, 53),
        ]
        for (i, color) in scene.palette.lights.prefix(rests.count).enumerated() {
            let rest = rests[i]
            let radius = reach * rest.r
            let light = CAGradientLayer()
            light.type = .radial
            light.colors = [cg(color), cg(color.opacity(0))]
            light.startPoint = CGPoint(x: 0.5, y: 0.5)
            light.endPoint = CGPoint(x: 1, y: 1)
            light.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
            light.position = CGPoint(x: w * rest.x, y: h * rest.y)
            light.add(Self.wave("position.x", around: w * rest.x, by: w * rest.dx, period: rest.period, phase: Double(i), from: now), forKey: "x")
            light.add(Self.wave("position.y", around: h * rest.y, by: h * rest.dy, period: rest.period / 0.8, phase: Double(i) * 2 + .pi / 2, from: now), forKey: "y")
            root.addSublayer(light)
            lightLayers.append(light)
        }
        if scene.specks, let specks = scene.palette.specks { addSpecks(specks, to: root, size: size) }
    }

    /// Moves the camera: a scale and an offset of the scenery, animated by the window server (paused with the rest when the window is not seen).
    func look(at target: CGSize?) {
        guard target != camera else { return }
        camera = target
        let to = CATransform3DMakeAffineTransform(transform(for: target))
        let move = CABasicAnimation(keyPath: "transform")
        move.fromValue = scenery.presentation()?.transform ?? scenery.transform
        move.toValue = to
        move.duration = 0.9
        move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scenery.transform = to
        scenery.add(move, forKey: "camera")
        CATransaction.commit()
    }

    private func transform(for camera: CGSize?) -> CGAffineTransform {
        guard let camera else { return .identity }
        return CGAffineTransform(translationX: camera.width, y: camera.height).scaledBy(x: 1.08, y: 1.08)
    }

    /// A few dozen specks across the window, rising slowly and fading as they go.
    private func addSpecks(_ color: Color, to root: CALayer, size: CGSize) {
        let cell = CAEmitterCell()
        cell.name = "speck"
        cell.contents = Self.image(width: 8, height: 8, scale: backingScale) { context, rect in
            let colors = [NSColor.white.cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) {
                context.drawRadialGradient(gradient, startCenter: CGPoint(x: rect.midX, y: rect.midY), startRadius: 0,
                                           endCenter: CGPoint(x: rect.midX, y: rect.midY), endRadius: rect.width / 2, options: [])
            }
        }
        cell.contentsScale = backingScale
        cell.color = cg(color)
        cell.birthRate = 2.6
        cell.lifetime = 16
        cell.lifetimeRange = 5
        cell.velocity = 7
        cell.velocityRange = 5
        cell.emissionLongitude = 0   // up, in the flipped root
        cell.emissionRange = .pi / 3
        cell.scale = 0.35
        cell.scaleRange = 0.25
        cell.scaleSpeed = 0.025
        cell.alphaRange = 0.3
        cell.alphaSpeed = -0.045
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

    /// The new palette over a second, from where the lights are.
    private func crossfade(to palette: SetupPalette) {
        let colors = palette.lights.map { [cg($0), cg($0.opacity(0))] }
        for (i, light) in lightLayers.enumerated() where i < colors.count {
            let fade = CABasicAnimation(keyPath: "colors")
            fade.fromValue = light.presentation()?.colors ?? light.colors
            fade.toValue = colors[i]
            fade.duration = 1
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            light.colors = colors[i]
            light.add(fade, forKey: "palette")
        }
        let base = CABasicAnimation(keyPath: "backgroundColor")
        base.fromValue = root.presentation()?.backgroundColor ?? root.backgroundColor
        base.toValue = cg(palette.base)
        base.duration = 1
        root.backgroundColor = cg(palette.base)
        root.add(base, forKey: "palette")
    }

    /// The Done step's moment: at most 80 pieces of light thrown from the top of the window, gone after a second and a half.
    func celebrate(_ colors: [CGColor]) {
        guard bounds.width > 1, !colors.isEmpty else { return }
        let piece = Self.image(width: 6, height: 10, scale: backingScale) { context, rect in
            context.setFillColor(NSColor.white.cgColor)
            context.fill(rect.insetBy(dx: 0.5, dy: 0.5))
        }
        let cells = colors.prefix(4).map { color -> CAEmitterCell in
            let cell = CAEmitterCell()
            cell.contents = piece
            cell.contentsScale = backingScale
            cell.color = color
            cell.birthRate = Float(400 / min(4, colors.count))   // 0.2 s of it: 80 pieces
            cell.lifetime = 1.3
            cell.velocity = 260
            cell.velocityRange = 110
            cell.emissionLongitude = .pi   // down, in the flipped root
            cell.emissionRange = .pi * 0.9
            cell.yAcceleration = 320
            cell.spin = 4
            cell.spinRange = 6
            cell.scale = 0.9
            cell.scaleRange = 0.4
            cell.alphaSpeed = -0.6
            return cell
        }
        let burst = CAEmitterLayer()
        burst.frame = root.bounds
        burst.emitterShape = .line
        burst.emitterPosition = CGPoint(x: bounds.width / 2, y: -10)
        burst.emitterSize = CGSize(width: bounds.width * 0.5, height: 1)
        burst.emitterCells = cells
        burst.renderMode = .additive
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.addSublayer(burst)
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { burst.birthRate = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { burst.removeFromSuperlayer() }
    }

    private func cg(_ color: Color) -> CGColor { NSColor(color).cgColor }
}
