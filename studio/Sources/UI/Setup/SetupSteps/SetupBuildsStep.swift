import AppKit
import SwiftUI

/// Step 6: where builds and Mac apps go. A folder of their own is proposed (the game folders then keep only the games); beside each game
/// stays possible. The choice is the Library pane's: `AppModel.buildsFolder`, handed to every run as AETHERNX_BUILDS. A diagram shows three
/// builds flying to where they will go, and the disk's free space fills its bar.
struct SetupBuildsStep: View {
    @Environment(AppModel.self) private var model
    @Environment(\.setupSkin) private var skin
    @Environment(MotionGate.self) private var gate
    @Environment(\.setupFirstVisit) private var firstVisit
    @State private var disk: DiskReading?
    @State private var flights = 0

    /// The disk the builds go to, read off the main thread (a network share can be slow to answer).
    private struct DiskReading: Equatable {
        var path: String
        var name: String
        var free: Int64
        var total: Int64
    }

    var body: some View {
        let elsewhere = !model.buildsFolder.isEmpty
        VStack(alignment: .leading, spacing: 22) {
            SetupHeading(title: Text("Where builds go"),
                         text: Text("A build holds a game's extracted files, shaders and project, tens of GB for a large game, and its Mac app is written beside it. Keep them in a folder of their own, and your game folders hold only the games."))
            BuildsDiagram(elsewhere: elsewhere, flights: flights)
                .frame(height: 132)
                .allowsHitTesting(false)
                .entrance(2)
            HStack(alignment: .top, spacing: 12) {
                option(selected: elsewhere, recommended: true, symbol: "externaldrive.fill",
                       title: Text("In a builds folder"),
                       detail: elsewhere ? Text(verbatim: (model.buildsFolder as NSString).abbreviatingWithTildeInPath)
                                         : Text("One folder for every build and Mac app, on this Mac or another disk.")) {
                    model.chooseBuildsFolder()
                }
                option(selected: !elsewhere, recommended: false, symbol: "folder.fill",
                       title: Text("Beside each game"),
                       detail: Text("Each game's build and Mac app are written next to its files.")) {
                    model.buildsFolder = ""
                }
            }
            .entrance(3)
            if let disk {
                VStack(alignment: .leading, spacing: 6) {
                    FillBar(fraction: disk.total > 0 ? Double(disk.total - disk.free) / Double(disk.total) : 0)
                        .frame(height: 6)
                    Text("\(disk.free.fileSize) free on \(disk.name)")
                        .font(.system(size: 12))
                        .foregroundStyle(skin.secondaryText)
                }
                .id(disk.path)
                .entrance(4)
            }
        }
        .task(id: destination) { await readDisk() }
        .task {
            // The builds fly once to where they go now, when the step has arrived
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled, firstVisit, gate.level == .full { flights += 1 }
        }
        .onChange(of: model.buildsFolder) { _, _ in flights += 1 }
    }

    /// Where builds go now: the builds folder, else the first library folder (beside the games), else the home folder.
    private var destination: String {
        if !model.buildsFolder.isEmpty { return model.buildsFolder }
        return model.libraryFolders.first ?? FileManager.default.homeDirectoryForCurrentUser.path
    }

    private func option(selected: Bool, recommended: Bool, symbol: String, title: Text, detail: Text, action: @escaping () -> Void) -> some View {
        let radius = min(skin.buttonRadius, 14)
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(selected ? skin.accent : skin.secondaryText)
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? skin.accent : skin.secondaryText)
                        .contentTransition(gate.level == .full ? .symbolEffect(.replace) : .opacity)
                }
                HStack(spacing: 6) {
                    title.font(.system(size: 14, weight: .semibold))
                    if recommended {
                        Text("Recommended")
                            .font(.system(size: 9, weight: .bold))
                            .textCase(.uppercase)
                            .foregroundStyle(skin.accentLabel)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(skin.accent, in: Capsule())
                    }
                }
                detail
                    .font(.system(size: 12))
                    .foregroundStyle(skin.secondaryText)
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
            .background(selected ? skin.accent.opacity(skin.dark ? 0.16 : 0.10) : skin.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(selected ? skin.accent : skin.line, lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .animation(gate.animation(.smooth(duration: 0.25)), value: selected)
    }

    private func readDisk() async {
        let path = destination
        let reading = await Task.detached(priority: .userInitiated) { () -> DiskReading? in
            var url = URL(filePath: path)
            while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 { url = url.deletingLastPathComponent() }
            guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey]),
                  let free = values.volumeAvailableCapacity, let total = values.volumeTotalCapacity else { return nil }
            return DiskReading(path: path, name: Storage.volumeName(of: path), free: Int64(free), total: Int64(total))
        }.value
        guard !Task.isCancelled else { return }
        disk = reading
    }
}

/// The disk's used part, filling from empty when it shows.
private struct FillBar: View {
    let fraction: Double
    @Environment(\.setupSkin) private var skin
    @Environment(MotionGate.self) private var gate
    @Environment(\.setupFirstVisit) private var firstVisit
    @State private var shown = 0.0

    var body: some View {
        Capsule()
            .fill(skin.text.opacity(0.1))
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(skin.accent)
                    .scaleEffect(x: max(0.001, shown), anchor: .leading)
            }
            .clipShape(Capsule())
            .onAppear {
                // It fills from empty the first time the step is seen; after that it is there as it is
                if firstVisit { withAnimation(gate.animation(.easeOut(duration: 0.6))) { shown = fraction } } else { shown = fraction }
            }
            .onChange(of: fraction) { _, value in withAnimation(gate.animation(.easeOut(duration: 0.6))) { shown = value } }
            .accessibilityHidden(true)
    }
}

/// The game folder on the left, the builds folder on the right; three builds fly along an arc to where the choice sends them.
private struct BuildsDiagram: View {
    let elsewhere: Bool
    let flights: Int
    @Environment(\.setupSkin) private var skin
    @Environment(MotionGate.self) private var gate

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            let left = CGPoint(x: w * 0.22, y: h * 0.5), right = CGPoint(x: w * 0.78, y: h * 0.5)
            let home = elsewhere ? right : left, away = elsewhere ? left : right
            ZStack {
                panel(symbol: "folder.fill", title: Text("Games"), active: !elsewhere).position(left)
                panel(symbol: "externaldrive.fill", title: Text("Builds"), active: elsewhere).position(right)
                ForEach(0..<3, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(skin.accent.opacity(1 - Double(index) * 0.2))
                        .frame(width: 18, height: 18)
                        .keyframeAnimator(initialValue: 1.0, trigger: flights) { tile, progress in
                            let p = CGFloat(progress)
                            tile
                                .offset(x: (away.x - home.x) * (1 - p), y: -sin(p * .pi) * h * 0.45)
                                .scaleEffect(0.9 + 0.1 * p)
                        } keyframes: { _ in
                            // From where they would have gone, along an arc, one after another; with less motion they stay put
                            let start: Double = gate.level == .full ? 0 : 1
                            KeyframeTrack {
                                MoveKeyframe(start)
                                LinearKeyframe(start, duration: Double(index) * 0.12)
                                CubicKeyframe(1, duration: 1.2 - Double(index) * 0.12)
                            }
                        }
                        .position(x: home.x - 24 + CGFloat(index) * 24, y: home.y + 54)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func panel(symbol: String, title: Text, active: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(active ? skin.accent : skin.secondaryText)
            title.font(.system(size: 11, weight: .semibold)).foregroundStyle(skin.secondaryText)
        }
        .frame(width: 120, height: 96)
        .background(skin.card, in: RoundedRectangle(cornerRadius: min(skin.buttonRadius, 14), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: min(skin.buttonRadius, 14), style: .continuous).strokeBorder(active ? skin.accent.opacity(0.6) : skin.line, lineWidth: 1))
        .offset(y: -10)
        .animation(gate.animation(.smooth(duration: 0.3)), value: active)
    }
}
