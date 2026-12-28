// AI-generated (Claude, Gridlock M2): `WindowBackend` over AX, with one executor per app.
import CoreGraphics
import Dispatch
import GridlockAX
import GridlockCore

/// Maps window IDs to AX elements and runs every AX call on the executor of the owning app.
@MainActor
public final class AXWindowBackend: WindowBackend {
  private var windows: [WindowID: (pid: Int32, element: AXElement)] = [:]
  private var executors: [Int32: AppExecutor] = [:]

  public init() {}

  /// The serial executor of `pid`. Created on first use.
  public func executor(for pid: Int32) -> AppExecutor {
    if let executor = executors[pid] {
      return executor
    }
    let executor = AppExecutor(pid: pid)
    executors[pid] = executor
    return executor
  }

  /// The element registered for `id`.
  public func element(of id: WindowID) -> AXElement? {
    windows[id]?.element
  }

  /// Unregisters the window whose element is `element`, and returns its ID. `CFEqual` needs no IPC,
  /// so it works on a destroyed element.
  public func removeWindow(of element: AXElement) -> WindowID? {
    guard let id = windows.first(where: { CFEqual($0.value.element.raw, element.raw) })?.key else {
      return nil
    }
    windows[id] = nil
    return id
  }

  /// Registers the element of a window, so writes can reach it.
  public func register(_ element: AXElement, id: WindowID, pid: Int32) {
    windows[id] = (pid, element)
  }

  /// Drops the windows of `pid` that the window server no longer knows.
  public func removeMissing(pid: Int32) {
    for (id, window) in windows where window.pid == pid && !windowExists(id) {
      windows[id] = nil
    }
  }

  /// Drops all windows and the executor of a terminated app.
  public func removeApp(pid: Int32) {
    windows = windows.filter { $0.value.pid != pid }
    executors[pid] = nil
  }

  public func setFrame(
    _ frame: CGRect, of window: WindowID, completion: @escaping @MainActor @Sendable (CGRect?) -> Void
  ) {
    guard let (pid, element) = windows[window] else {
      DispatchQueue.main.async { completion(nil) }
      return
    }
    executor(for: pid).run(
      {
        element.setFrame(frame)
        return element.frame
      }, then: completion)
  }

  public func restore(_ record: HideRecord, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
    guard let (pid, element) = windows[record.window] else {
      DispatchQueue.main.async { completion(false) }
      return
    }
    executor(for: pid).run(
      {
        // `setFrame` alone reports the frame read back even when the write fails, so each error counts.
        let unminimized = record.method == .minimized ? element.setMinimized(false) : .success
        let moved = element.setFrame(record.restore)
        guard unminimized == .success, moved == .success, element.isMinimized != true,
          let frame = element.frame
        else {
          return false
        }
        let isAtRestore =
          abs(frame.minX - record.restore.minX) <= 1 && abs(frame.minY - record.restore.minY) <= 1
        let isParked = record.parkedFrame.map {
          abs(frame.minX - $0.minX) <= 1 && abs(frame.minY - $0.minY) <= 1
        }
        return isAtRestore && isParked != true
      }, then: completion)
  }

  public func readFrame(
    of window: WindowID, completion: @escaping @MainActor @Sendable (FrameReport?) -> Void
  ) {
    guard let (pid, element) = windows[window] else {
      DispatchQueue.main.async { completion(nil) }
      return
    }
    executor(for: pid).run({ element.frameReport }, then: completion)
  }

  public func setMinimized(_ isMinimized: Bool, of window: WindowID) {
    guard let (pid, element) = windows[window] else {
      return
    }
    executor(for: pid).run({ element.setMinimized(isMinimized) }, then: { _ in })
  }

  public func raise(_ window: WindowID) {
    guard let (pid, element) = windows[window] else {
      return
    }
    executor(for: pid).run({ element.raise() }, then: { _ in })
  }

  public func focus(_ window: WindowID) {
    guard let (pid, element) = windows[window] else {
      return
    }
    executor(for: pid).run({ element.focus(pid: pid) }, then: { _ in })
  }

  public func readTitleBarButtons(
    of window: WindowID, completion: @escaping @MainActor @Sendable (CGRect?) -> Void
  ) {
    guard let (pid, element) = windows[window] else {
      DispatchQueue.main.async { completion(nil) }
      return
    }
    executor(for: pid).run(
      { () -> CGRect? in
        // Each button is a separate AX read. A window that moves between the reads (a tab that
        // Chrome is still dragging out) gives a smeared union, so a moving window reads as no buttons.
        guard let frame = element.frame, let buttons = element.titleBarButtonsFrame, element.frame == frame
        else {
          return nil
        }
        return buttons.offsetBy(dx: -frame.minX, dy: -frame.minY)
      }, then: completion)
  }

  public func detachTab(
    of window: WindowID, bundleID: String, completion: @escaping @MainActor @Sendable (TabDetach) -> Void
  ) {
    guard let (pid, element) = windows[window] else {
      DispatchQueue.main.async { completion(.notMoved) }
      return
    }
    executor(for: pid).run(
      { BrowserTabs.detachActiveTab(of: element, id: window, pid: pid, bundleID: bundleID) }, then: completion
    )
  }

  public func exists(_ window: WindowID) -> Bool {
    windowExists(window)
  }

  public func isOnscreen(_ window: WindowID) -> Bool {
    onscreenWindowIDs().contains(window)
  }

  public func windowOrder() -> [WindowID] {
    frontToBackWindows()
  }
}

extension AXElement {
  /// The frame and full-screen state, or `nil` when the window is gone. Blocking AX call.
  var frameReport: FrameReport? {
    frame.map { FrameReport(frame: $0, isFullScreen: isFullScreen) }
  }
}
