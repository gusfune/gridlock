// AI-generated (Claude, Gridlock M2): native Space detection per display (PLAN.md "Native Spaces").
import AppKit
import GridlockCore
import GridlockEngine

/// One invisible window per display on the desktop where Gridlock starts.
///
/// `NSWorkspace.activeSpaceDidChangeNotification` names no destination Space.
/// `isOnActiveSpace` on a sentinel tells whether its display shows the managed desktop.
@MainActor
final class SpaceSentinels {
  private var sentinels: [(display: DisplayID, window: NSWindow)] = []

  /// Creates one sentinel per connected display. Call again after a display change.
  func install() {
    for sentinel in sentinels {
      sentinel.window.close()
    }
    let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
    sentinels = NSScreen.screens.map { screen in
      let window = NSWindow(
        contentRect: CGRect(origin: screen.frame.origin, size: CGSize(width: 1, height: 1)),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
      )
      window.level = desktopLevel
      window.isOpaque = false
      window.backgroundColor = .clear
      window.ignoresMouseEvents = true
      window.isReleasedWhenClosed = false
      window.orderFront(nil)
      return (displayID(of: screen), window)
    }
  }

  /// Returns, per display, `true` when it shows another desktop and the engine must suspend it.
  func suspendedDisplays() -> [(DisplayID, Bool)] {
    sentinels.map { ($0.display, !$0.window.isOnActiveSpace) }
  }
}
