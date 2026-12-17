import AppKit
import SwiftUI

/// For checking the layout at a given size: `-StudioWindowSize 1440x900` on the command line sets the main window's content
/// size once, at launch. Read from the arguments only (`NSArgumentDomain`), so it is never kept in the preferences.
struct WindowSizer: NSViewRepresentable {
    static var requested: CGSize? {
        guard let text = UserDefaults(suiteName: UserDefaults.argumentDomain)?.string(forKey: "StudioWindowSize") else { return nil }
        let parts = text.lowercased().split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, parts[0] >= 100, parts[1] >= 100 else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        guard let size = Self.requested else { return view }
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.setContentSize(size)
            window.center()
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
