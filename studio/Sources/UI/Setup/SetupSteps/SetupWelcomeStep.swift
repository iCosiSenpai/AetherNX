import SwiftUI

/// Step 1: what AetherNX does, and the path ahead. At a walk again, that each step starts from what is set now.
struct SetupWelcomeStep: View {
    let flow: SetupFlow
    @Environment(\.setupSkin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            if flow.mode == .firstRun {
                SetupHeading(title: Text("Your games, on this Mac"),
                             text: Text("AetherNX turns the Switch games you own into apps for this Mac, iPhone and iPad. A few steps set it up: the engine, your keys, your games and the look of the window."),
                             rises: true)
            } else {
                SetupHeading(title: Text("Run through your setup"),
                             text: Text("Each step starts from what is set now, and nothing is removed. Change what you like, and skip the rest."),
                             rises: true)
            }
            path
        }
    }

    /// The steps ahead as a row of symbols on a line.
    private var path: some View {
        let ahead = SetupStep.allCases.filter { $0 != .welcome && $0 != .done }
        return ZStack(alignment: .leading) {
            Rectangle()
                .fill(skin.line)
                .frame(height: 1)
                .padding(.horizontal, 18)
                .entrance(2)
            HStack(spacing: 0) {
                ForEach(Array(ahead.enumerated()), id: \.element) { index, step in
                    VStack(spacing: 6) {
                        Image(systemName: step.symbol)
                            .font(.system(size: 14, weight: .semibold))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(skin.accent)
                            .frame(width: 36, height: 36)
                            .background(skin.dark ? Color(white: 0.1).opacity(0.85) : Color.white.opacity(0.9), in: Circle())
                            .overlay(Circle().strokeBorder(skin.line, lineWidth: 1))
                        Text(step.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(skin.secondaryText)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .frame(maxWidth: .infinity)
                    .entrance(3 + index)
                }
            }
            .alignmentGuide(VerticalAlignment.center) { $0[VerticalAlignment.center] + 9 }
        }
        .padding(.top, 8)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("The steps ahead: network, engine, keys, library, builds, theme and companion"))
    }
}
