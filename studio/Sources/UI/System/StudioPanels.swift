import AppKit

/// Every open and save panel of the app, made one way. An open panel draws its message on one line, unwrapped, and widens itself to it:
/// two long sentences made the Add Games panel 1313 points wide, wider than the window, with its sidebar squeezed (G01). So a panel's
/// message is one short line (at most `maxMessageLength` characters in every language, `studio/tests/test_studio.py` checks it), and what
/// else it has to say goes in a note under the file list, wrapped at a fixed width, so the panel keeps its own size.
@MainActor
enum StudioPanel {
    /// The longest message a panel may have, its arguments filled in (test_studio.py fills each with 24 characters).
    static let maxMessageLength = 100

    static func open(message: String, detail: String? = nil) -> NSOpenPanel {
        let panel = NSOpenPanel()
        describe(panel, message: message, detail: detail)
        if detail != nil { panel.isAccessoryViewDisclosed = true }
        return panel
    }

    static func save(message: String, detail: String? = nil) -> NSSavePanel {
        let panel = NSSavePanel()
        describe(panel, message: message, detail: detail)
        return panel
    }

    private static func describe(_ panel: NSSavePanel, message: String, detail: String?) {
        panel.message = message
        if let detail { panel.accessoryView = note(detail) }
    }

    /// Text under a panel's file list, wrapped at a fixed width.
    static func note(_ text: String, width: CGFloat = 560) -> NSView {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = width
        label.translatesAutoresizingMaskIntoConstraints = false
        let box = NSView()
        box.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 16), label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -16),
            label.topAnchor.constraint(equalTo: box.topAnchor, constant: 8), label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -8),
            label.widthAnchor.constraint(equalToConstant: width),
        ])
        box.frame.size = box.fittingSize
        return box
    }

    /// The window a panel attaches to: the key window when it is the main window or one of its sheets (Details), else the main window
    /// (a menu chosen while another window was in front, the main window just opened again), or the sheet on it; nil when none is open.
    static var host: NSWindow? {
        if let key = NSApp.keyWindow, key.isVisible, !(key is NSSavePanel), key === FullScreen.mainWindow || key.sheetParent != nil { return key }
        guard var window = FullScreen.mainWindow, window.isVisible else { return nil }
        while let sheet = window.attachedSheet, sheet.isVisible { window = sheet }   // begun on the window under it, it would wait behind the sheet
        return window
    }

    /// Shows the panel as a sheet of `host` (the app keeps drawing while it is open), else on its own; `completion` gets the chosen
    /// URLs, none when it was cancelled.
    static func present(_ panel: NSSavePanel, completion: @escaping @MainActor ([URL]) -> Void) {
        let chosen = { (response: NSApplication.ModalResponse) -> [URL] in
            guard response == .OK else { return [] }
            return (panel as? NSOpenPanel)?.urls ?? panel.url.map { [$0] } ?? []
        }
        let begin = {
            if let window = host {
                panel.beginSheetModal(for: window) { response in MainActor.assumeIsolated { completion(chosen(response)) } }
            } else {
                panel.begin { response in MainActor.assumeIsolated { completion(chosen(response)) } }
            }
        }
        guard let sheet = leaving, sheet.sheetParent != nil else { return begin() }
        Task { @MainActor in
            let limit = ContinuousClock.now + .seconds(2)
            while sheet.sheetParent != nil, ContinuousClock.now < limit { try? await Task.sleep(for: .milliseconds(30)) }
            leaving = nil
            begin()
        }
    }

    /// The window's sheet that was just closed, until it is gone. A panel begun while it leaves is taken away with it and never shows, so
    /// the buttons that close their sheet and then ask for a file (Resolve's prod.keys and engine folder, Details' Export IPA and Add Update
    /// or DLC, a diagnosis' remedies) did nothing: the panel waits for the sheet to be gone.
    private static weak var leaving: NSWindow?

    /// StudioPresentation closes the window's sheet now (or opens another in its place: `closing` false).
    static func sheetLeaves(_ closing: Bool = true) { leaving = closing ? FullScreen.mainWindow?.attachedSheet : nil }

    static func run(_ panel: NSSavePanel) async -> [URL] {
        await withCheckedContinuation { continuation in
            present(panel) { continuation.resume(returning: $0) }
        }
    }

    /// The defaults key that records the one-time removal below. No dot in it.
    nonisolated static let sizeResetKey = "openPanelSizeReset"

    /// Once per Mac: forgets the open panel's size the system stored for this app. The old Add Games panel stored a 1313 × 448 frame
    /// (widened by its message), and every open panel reopened at it even after the message was fixed.
    nonisolated static func forgetStoredSize(in defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: sizeResetKey) else { return }
        defaults.removeObject(forKey: "NSNavPanelExpandedSizeForOpenMode")
        defaults.set(true, forKey: sizeResetKey)
    }
}
