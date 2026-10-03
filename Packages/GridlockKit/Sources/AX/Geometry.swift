// AI-generated (Claude, Gridlock M0 spike): coordinate conversion between AX and AppKit.
import CoreGraphics

/// Flips a rectangle between the AX coordinate space and the AppKit coordinate space.
///
/// AX and CGWindowList use a top-left origin on the primary display, with y growing down.
/// AppKit uses a bottom-left origin on the primary display, with y growing up.
/// The conversion is its own inverse, so one function serves both directions.
///
/// - Parameters:
///   - rect: The rectangle in one space.
///   - primaryHeight: The height of the primary display (`NSScreen.screens[0].frame.height`).
/// - Returns: The same rectangle in the other space.
public func flipVertical(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
  CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
}
