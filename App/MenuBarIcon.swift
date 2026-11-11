// AI-generated (Claude): the menu bar glyph. Prompt context: replace `square.grid.2x2` with the
// app's own layout, one tall cell and two stacked cells, the top one snapped into place.
import AppKit

/// The menu bar glyph: a tall left cell and two stacked right cells. The top-right cell sits 1 pt
/// up and right, as the window locked into its cell in the app icon does. A template image, so
/// macOS colours it for light and dark menu bars and for the highlighted state.
@MainActor
func menuBarIcon() -> NSImage {
  let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
    NSColor.black.setFill()
    // The base grid has 1 pt margins and 2 pt gaps. Points are in AppKit coordinates, origin at the
    // bottom left.
    for rect in [
      NSRect(x: 1, y: 1, width: 7, height: 14),
      NSRect(x: 10, y: 1, width: 7, height: 6),
      NSRect(x: 11, y: 10, width: 7, height: 6),
    ] {
      NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
    }
    return true
  }
  image.isTemplate = true
  image.accessibilityDescription = "Gridlock"
  return image
}
