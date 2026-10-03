// AI-generated (Claude, Gridlock M0 spike): probe for cross-app header ordering (PLAN.md M0).
import AppKit
import GridlockAX

/// Puts a header panel on another app's window and checks that the panel sits directly above it.
///
/// PLAN.md depends on `order(.above, relativeTo:)` working with a window owned by another process.
/// The check reads the window-server order back with `CGWindowListCopyWindowInfo`.
@MainActor
final class HeaderPanelProbe {
  private static let headerHeight: CGFloat = 24

  private var panel: NSPanel?
  private var targetID: CGWindowID?

  /// Attaches the header panel to `window` and verifies the order.
  func attach(to window: AXElement) {
    guard let id = window.windowID, let frame = window.frame else {
      spikeLog("header: FAIL cannot read window ID or frame")
      return
    }
    targetID = id
    spikeLog("header: attach to window \(id)")
    place(axFrame: frame)
  }

  /// Re-places the header after the target moves, resizes, or comes to the front.
  func windowChanged(_ window: AXElement) {
    guard let targetID, window.windowID == targetID, let frame = window.frame else {
      return
    }
    place(axFrame: frame)
  }

  /// Re-orders the header after the target's app comes to the front.
  func appActivated() {
    guard let targetID, let panel else {
      return
    }
    panel.order(.above, relativeTo: Int(targetID))
    verifySoon()
  }

  /// Removes the header when its window no longer exists.
  ///
  /// A destroyed AX element has no readable window ID, so the check asks the window server
  /// whether the target ID still exists. Call after any destroy event and after an app quits.
  func dropIfTargetGone() {
    guard let targetID, !windowExists(targetID) else {
      return
    }
    panel?.orderOut(nil)
    self.targetID = nil
    spikeLog("header: PASS removed, target \(targetID) is gone")
  }

  private func place(axFrame: CGRect) {
    guard let targetID, let primary = NSScreen.screens.first else {
      return
    }
    let panel = panel ?? makePanel()
    self.panel = panel
    let header = CGRect(x: axFrame.minX, y: axFrame.minY, width: axFrame.width, height: Self.headerHeight)
    panel.setFrame(flipVertical(header, primaryHeight: primary.frame.height), display: true)
    panel.order(.above, relativeTo: Int(targetID))
    verifySoon()
  }

  private func verifySoon() {
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(150))
      verify()
    }
  }

  private func verify() {
    guard let targetID, let panel else {
      return
    }
    let panelID = CGWindowID(panel.windowNumber)
    let above = windowIDsAbove(targetID)
    guard let directlyAbove = above.last else {
      spikeLog("header: FAIL nothing above target \(targetID) (panel \(panelID) is below it or hidden)")
      return
    }
    let verdict = directlyAbove == panelID ? "PASS" : "FAIL"
    spikeLog("header: \(verdict) directly above \(targetID) is \(directlyAbove), panel is \(panelID)")
  }

  private func makePanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: .zero,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.level = .normal
    panel.hidesOnDeactivate = false
    panel.isFloatingPanel = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.backgroundColor = NSColor.systemIndigo.withAlphaComponent(0.85)
    let button = NSButton(
      title: "Gridlock header probe: click me", target: self, action: #selector(headerClicked))
    button.bezelStyle = .inline
    panel.contentView = button
    return panel
  }

  /// Checks the focus rule from PLAN.md: a header click must not take focus from the active app.
  @objc private func headerClicked() {
    let front = NSWorkspace.shared.frontmostApplication
    let isOwnApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
    let verdict = isOwnApp ? "FAIL Gridlock took focus" : "PASS focus stays in \(front?.localizedName ?? "?")"
    spikeLog("header click: \(verdict)")
  }
}
