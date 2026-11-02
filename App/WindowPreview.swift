// AI-generated (Claude, OmniWM comparison follow-up): small window pictures for the tab tooltip.
import AppKit
import GridlockCore
import ScreenCaptureKit

/// Captures and caches small pictures of windows with ScreenCaptureKit, which needs the Screen
/// Recording permission. A capture of a background tab works while the window is behind another
/// window or parked, because the filter takes the window alone. Minimized windows give no picture.
@MainActor
final class WindowPreviews {
  /// A picture younger than this is shown again without a new capture.
  private static let maxAge: TimeInterval = 5
  /// The longest side of a picture, in points.
  private static let maxSide: CGFloat = 240
  private var cache: [WindowID: (image: NSImage, date: Date)] = [:]

  /// A picture of `window`, or `nil` without the permission or when the capture fails. A failed
  /// capture falls back to the last picture.
  func preview(of window: WindowID) async -> NSImage? {
    if let cached = cache[window], Date().timeIntervalSince(cached.date) < Self.maxAge {
      return cached.image
    }
    guard hasScreenRecordingAccess(), let capture = await Self.capture(window, maxSide: Self.maxSide) else {
      return cache[window]?.image
    }
    let image = NSImage(cgImage: capture.image, size: capture.size)
    cache[window] = (image, Date())
    return image
  }

  /// Drops the pictures of windows that are not in `windows`.
  func keep(_ windows: Set<WindowID>) {
    cache = cache.filter { windows.contains($0.key) }
  }

  /// A captured picture and its size in points.
  private struct Capture: @unchecked Sendable {
    // CGImage is immutable, so the hand-off from the capture task to the main actor is safe.
    let image: CGImage
    let size: CGSize
  }

  private nonisolated static func capture(_ window: WindowID, maxSide: CGFloat) async -> Capture? {
    do {
      let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
      guard let target = content.windows.first(where: { $0.windowID == CGWindowID(window) }),
        target.frame.width > 0, target.frame.height > 0
      else {
        return nil
      }
      let scale = min(1, maxSide / max(target.frame.width, target.frame.height))
      let size = CGSize(
        width: (target.frame.width * scale).rounded(), height: (target.frame.height * scale).rounded())
      let configuration = SCStreamConfiguration()
      // Two pixels per point keep the picture sharp on Retina displays.
      configuration.width = max(1, Int(size.width * 2))
      configuration.height = max(1, Int(size.height * 2))
      configuration.showsCursor = false
      let image = try await SCScreenshotManager.captureImage(
        contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: configuration)
      return Capture(image: image, size: size)
    } catch {
      return nil
    }
  }
}
