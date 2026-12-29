// AI-generated (Claude): the strip between two cells that resizes them.
import AppKit
import GridlockCore
import GridlockEngine

/// Reports a drag along `axis` as the new divider centre in AX coordinates. It never activates
/// Gridlock, and it never starts a drag of the app window below.
final class DividerView: NSView {
  private static let lineWidth: CGFloat = 2

  private let axis: Axis
  /// The divider centre on `axis`, in AX coordinates.
  var center: CGFloat = 0
  private let onDrag: (CGFloat) -> Void
  private let onEnd: () -> Void
  /// The distance from the centre to the cursor at mouse down.
  private var grabOffset: CGFloat = 0
  private var isHighlighted = false {
    didSet { needsDisplay = true }
  }

  init(axis: Axis, onDrag: @escaping (CGFloat) -> Void, onEnd: @escaping () -> Void) {
    self.axis = axis
    self.onDrag = onDrag
    self.onEnd = onEnd
    super.init(frame: .zero)
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
        owner: self))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard isHighlighted else {
      return
    }
    NSColor.controlAccentColor.setFill()
    let inset = Self.lineWidth / 2
    let line =
      axis == .horizontal
      ? CGRect(x: bounds.midX - inset, y: 0, width: Self.lineWidth, height: bounds.height)
      : CGRect(x: 0, y: bounds.midY - inset, width: bounds.width, height: Self.lineWidth)
    line.fill()
  }

  override func mouseEntered(with event: NSEvent) {
    highlight()
  }

  override func mouseMoved(with event: NSEvent) {
    highlight()
  }

  override func mouseExited(with event: NSEvent) {
    // A drag can move the cursor off the strip for a moment.
    if NSEvent.pressedMouseButtons & 1 == 0 {
      clearHighlight()
    }
  }

  override func mouseDown(with event: NSEvent) {
    grabOffset = position(of: event) - center
    highlight()
  }

  override func mouseDragged(with event: NSEvent) {
    onDrag(position(of: event) - grabOffset)
    highlight()
  }

  override func mouseUp(with event: NSEvent) {
    onEnd()
    if !bounds.contains(convert(event.locationInWindow, from: nil)) {
      clearHighlight()
    }
  }

  /// The cursor may have moved on since `event`, so the event's own location comes first.
  private func position(of event: NSEvent) -> CGFloat {
    let cursor = event.cgEvent?.location ?? cursorLocation()
    return axis == .horizontal ? cursor.x : cursor.y
  }

  /// The app below resets the cursor as the mouse moves, so each move sets it again.
  private func highlight() {
    isHighlighted = true
    (axis == .horizontal ? NSCursor.resizeLeftRight : .resizeUpDown).set()
  }

  private func clearHighlight() {
    isHighlighted = false
    NSCursor.arrow.set()
  }
}
