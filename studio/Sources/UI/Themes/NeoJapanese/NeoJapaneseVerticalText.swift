import AppKit
import CoreText
import SwiftUI

/// A Japanese title set vertically, as Japanese is set: one glyph under the other from the top, columns from right to left, the
/// glyphs upright in their vertical forms (small kana and the long-vowel mark take their vertical shapes; Latin letters lie on their
/// side, as in Japanese print). Core Text lays it out (`kCTFrameProgressionAttributeName: rightToLeft`, vertical glyph forms); the
/// text is never a horizontal line turned by 90°. VoiceOver reads it as one Japanese phrase.
struct NeoVerticalText: View {
    let text: String
    var fontName = "HiraMinProN-W6"
    var size: CGFloat = 27
    /// CSS `letter-spacing`: added after each glyph, along the column.
    var tracking: CGFloat = 8
    /// The column's length; a longer title continues in a second column to the left.
    var maxHeight: CGFloat

    var body: some View {
        let layout = NeoVerticalLayout(text: text, fontName: fontName, size: size, tracking: tracking, maxHeight: maxHeight)
        Canvas(rendersAsynchronously: false) { context, _ in
            context.withCGContext { cg in layout.draw(in: cg) }
        }
        .frame(width: layout.size.width, height: layout.size.height)
        // The column is as wide as CSS's line box (the font's line gap shared on both sides), so it stands where the board's does
        .padding(.horizontal, layout.halfLeading)
        .accessibilityElement()
        .accessibilityLabel(Text(spoken))
    }

    /// The title marked as Japanese, so VoiceOver reads it with a Japanese voice.
    private var spoken: AttributedString {
        var string = AttributedString(text)
        string.languageIdentifier = "ja"
        return string
    }
}

/// The Core Text frame of a vertical title, measured once for its size and drawn into a flipped (top-left) context.
private struct NeoVerticalLayout {
    let frame: CTFrame
    let size: CGSize
    let halfLeading: CGFloat

    init(text: String, fontName: String, size fontSize: CGFloat, tracking: CGFloat, maxHeight: CGFloat) {
        let font = NSFont(name: fontName, size: fontSize) ?? NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .kern: tracking,
            .verticalGlyphForm: true,
            .foregroundColor: NSColor(red: 0x1D / 255, green: 0x21 / 255, blue: 0x21 / 255, alpha: 1),
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        let setter = CTFramesetterCreateWithAttributedString(string)
        let options = [kCTFrameProgressionAttributeName: NSNumber(value: CTFrameProgression.rightToLeft.rawValue)] as CFDictionary
        // The column is as long as the title needs, up to maxHeight; the columns as many as it then needs
        let limit = CGSize(width: CGFloat.greatestFiniteMagnitude, height: max(maxHeight, fontSize + tracking))
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: 0, length: 0), options, limit, nil)
        let measured = CGSize(width: ceil(suggested.width), height: ceil(min(suggested.height, limit.height)))
        let path = CGPath(rect: CGRect(origin: .zero, size: measured), transform: nil)
        frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, options)
        size = measured
        halfLeading = font.leading / 2
    }

    func draw(in cg: CGContext) {
        cg.saveGState()
        cg.translateBy(x: 0, y: size.height)
        cg.scaleBy(x: 1, y: -1)
        cg.textMatrix = .identity
        CTFrameDraw(frame, cg)
        cg.restoreGState()
    }
}
