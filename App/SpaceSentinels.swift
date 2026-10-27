// AI-generated (Claude, Gridlock M2, multi-desktop): native Space detection per display (PLAN.md
// "Native Spaces").
import AppKit
import GridlockAX
import GridlockCore
import GridlockEngine

/// What a display shows after a desktop switch.
enum ShownDesktop: Equatable {
  /// A desktop bound to `workspace`. `isNew` marks a desktop seen for the first time.
  case managed(workspace: String, isNew: Bool)
  /// A full-screen app, or a desktop with no free workspace. The engine suspends the display.
  case unmanaged
}

/// One invisible token window per macOS desktop (native Space) and display.
///
/// `NSWorkspace.activeSpaceDidChangeNotification` names no destination Space, and macOS has no
/// public Space ID. A window without `canJoinAllSpaces` stays on the desktop where it opened, so its
/// `isOnActiveSpace` tells whether that desktop shows. A desktop with no token gets one on its first
/// visit. Tokens live as long as the process, so a restart binds desktops again in visit order.
@MainActor
final class SpaceSentinels {
  private final class Desktop {
    let display: DisplayID
    let window: NSWindow
    /// The workspace the desktop shows. `nil` while no workspace was free for it.
    var workspace: String?

    init(display: DisplayID, window: NSWindow) {
      self.display = display
      self.window = window
    }
  }

  private var desktops: [Desktop] = []
  /// The managed desktop each display showed at the last update.
  private var current: [DisplayID: Desktop] = [:]

  /// Drops the tokens of displays that are gone. Call after a display change.
  func prune(keeping displays: Set<DisplayID>) {
    for desktop in desktops where !displays.contains(desktop.display) {
      desktop.window.close()
    }
    desktops.removeAll { !displays.contains($0.display) }
    current = current.filter { displays.contains($0.key) }
  }

  /// Finds the desktop each display shows now and the workspace bound to it.
  ///
  /// The desktop each display leaves keeps the workspace that `state` shows there, so a workspace
  /// switch on a desktop sticks to it. A display seen for the first time keeps its visible workspace.
  /// A new desktop gets `State.freeWorkspace`.
  func update(state: State) -> [(DisplayID, ShownDesktop)] {
    NSScreen.screens.map { screen in
      let display = displayID(of: screen)
      let isFirstUpdate = current[display] == nil && !desktops.contains { $0.display == display }
      if let left = current[display], let shown = state.activeWorkspaces[display] {
        left.workspace = shown
      }
      current[display] = nil
      guard
        let desktop = desktops.first(where: { $0.display == display && $0.window.isOnActiveSpace })
          ?? newDesktop(on: screen, display: display)
      else {
        return (display, .unmanaged)
      }
      if let workspace = desktop.workspace, state.workspaces.contains(where: { $0.name == workspace }) {
        current[display] = desktop
        return (display, .managed(workspace: workspace, isNew: false))
      }
      let isNew = !isFirstUpdate
      guard let workspace = isNew ? state.freeWorkspace(on: display) : state.activeWorkspaces[display] else {
        return (display, .unmanaged)
      }
      desktop.workspace = workspace
      current[display] = desktop
      return (display, .managed(workspace: workspace, isNew: isNew))
    }
  }

  /// Opens a token on the desktop `screen` shows. Returns `nil` for a full-screen app, whose Space
  /// ends when the app leaves full screen.
  private func newDesktop(on screen: NSScreen, display: DisplayID) -> Desktop? {
    let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    guard !isFullScreenWindowOnscreen(covering: CGDisplayBounds(number)) else {
      return nil
    }
    let window = NSWindow(
      contentRect: CGRect(origin: screen.frame.origin, size: CGSize(width: 1, height: 1)),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
    window.isOpaque = false
    window.backgroundColor = .clear
    window.ignoresMouseEvents = true
    window.isReleasedWhenClosed = false
    window.orderFront(nil)
    let desktop = Desktop(display: display, window: window)
    desktops.append(desktop)
    gridlockLog("spaces: new desktop on display \(display), \(desktops.count) token(s)")
    return desktop
  }
}
