// AI-generated (Claude, Gridlock M2): the seam between the engine and real windows.
import CoreGraphics
import GridlockAX
import GridlockCore

/// Window operations the engine needs.
///
/// `AXWindowBackend` implements it with AX calls on per-app executors. Tests use a fake.
/// Completions run on the main actor, after the call returns.
@MainActor
public protocol WindowBackend: AnyObject {
  /// Writes `frame` and reports the frame the app accepted, or `nil` when the window is gone.
  func setFrame(
    _ frame: CGRect, of window: WindowID, completion: @escaping @MainActor @Sendable (CGRect?) -> Void)
  /// Reads the current frame, or `nil` when the window is gone.
  func readFrame(of window: WindowID, completion: @escaping @MainActor @Sendable (FrameReport?) -> Void)
  /// Puts a hidden window back at `record.restore`, unminimized. Reports `true` only when every write
  /// succeeded and the window reads back at its restore position, away from the parking frame.
  func restore(_ record: HideRecord, completion: @escaping @MainActor @Sendable (Bool) -> Void)
  /// Minimizes or unminimizes the window. Calls for one window run in order with `setFrame`.
  func setMinimized(_ isMinimized: Bool, of window: WindowID)
  /// Brings the window to the front of its app.
  func raise(_ window: WindowID)
  /// Raises the window and makes its app frontmost, so it takes keyboard focus.
  func focus(_ window: WindowID)
  /// `true` while the window server knows the window, onscreen or not.
  func exists(_ window: WindowID) -> Bool
  /// `true` when the window is onscreen on the current desktop.
  func isOnscreen(_ window: WindowID) -> Bool
  /// The onscreen windows of all apps, front to back.
  func windowOrder() -> [WindowID]
  /// Reads where the close, minimize, and zoom buttons sit, relative to the window origin.
  /// Reports `nil` when the window has no such buttons or is gone.
  func readTitleBarButtons(of window: WindowID, completion: @escaping @MainActor @Sendable (CGRect?) -> Void)
  /// Moves the active tab of a browser window to a new window, with the browser's own menu item.
  /// Reports `.notMoved` at once when the window is unknown.
  func detachTab(
    of window: WindowID, bundleID: String, completion: @escaping @MainActor @Sendable (TabDetach) -> Void)
}

/// The frame of a window and whether it is in native full screen.
public struct FrameReport: Sendable, Equatable {
  public let frame: CGRect
  public let isFullScreen: Bool

  public init(frame: CGRect, isFullScreen: Bool) {
    self.frame = frame
    self.isFullScreen = isFullScreen
  }
}

/// A window as the tracker sees it when it is first seen or focused.
public struct WindowSnapshot: Sendable, Equatable {
  public let info: WindowInfo
  public let pid: Int32
  public let report: FrameReport
  /// Sampled after the settle delay (M0 finding 2).
  public let isOnscreen: Bool

  public init(info: WindowInfo, pid: Int32, report: FrameReport, isOnscreen: Bool) {
    self.info = info
    self.pid = pid
    self.report = report
    self.isOnscreen = isOnscreen
  }
}
