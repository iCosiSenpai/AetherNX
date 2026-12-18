import AppKit
import CoreText
import SwiftUI

/// The featured title's lines, broken where the words fall in the title's measure, as a browser wraps text: the measure decides,
/// never a rule about the last word. The board stacks a short subtitle ("Tears of the" / "Kingdom") because a display title is set to a
/// measure of about eight ems (600 points at 74); a title that would need more than three lines is set smaller until it fits in three.
struct NeoTitleLayout: Equatable {
    var lines: [String]
    var fontSize: CGFloat
    /// The widest line, in points.
    var width: CGFloat

    /// The measure of the board's title: eight ems at 74 points, rounded to the board's grid.
    static let boardMeasure: CGFloat = 600
    static let maxLines = 3
    static let sizes: [CGFloat] = [74, 64, 56, 48]

    static func make(_ title: String, measure: CGFloat) -> NeoTitleLayout {
        var last = NeoTitleLayout(lines: [title], fontSize: sizes[0], width: 0)
        for size in sizes {
            let laid = layout(title, size: size, measure: measure)
            last = laid
            if laid.lines.count <= maxLines { return laid }
        }
        // Still longer than three lines at the smallest size: three lines, the last one ends with an ellipsis where it is cut
        var lines = Array(last.lines.prefix(maxLines))
        lines[maxLines - 1] += "…"
        return NeoTitleLayout(lines: lines, fontSize: last.fontSize, width: last.width)
    }

    /// Greedy line breaking at word boundaries by Core Text's typesetter, with the title's font and tracking.
    static func layout(_ title: String, size: CGFloat, measure: CGFloat) -> NeoTitleLayout {
        let attributes: [NSAttributedString.Key: Any] = [.font: NeoType.titleFont(size), .kern: NeoType.titleTracking(size)]
        let string = NSAttributedString(string: title, attributes: attributes)
        let typesetter = CTTypesetterCreateWithAttributedString(string)
        let ns = title as NSString
        var lines: [String] = []
        var widest: CGFloat = 0
        var start = 0
        while start < ns.length {
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, start, Double(max(measure, size))))
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
            let trailing = CTLineGetTrailingWhitespaceWidth(line)
            widest = max(widest, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - CGFloat(trailing))
            lines.append(ns.substring(with: NSRange(location: start, length: count)).trimmingCharacters(in: .whitespaces))
            start += count
        }
        return NeoTitleLayout(lines: lines.isEmpty ? [title] : lines, fontSize: size, width: ceil(widest))
    }

    /// The block's height: the lines at the board's pitch (CSS `line-height: 1.01`).
    var height: CGFloat { CGFloat(lines.count) * NeoType.titlePitch(fontSize) }
}

/// The featured title as the board sets it: bold, tracked tight, the lines at a fixed pitch. VoiceOver reads the whole name once.
struct NeoTitleBlock: View {
    let layout: NeoTitleLayout
    let accessibilityTitle: String

    var body: some View {
        let font = NeoType.titleFont(layout.fontSize)
        let natural = font.ascender - font.descender + font.leading
        let pitch = NeoType.titlePitch(layout.fontSize)
        // Each line's box is the font's natural height; the stack overlaps them so the baselines fall at the board's pitch, and the
        // first line's box starts at the CSS half-leading above the line box (the glyphs sit where Chrome draws them).
        VStack(alignment: .leading, spacing: pitch - natural) {
            ForEach(Array(layout.lines.enumerated()), id: \.offset) { _, line in
                Text(verbatim: line)
                    .font(Font(font))
                    .tracking(NeoType.titleTracking(layout.fontSize))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.top, (pitch - natural) / 2)
        .frame(height: layout.height, alignment: .top)
        .foregroundStyle(NeoPalette.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityTitle))
        .accessibilityAddTraits(.isHeader)
    }
}
