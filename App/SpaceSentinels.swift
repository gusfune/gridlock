// AI-generated (Claude, Gridlock M0 spike): probe for native Space detection (PLAN.md M0).
import AppKit

/// One invisible window per display on the desktop where Gridlock starts.
///
/// `NSWorkspace.activeSpaceDidChangeNotification` names no destination Space.
/// `isOnActiveSpace` on a sentinel tells whether its display shows the managed desktop.
@MainActor
final class SpaceSentinels {
  private var sentinels: [(name: String, window: NSWindow)] = []

  /// Creates one sentinel per connected display.
  func install() {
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
      return (screen.localizedName, window)
    }
    spikeLog("spaces: installed \(sentinels.count) sentinel(s)")
  }

  /// Logs whether each display shows the managed desktop.
  func report(reason: String) {
    for sentinel in sentinels {
      let state = sentinel.window.isOnActiveSpace ? "managed (resume)" : "other Space (suspend)"
      spikeLog("spaces[\(reason)]: \(sentinel.name) on \(state)")
    }
  }
}
