import AppKit
import Metal
import QuartzCore
import SwiftUI
@testable import AetherNXStudio

// Each theme's ambient light (AmbientBackdrop) at several moments, over a light and a dark drawn picture: one sheet per theme, and for each the
// worst contrast of the title's place and how much the picture changes from one moment to the next. A picture of a window (snapshots.swift, a
// screenshot) shows one instant, and CALayer.render(in:) draws layers without their animations; CARenderer plays them at the time it is asked for.
//   SNAPSHOT_TOOL=ambient_frames studio/tools/snapshots.sh <output folder> <strength, 0 … 1 (1)>
let device = MTLCreateSystemDefaultDevice()!
let queue = device.makeCommandQueue()!
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let times: [Double] = [0.3, 2.4, 5, 9, 14, 20]
let gain = CommandLine.arguments.count > 2 ? CGFloat(Double(CommandLine.arguments[2])!) : 1

func art(_ bright: Bool, _ size: CGSize) -> CGImage {
    AmbientLayerView.image(width: size.width, height: size.height, scale: 1) { c, r in
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let colors = bright ? [NSColor(srgbRed: 0.62, green: 0.84, blue: 0.98, alpha: 1), NSColor(srgbRed: 0.99, green: 0.9, blue: 0.66, alpha: 1), NSColor(srgbRed: 0.42, green: 0.72, blue: 0.42, alpha: 1)]
            : [NSColor(srgbRed: 0.05, green: 0.06, blue: 0.16, alpha: 1), NSColor(srgbRed: 0.42, green: 0.14, blue: 0.34, alpha: 1), NSColor(srgbRed: 0.05, green: 0.04, blue: 0.09, alpha: 1)]
        let g = CGGradient(colorsSpace: cs, colors: colors.map(\.cgColor) as CFArray, locations: [0, 0.55, 1])!
        c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: r.height), options: [])
        for i in 0..<7 {
            let x = r.width * CGFloat(i) / 6, h = r.height * (0.25 + 0.12 * CGFloat((i * 37) % 5))
            c.setFillColor((bright ? NSColor(srgbRed: 0.2, green: 0.42, blue: 0.4, alpha: 0.8) : NSColor(srgbRed: 0.1, green: 0.08, blue: 0.18, alpha: 0.9)).cgColor)
            c.move(to: CGPoint(x: x - 260, y: r.height)); c.addLine(to: CGPoint(x: x, y: r.height - h)); c.addLine(to: CGPoint(x: x + 260, y: r.height)); c.fillPath()
        }
        c.setFillColor((bright ? NSColor(srgbRed: 1, green: 0.96, blue: 0.8, alpha: 1) : NSColor(srgbRed: 0.98, green: 0.45, blue: 0.4, alpha: 1)).cgColor)
        c.fillEllipse(in: CGRect(x: r.width * 0.68, y: r.height * 0.16, width: 130, height: 130))
    }!
}

func grad(_ stops: [(NSColor, Double)], _ size: CGSize, _ from: CGPoint, _ to: CGPoint) -> CALayer {
    let l = CAGradientLayer(); l.frame = CGRect(origin: .zero, size: size); l.colors = stops.map { $0.0.cgColor }; l.locations = stops.map { NSNumber(value: $0.1) }; l.startPoint = from; l.endPoint = to; return l
}
func hex(_ v: Int, _ a: Double = 1) -> NSColor { NSColor(srgbRed: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255, alpha: a) }

struct Shot { var name: String; var size: CGSize; var layer: CALayer; var text: CGRect; var dark: Bool }

@MainActor func scenes(bright: Bool) -> [Shot] {
    let picture = art(bright, CGSize(width: 1600, height: 900)), tint = ArtworkTint.sample(picture)
    func light(_ kind: ThemeMotion.Ambient, _ size: CGSize) -> CALayer {
        let v = AmbientBackdropView(frame: CGRect(origin: .zero, size: size)); v.scene = .init(kind: kind, gain: gain, tint: tint); v.running = true; v.rebuild(); keep.append(v)
        return v.root
    }
    func still(_ size: CGSize) -> CALayer { let l = CALayer(); l.contents = picture; l.contentsGravity = .resizeAspectFill; l.masksToBounds = true; l.frame = CGRect(origin: .zero, size: size); return l }
    var shots: [Shot] = []
    func stack(_ name: String, _ size: CGSize, _ layers: [CALayer], text: CGRect, dark: Bool = true) {
        let r = CALayer(); r.frame = CGRect(origin: .zero, size: size); r.isGeometryFlipped = true; r.masksToBounds = true
        layers.forEach { $0.isGeometryFlipped = false; r.addSublayer($0) }; shots.append(Shot(name: name, size: size, layer: r, text: text, dark: dark))
    }
    let w = CGSize(width: 1280, height: 860)
    let kb = KenBurnsView(frame: CGRect(origin: .zero, size: w)); kb.scene = .init(image: picture, frame: CGRect(x: -124, y: 0, width: 1529, height: 860), moves: true); kb.running = true; kb.rebuild(); keep.append(kb)
    stack("console", w, [kb.root, grad([(hex(0x00121E, 0.6), 0), (hex(0x00121E, 0), 0.3), (hex(0x06131D, 0.03), 0.48), (hex(0x06131D), 0.96)], w, CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1)),
                         grad([(hex(0x031322, 0.66), 0), (hex(0x031322, 0), 0.77)], w, CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)), light(.kenBurns, w)], text: CGRect(x: 75, y: 170, width: 480, height: 190))
    let b = CGSize(width: 1000, height: 400)
    stack("apple", b, [still(b), grad([(hex(0x0C1C28, 0.62), 0), (hex(0x0C1C28, 0), 0.75)], b, CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)), light(.bannerLight, b)], text: CGRect(x: 40, y: 60, width: 420, height: 160))
    let l = CGSize(width: 860, height: 560)
    stack("luxury", l, [still(l), grad([(hex(0x14110D, 0.518), 0), (hex(0x14110D, 0), 0.7)], l, CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)), grad([(hex(0x14110D), 0), (hex(0x14110D, 0), 0.61)], l, CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0)), light(.goldDust, l)], text: CGRect(x: 280, y: 380, width: 420, height: 120))
    if bright { let n = CGSize(width: 1230, height: 470); let paper = CALayer(); paper.frame = CGRect(origin: .zero, size: n); paper.backgroundColor = hex(0xF3EEE3).cgColor
        stack("neo", n, [paper, light(.dappledLight, n)], text: CGRect(x: 15, y: 80, width: 560, height: 300), dark: false) }
    return shots
}
nonisolated(unsafe) var keep: [NSView] = []

@MainActor func draw(_ shot: Shot, after times: [CFTimeInterval]) -> [CGImage] {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(shot.size.width), height: Int(shot.size.height), mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
    let t = device.makeTexture(descriptor: d)!
    let r = CARenderer(mtlTexture: t, options: [kCARendererColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, kCARendererMetalCommandQueue: queue])
    CATransaction.begin(); CATransaction.setDisableActions(true); r.layer = shot.layer; r.bounds = CGRect(origin: .zero, size: shot.size); CATransaction.commit(); CATransaction.flush()
    // Animations stay only on layers of a tree that is drawn: the scenes are built again now that theirs is
    keep.forEach { ($0 as? AmbientLayerView)?.rebuild() }; CATransaction.flush()
    let start = CACurrentMediaTime()
    return times.map { after in let time = start + after
        r.beginFrame(atTime: time, timeStamp: nil); r.addUpdate(r.bounds); r.render(); r.endFrame()
        let cb = queue.makeCommandBuffer()!; cb.commit(); cb.waitUntilCompleted()
        let row = t.width * 4; var bytes = [UInt8](repeating: 0, count: row * t.height)
        t.getBytes(&bytes, bytesPerRow: row, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
        // The texture's first row is the picture's last one
        var up = [UInt8](repeating: 0, count: row * t.height); for y in 0..<t.height { up.replaceSubrange(y * row..<(y + 1) * row, with: bytes[(t.height - 1 - y) * row..<(t.height - y) * row]) }
        let c = CGContext(data: &up, width: t.width, height: t.height, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        return c.makeImage()!
    }
}
func lum(_ i: CGImage, _ rect: CGRect, brightest: Bool) -> Double {
    let c = i.cropping(to: rect)!, w = 24, h = 12; var b = [UInt8](repeating: 0, count: w * h * 4)
    let x = CGContext(data: &b, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!; x.interpolationQuality = .high; x.draw(c, in: CGRect(x: 0, y: 0, width: w, height: h))
    let ls = (0..<w * h).map { k -> Double in func f(_ v: UInt8) -> Double { let s = Double(v) / 255; return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }; return 0.2126 * f(b[k * 4]) + 0.7152 * f(b[k * 4 + 1]) + 0.0722 * f(b[k * 4 + 2]) }
    return brightest ? ls.max()! : ls.min()!
}
func change(_ a: CGImage, _ b: CGImage) -> Double {
    func px(_ i: CGImage) -> [UInt8] { var v = [UInt8](repeating: 0, count: 160 * 100 * 4); let x = CGContext(data: &v, width: 160, height: 100, bitsPerComponent: 8, bytesPerRow: 640, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!; x.draw(i, in: CGRect(x: 0, y: 0, width: 160, height: 100)); return v }
    let p = px(a), q = px(b); return zip(p, q).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(160 * 100 * 3)
}
MainActor.assumeIsolated {
    _ = NSApplication.shared
    for bright in [true, false] {
        for shot in scenes(bright: bright) {
            CATransaction.flush()
            let frames = draw(shot, after: times)
            let s = CGSize(width: 620, height: 620 * shot.size.height / shot.size.width)
            let sheet = AmbientLayerView.image(width: s.width * 3, height: s.height * 2, scale: 1) { c, _ in
                for (i, f) in frames.enumerated() { let r = CGRect(x: s.width * CGFloat(i % 3), y: s.height * CGFloat(i / 3), width: s.width, height: s.height); c.saveGState(); c.translateBy(x: r.minX, y: r.maxY); c.scaleBy(x: 1, y: -1); c.draw(f, in: CGRect(origin: .zero, size: r.size)); c.restoreGState() }
            }!
            let rep = NSBitmapImageRep(cgImage: sheet); try! rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])!.write(to: out.appending(path: "\(shot.name)-\(bright ? "bright" : "dark").jpg"))
            let worst = frames.map { shot.dark ? 1.05 / (lum($0, shot.text, brightest: true) + 0.05) : (lum($0, shot.text, brightest: false) + 0.05) / (0.012 + 0.05) }.min()!
            let diffs = (1..<frames.count).map { String(format: "%.1f", change(frames[$0 - 1], frames[$0])) }.joined(separator: " ")
            print("\(shot.name) \(bright ? "bright" : "dark"): worst text contrast \(String(format: "%.1f", worst)), mean change between frames (0-255) \(diffs)")
        }
    }
}
