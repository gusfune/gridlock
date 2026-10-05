// AI-generated (Claude, Gridlock M5): hide records for parked and minimized windows (PLAN.md "Hide records").
import CoreGraphics
import GridlockCore

/// A window that Gridlock hid. The engine reports every change before the hide happens, so the app
/// can write it to `state.json` first (write-ahead) and bring the window back after a crash.
public struct HideRecord: Sendable, Equatable, Codable {
  public enum Method: String, Sendable, Codable {
    case parked, minimized
  }

  public let window: WindowID
  public let pid: Int32
  public let bundleID: String
  public let title: String
  public let method: Method
  /// The frame at the parking corner, for `parked`. After the write it is the frame the app accepted.
  public internal(set) var parkedFrame: CGRect?
  /// The cell frame the window returns to.
  public let restore: CGRect

  public init(
    window: WindowID, pid: Int32, bundleID: String, title: String, method: Method, parkedFrame: CGRect?,
    restore: CGRect
  ) {
    self.window = window
    self.pid = pid
    self.bundleID = bundleID
    self.title = title
    self.method = method
    self.parkedFrame = parkedFrame
    self.restore = restore
  }
}
