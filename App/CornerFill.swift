// AI-generated (Claude, Gridlock): corner fill. A panel behind each active window shows, in each
// rounded corner, the colour of the window just inside that corner, so the desktop does not show
// through the corner cut-outs.
import AppKit
import CoreGraphics
import GridlockCore
import ScreenCaptureKit
import SwiftUI

/// An sRGB colour with alpha, from 0 to 1.
struct RGBA: Sendable, Equatable {
  let red: Double
  let green: Double
  let blue: Double
  let alpha: Double

  var color: Color {
    Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
  }

  var nsColor: NSColor {
    NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
  }
}

/// The colours just inside the four corners of a window.
struct CornerColors: Sendable, Equatable {
  let topLeft: RGBA
  let topRight: RGBA
  let bottomLeft: RGBA
  let bottomRight: RGBA
}

/// Samples window corner colours with ScreenCaptureKit, which needs the Screen Recording permission.
///
/// A capture costs one window screenshot at 1x scale, so each window is sampled at most once per
/// `minimumInterval`. Content that changes colour (a new web page, for example) shows in the corners
/// after the next sample.
@MainActor
final class CornerSampler {
  private static let minimumInterval: TimeInterval = 2
  private var colors: [WindowID: CornerColors] = [:]
  private var lastSample: [WindowID: Date] = [:]
  private var pending: Set<WindowID> = []
  /// Called after a sample changes the colours of a window.
  var onChange: (() -> Void)?

  func colors(of window: WindowID) -> CornerColors? {
    colors[window]
  }

  /// Samples `window` unless a sample is running or was taken less than `minimumInterval` ago.
  func sampleIfDue(_ window: WindowID) {
    guard !pending.contains(window),
      Date().timeIntervalSince(lastSample[window] ?? .distantPast) >= Self.minimumInterval
    else {
      return
    }
    pending.insert(window)
    lastSample[window] = Date()
    Task {
      let result = await Self.capture(window)
      pending.remove(window)
      guard let result, colors[window] != result else {
        return
      }
      colors[window] = result
      onChange?()
    }
  }

  /// Captures the window alone, without the windows above it. Returns `nil` when the window is not
  /// on screen or the permission is missing.
  private nonisolated static func capture(_ window: WindowID) async -> CornerColors? {
    do {
      let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
      guard let target = content.windows.first(where: { $0.windowID == CGWindowID(window) }) else {
        return nil
      }
      let configuration = SCStreamConfiguration()
      configuration.width = max(1, Int(target.frame.width))
      configuration.height = max(1, Int(target.frame.height))
      configuration.showsCursor = false
      configuration.colorSpaceName = CGColorSpace.sRGB
      let image = try await SCScreenshotManager.captureImage(
        contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: configuration)
      return cornerColors(of: image)
    } catch {
      return nil
    }
  }
}

/// Reads the colours a little inside each corner: on the top and bottom edges, past the curve.
/// The points sit 4 px in from the edge to miss the 1 px window border.
private func cornerColors(of image: CGImage) -> CornerColors? {
  let width = image.width
  let height = image.height
  guard width > 8, height > 8,
    let context = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
  else {
    return nil
  }
  context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
  guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else {
    return nil
  }
  let insetX = min(32, width / 3)
  let insetY = 4
  // Rows in the context buffer run top to bottom.
  func pixel(_ x: Int, _ y: Int) -> RGBA {
    let offset = y * width * 4 + x * 4
    let alpha = Double(data[offset + 3]) / 255
    guard alpha > 0 else {
      return RGBA(red: 0, green: 0, blue: 0, alpha: 0)
    }
    return RGBA(
      red: Double(data[offset]) / 255 / alpha, green: Double(data[offset + 1]) / 255 / alpha,
      blue: Double(data[offset + 2]) / 255 / alpha, alpha: alpha)
  }
  return CornerColors(
    topLeft: pixel(insetX, insetY), topRight: pixel(width - 1 - insetX, insetY),
    bottomLeft: pixel(insetX, height - 1 - insetY),
    bottomRight: pixel(width - 1 - insetX, height - 1 - insetY))
}

/// Four corner squares in the sampled colours. The window covers all but its corner cut-outs.
struct CornerFillView: View {
  /// Larger than the largest macOS window corner radius.
  private static let size: CGFloat = 40
  let colors: CornerColors

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        square(colors.topLeft)
        Spacer(minLength: 0)
        square(colors.topRight)
      }
      Spacer(minLength: 0)
      HStack(spacing: 0) {
        square(colors.bottomLeft)
        Spacer(minLength: 0)
        square(colors.bottomRight)
      }
    }
    .accessibilityHidden(true)
  }

  private func square(_ color: RGBA) -> some View {
    Rectangle().fill(color.color).frame(width: Self.size, height: Self.size)
  }
}

/// `true` when Gridlock may capture windows.
func hasScreenRecordingAccess() -> Bool {
  CGPreflightScreenCaptureAccess()
}
