import AppKit

/// The main window in and out of full screen. Cinema in full screen, driven by a controller, is the couch mode that replaced
/// the separate Console window: a menu item and the controller call `toggleMainWindow()`.
enum FullScreen {
    /// The window of the `Window(…, id: "main")` scene, while it is open. AppKit names it after the scene's ID.
    @MainActor static var mainWindow: NSWindow? {
        NSApp?.windows.first { $0.identifier?.rawValue == "main" }   // no NSApp in the checks, which have no window
    }

    /// Whether the main window fills the screen now, for a menu item's title.
    @MainActor static var isMainWindowFullScreen: Bool {
        mainWindow?.styleMask.contains(.fullScreen) == true
    }

    /// Brings the main window forward and puts it in or out of full screen. Returns false when the window is closed: the
    /// caller opens it first (`openWindow(id: "main")`) and calls again.
    @MainActor @discardableResult
    static func toggleMainWindow() -> Bool {
        guard let window = mainWindow else { return false }
        if window.isMiniaturized { window.deminiaturize(nil) }
        // SwiftUI leaves the window's full-screen role unset: it is made the primary full-screen window, as the Console window was
        if !window.collectionBehavior.contains(.fullScreenAuxiliary), !window.collectionBehavior.contains(.fullScreenNone) {
            window.collectionBehavior.insert(.fullScreenPrimary)
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.toggleFullScreen(nil)
        return true
    }
}
