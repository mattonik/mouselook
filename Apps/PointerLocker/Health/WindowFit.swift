import CoreGraphics

/// Whether the window fills the screen. iPadOS grants pointer lock only to a
/// full-screen scene, and since Apple is retiring UIRequiresFullScreen the app
/// can also run in a resizable window, so this decides when the lock can work.
enum WindowFit {
    /// Full screen in either orientation, ignoring sub-point rounding.
    static func isFullScreen(window: CGSize, screen: CGSize) -> Bool {
        guard window.width > 0, window.height > 0 else { return false }
        func same(_ a: CGSize, _ b: CGSize) -> Bool { abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1 }
        return same(window, screen) || same(window, CGSize(width: screen.height, height: screen.width))
    }

    /// Shown while the page wants the mouse but the window is too small for it.
    static let prompt = "The mouse can only be locked in full screen. Maximize the window and the lock comes back by itself."
}
