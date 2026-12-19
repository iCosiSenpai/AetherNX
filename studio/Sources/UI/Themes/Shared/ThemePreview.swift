import SwiftUI

/// A small native drawing of a theme's structure, in its colours: where its navigation, its featured game and its games sit. Shapes only,
/// no pictures of games and no screenshots, so it draws at once and starts nothing.
struct ThemePreview: View {
    let theme: StudioTheme

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            ZStack(alignment: .topLeading) {
                switch theme {
                case .applePremium: apple(w, h)
                case .nextGenConsole: console(w, h)
                case .luxuryGaming: luxury(w, h)
                case .neoJapanese: neo(w, h)
                }
            }
            .frame(width: w, height: h, alignment: .topLeading)
            .clipped()
        }
        .aspectRatio(1440 / 920, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func rect(_ color: Color, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, radius: CGFloat = 0) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(color).frame(width: w, height: h).offset(x: x, y: y)
    }

    // Apple Premium: the sidebar, the banner, five covers
    @ViewBuilder private func apple(_ w: CGFloat, _ h: CGFloat) -> some View {
        let s = w / 1440
        Color(hex: 0xFBFBFD)
        LinearGradient(colors: [Color(hex: 0xE1EDF5), Color(hex: 0xF3F5F8), Color(hex: 0xE6E9EF)], startPoint: .topLeading, endPoint: .bottomTrailing)
            .frame(width: 249 * s, height: h)
        rect(.white, 18 * s, 141 * s, 212 * s, 45 * s, radius: 10 * s)
        ForEach(0..<6, id: \.self) { i in rect(Color(hex: 0x0867DB).opacity(0.35), 32 * s, (205 + CGFloat(i) * 48 + (i > 2 ? 60 : 0)) * s, 120 * s, 12 * s, radius: 4 * s) }
        LinearGradient(colors: [Color(hex: 0x0B2233), Color(hex: 0x3C7A8C), Color(hex: 0xB9C99A)], startPoint: .leading, endPoint: .trailing)
            .frame(width: 1115 * s, height: 412 * s).clipShape(RoundedRectangle(cornerRadius: 25 * s, style: .continuous)).offset(x: 287 * s, y: 83 * s)
        rect(.white, 331 * s, 180 * s, 420 * s, 40 * s, radius: 6 * s)
        rect(.white.opacity(0.9), 331 * s, 235 * s, 480 * s, 40 * s, radius: 6 * s)
        rect(Color(hex: 0x0876EE), 331 * s, 343 * s, 145 * s, 52 * s, radius: 26 * s)
        ForEach(0..<5, id: \.self) { i in
            rect(Color(hex: [0xD3473D, 0x2F2F35, 0x7A52D9, 0x3B8FD8, 0x6CB35A][i]), (287 + CGFloat(i) * 227.4) * s, 580 * s, 205 * s, 205 * s, radius: 16 * s)
        }
    }

    // Next-Gen Console: the picture across the window, the title on the left, the strip and the legend at the bottom
    @ViewBuilder private func console(_ w: CGFloat, _ h: CGFloat) -> some View {
        let s = w / 1440
        LinearGradient(colors: [Color(hex: 0x0F3B4C), Color(hex: 0x2E7C86), Color(hex: 0x06131D)], startPoint: .top, endPoint: .bottom)
        LinearGradient(colors: [Color(hex: 0x031322).opacity(0.8), .clear], startPoint: .leading, endPoint: .trailing)
        ForEach(0..<3, id: \.self) { i in rect(.white.opacity(i == 0 ? 1 : 0.7), (366 + CGFloat(i) * 100) * s, 32 * s, 70 * s, 18 * s, radius: 4 * s) }
        rect(.white, 366 * s, 64 * s, 48 * s, 4 * s)
        rect(.white, 75 * s, 225 * s, 370 * s, 62 * s, radius: 8 * s)
        rect(.white, 75 * s, 305 * s, 250 * s, 62 * s, radius: 8 * s)
        rect(.white, 75 * s, 449 * s, 192 * s, 59 * s, radius: 30 * s)
        RoundedRectangle(cornerRadius: 20 * s, style: .continuous).strokeBorder(.white, lineWidth: max(1, 3 * s))
            .frame(width: 181 * s, height: 181 * s).offset(x: 75 * s, y: 645 * s)
        ForEach(0..<8, id: \.self) { i in
            rect(Color(hex: [0x7FC6D9, 0xD3473D, 0x2F2F35, 0x7A52D9, 0x3B8FD8, 0x6CB35A, 0xF28DB2, 0x5F86B8][i]), i == 0 ? 80 * s : (280 + CGFloat(i - 1) * 159) * s,
                 i == 0 ? 650 * s : 665 * s, (i == 0 ? 171 : 140) * s, (i == 0 ? 171 : 140) * s, radius: 19 * s)
        }
        rect(.white.opacity(0.3), 75 * s, 850 * s, 1290 * s, max(1, s))
    }

    // Luxury Gaming: the bar, the list on the left, the card with its cover, title, facts and the champagne button
    @ViewBuilder private func luxury(_ w: CGFloat, _ h: CGFloat) -> some View {
        let s = w / 1440, gold = Color(hex: 0xDDBC87)
        Color(hex: 0x141415)
        rect(Color(hex: 0x19191B), 0, 84 * s, 381 * s, h - 84 * s)
        rect(gold, 351 * s, 82 * s, 76 * s, max(1, 2 * s))
        ForEach(0..<9, id: \.self) { i in
            rect(Color(hex: [0x7FC6D9, 0xD3473D, 0x2F2F35, 0x7A52D9, 0x3B8FD8, 0x6CB35A, 0xF28DB2, 0x5F86B8, 0xE0B040][i]), 37 * s, (171 + CGFloat(i) * 81) * s, 58 * s, 58 * s, radius: 8 * s)
            rect(Color(hex: 0xF5EFE5).opacity(0.75), 110 * s, (185 + CGFloat(i) * 81) * s, 150 * s, 12 * s, radius: 3 * s)
        }
        rect(gold, 25 * s, 160 * s, 3 * s, 81 * s)
        LinearGradient(colors: [Color(hex: 0x3C7A8C), Color(hex: 0x141415)], startPoint: .top, endPoint: .bottom)
            .frame(width: 1059 * s, height: 435 * s).offset(x: 381 * s, y: 84 * s)
        rect(Color(hex: 0x7FC6D9), 431 * s, 357 * s, 190 * s, 190 * s, radius: 12 * s)
        rect(Color(hex: 0xF5EFE5), 650 * s, 455 * s, 400 * s, 34 * s, radius: 4 * s)
        rect(Color(hex: 0xF5EFE5), 650 * s, 505 * s, 430 * s, 34 * s, radius: 4 * s)
        rect(.white.opacity(0.14), 431 * s, 588 * s, 959 * s, max(1, s))
        rect(.white.opacity(0.14), 431 * s, 686 * s, 959 * s, max(1, s))
        rect(gold, 431 * s, 718 * s, 192 * s, 52 * s, radius: 9 * s)
    }

    // Neo Japanese: paper, the rule under the bar, the title on the left, the vermilion disc on the right, seven covers under the rule
    @ViewBuilder private func neo(_ w: CGFloat, _ h: CGFloat) -> some View {
        let s = w / 1440, ink = Color(hex: 0x1D2121), red = Color(hex: 0xD63221)
        Color(hex: 0xF4F1E9)
        rect(ink, 54 * s, 82 * s, 1332 * s, max(1, 1.5 * s))
        rect(ink, 54 * s, 592 * s, 1332 * s, max(1, 1.5 * s))
        rect(red, 886 * s, 33 * s, 86 * s, 14 * s, radius: 3 * s)
        Circle().fill(red).frame(width: 451 * s, height: 451 * s).offset(x: 784 * s, y: 120 * s)
        rect(ink, 69 * s, 205 * s, 350 * s, 64 * s, radius: 6 * s)
        rect(ink, 69 * s, 280 * s, 270 * s, 64 * s, radius: 6 * s)
        rect(Color(hex: 0x191D1B), 69 * s, 427 * s, 180 * s, 52 * s, radius: 4 * s)
        ForEach(0..<7, id: \.self) { i in
            rect(Color(hex: [0x7FC6D9, 0xD3473D, 0x2F2F35, 0x7A52D9, 0x3B8FD8, 0x6CB35A, 0xF28DB2][i]), (54 + CGFloat(i) * 192.85) * s, 665 * s, 175 * s, 175 * s, radius: 3 * s)
        }
        RoundedRectangle(cornerRadius: 3 * s).strokeBorder(red, lineWidth: max(1, 3 * s)).frame(width: 189 * s, height: 189 * s).offset(x: 47 * s, y: 658 * s)
    }
}

extension Color {
    /// An sRGB colour from the boards' hexadecimal notation.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

/// The four themes to choose from, each a preview with its board's name; the chosen one has a check mark and says so to VoiceOver.
/// Choosing one changes the window at once and keeps everything else (a build, the selection, an open sheet).
struct ThemeChooser: View {
    @AppStorage(StudioTheme.key) private var storedTheme: String?
    @Environment(\.studioPalette) private var palette
    var columns = 2

    var body: some View {
        let current = StudioTheme.effective(storedTheme)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: columns), spacing: 16) {
            ForEach(StudioTheme.allCases) { theme in
                Button { if storedTheme != theme.rawValue { storedTheme = theme.rawValue } } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        ThemePreview(theme: theme)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(theme == current ? palette.accent : palette.secondary.opacity(0.35), lineWidth: theme == current ? 3 : 1))
                        HStack(spacing: 6) {
                            Image(systemName: theme == current ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(theme == current ? palette.accent : palette.secondary)
                            Text(verbatim: theme.displayName).font(.system(size: 13, weight: .semibold))
                        }
                        Text(theme.summary).font(.system(size: 11)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityAction { if storedTheme != theme.rawValue { storedTheme = theme.rawValue } }   // the press a replaced element loses
                .accessibilityLabel(Text(verbatim: theme.displayName))
                .accessibilityHint(Text(theme.summary))
                .accessibilityAddTraits(theme == current ? [.isButton, .isSelected] : .isButton)
                .accessibilityValue(theme == current ? Text("In use") : Text(""))
            }
        }
    }
}
