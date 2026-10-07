// AI-generated (Claude, browser tab split): moves the active browser tab to a new window through
// the browser's own menu item.
import ApplicationServices
import Foundation

/// The result of a request to move the active tab of a browser window to a new window.
public enum TabDetach: Sendable, Equatable {
  /// The browser moved the tab into this new window.
  case moved(CGWindowID)
  /// The browser did not change. The app has no such menu item, the item is off (the window has
  /// one tab), or the source window did not take focus.
  case notMoved
  /// Gridlock pressed the menu item, but no new window took focus in time.
  case unconfirmed
}

/// The browser menu items that move a tab to a new window.
///
/// AppleScript `move tab` in Chrome destroys the tab and leaves a blank one, so Gridlock presses
/// the native menu item instead. The native item keeps the page, its history, and form state.
/// Menu titles are English. Another UI language finds no item, and the split moves the whole window.
public enum BrowserTabs {
  private static let chromium = ["Tab", "Move tab to new window"]

  /// Menu paths per bundle ID. Chrome, Brave, and Safari are checked by hand. The other Chromium
  /// browsers use the Chromium menu, unchecked; a missing item gives `.notMoved`.
  private static let menuPaths: [String: [String]] = [
    "com.google.Chrome": chromium,
    "org.chromium.Chromium": chromium,
    "com.brave.Browser": chromium,
    "com.microsoft.edgemac": chromium,
    "com.vivaldi.Vivaldi": chromium,
    "company.thebrowser.Browser": chromium,
    "com.apple.Safari": ["Window", "Move Tab to New Window"],
  ]

  /// How long to wait for a focus change, in seconds.
  static let focusTimeout = 1.5

  /// `true` when Gridlock knows how to move a tab of `bundleID`.
  public static func supports(_ bundleID: String) -> Bool {
    menuPaths[bundleID] != nil
  }

  /// Focuses `window`, then presses the move-tab menu item of its app. Blocking AX calls: run on
  /// the app executor.
  ///
  /// The new window is the focused window that did not exist before the press, so an unrelated
  /// window of the same app cannot be mistaken for it.
  ///
  /// - Parameters:
  ///   - window: The source window element.
  ///   - id: The window-server ID of `window`.
  ///   - pid: The owner process.
  ///   - bundleID: The app, to pick the menu path.
  /// - Returns: The outcome. Every outcome except `.notMoved` means the browser may have changed.
  public static func detachActiveTab(
    of window: AXElement, id: CGWindowID, pid: pid_t, bundleID: String
  ) -> TabDetach {
    guard let path = menuPaths[bundleID] else {
      return .notMoved
    }
    let app = AXElement.application(pid: pid)
    window.focus(pid: pid)
    // The menu item acts on the key window, so the source must have focus before the press.
    guard waitUntil({ app.focusedWindow?.windowID == id }), let item = app.menuItem(path: path),
      item.isEnabled == true
    else {
      return .notMoved
    }
    let before = Set(app.windows.compactMap(\.windowID))
    guard item.press() == .success else {
      return .notMoved
    }
    var created: CGWindowID?
    _ = waitUntil {
      created = app.focusedWindow?.windowID.flatMap { before.contains($0) ? nil : $0 }
      return created != nil
    }
    return created.map(TabDetach.moved) ?? .unconfirmed
  }

  /// Polls `condition` every 50 ms until it holds or `focusTimeout` passes.
  private static func waitUntil(_ condition: () -> Bool) -> Bool {
    let deadline = Date(timeIntervalSinceNow: focusTimeout)
    while Date() < deadline {
      if condition() {
        return true
      }
      Thread.sleep(forTimeInterval: 0.05)
    }
    return condition()
  }
}
