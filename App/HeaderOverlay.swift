// AI-generated (Claude, Gridlock M3): one nonactivating panel per visible cell header.
import AppKit
import GridlockCore
import GridlockEngine
import SwiftUI

/// Shows the cell headers that the engine reports.
///
/// Each panel sits at `.normal` level, ordered just above the active window of its cell (M0
/// header probe). A panel never activates Gridlock, so a click keeps the managed app frontmost.
/// Raises and app activation finish after the engine reports a change, and they put the window
/// above its panel. So the overlay orders the panels again after `settleDelay`. That pass waits
/// while a mouse button is down, because a reorder during a window drag cancels the drag.
///
/// Drags (M4): drag a tab onto another cell to move its window there, or drag the header background
/// onto another cell to swap the cells. A highlight panel previews the drop target, for header
/// drags and for windows dragged by their title bar.
///
/// Title-bar block (M7): a second panel per header covers the close, minimize, and zoom buttons of
/// the active window, so a click on them does nothing and the cursor shows "not allowed".
@MainActor
final class HeaderOverlay {
  private static let settleDelay = Duration.milliseconds(150)
  /// Space around the title-bar buttons that the block also covers, in points.
  private static let blockMargin: CGFloat = 3
  private var panels: [CellRef: (panel: NSPanel, host: HeaderHostingView, block: NSPanel)] = [:]
  private var activeWindows: [CellRef: WindowID] = [:]
  private var reorderTask: Task<Void, Never>?
  private lazy var dropPanel = makeDropPanel()
  private weak var engine: Engine?

  /// - Parameter engine: Receives header clicks and drags.
  init(engine: Engine) {
    self.engine = engine
  }

  /// Shows the engine headers and the drop preview.
  func update() {
    guard let engine else {
      return
    }
    update(engine.headers)
    if let frame = engine.dropFrame {
      dropPanel.setFrame(appKitFrame(frame), display: true)
      dropPanel.orderFront(nil)
    } else {
      dropPanel.orderOut(nil)
    }
  }

  /// Shows `headers`, hides panels for cells that are not in the list, and fixes the order.
  private func update(_ headers: [Header]) {
    let visible = Set(headers.map(\.cell))
    for (ref, entry) in panels where !visible.contains(ref) {
      entry.panel.orderOut(nil)
      entry.block.orderOut(nil)
      panels[ref] = nil
    }
    activeWindows = headers.reduce(into: [:]) { $0[$1.cell] = $1.activeWindow }
    for header in headers {
      show(header)
    }
    scheduleReorder()
  }

  /// Orders every panel above its active window again after `settleDelay` and after the mouse
  /// buttons are up. Repeated calls in that time give one pass.
  func scheduleReorder() {
    reorderTask?.cancel()
    reorderTask = Task { [weak self] in
      repeat {
        try? await Task.sleep(for: Self.settleDelay)
      } while NSEvent.pressedMouseButtons != 0 && !Task.isCancelled
      guard !Task.isCancelled else {
        return
      }
      self?.reorder()
    }
  }

  private func reorder() {
    for (ref, entry) in panels {
      order(entry.panel, above: activeWindows[ref])
      if entry.block.isVisible {
        order(entry.block, above: activeWindows[ref])
      }
    }
  }

  private func order(_ panel: NSPanel, above window: WindowID?) {
    if let window {
      panel.order(.above, relativeTo: Int(window))
    } else {
      panel.orderFront(nil)
    }
  }

  private func show(_ header: Header) {
    let entry = panels[header.cell] ?? makePanel()
    panels[header.cell] = entry
    entry.host.rootView = HeaderView(header: header, send: send, drag: drag, close: close)
    entry.panel.setFrame(appKitFrame(header.frame), display: true)
    order(entry.panel, above: header.activeWindow)
    if let buttons = header.titleBarButtons {
      let frame = buttons.insetBy(dx: -Self.blockMargin, dy: -Self.blockMargin)
      entry.block.setFrame(appKitFrame(frame), display: true)
      order(entry.block, above: header.activeWindow)
    } else {
      entry.block.orderOut(nil)
    }
  }

  private func makePanel() -> (panel: NSPanel, host: HeaderHostingView, block: NSPanel) {
    let panel = makeWindowPanel()
    let host = HeaderHostingView(rootView: HeaderView(header: nil, send: send, drag: drag, close: close))
    panel.contentView = host
    let block = makeWindowPanel()
    // Explicit, so the window server does not pass clicks through the transparent pixels.
    block.ignoresMouseEvents = false
    block.contentView = BlockView()
    return (panel, host, block)
  }

  /// A panel that sits at `.normal` level next to a managed window and never activates Gridlock.
  private func makeWindowPanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .normal
    panel.hidesOnDeactivate = false
    panel.isFloatingPanel = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.isReleasedWhenClosed = false
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = false
    panel.collectionBehavior = [.managed, .fullScreenNone]
    return panel
  }

  /// A click-through panel above normal windows that outlines the drop target.
  private func makeDropPanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .floating
    panel.ignoresMouseEvents = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = false
    panel.collectionBehavior = [.transient, .fullScreenNone]
    panel.contentView = NSHostingView(
      rootView: RoundedRectangle(cornerRadius: 8)
        .fill(Color.accentColor.opacity(0.18))
        .stroke(Color.accentColor, lineWidth: 3)
        .accessibilityHidden(true))
    return panel
  }

  private func send(_ event: Event) {
    engine?.send(event)
  }

  private func close(_ window: WindowID) {
    engine?.close(window)
  }

  /// Forwards a header drag with the cursor position. SwiftUI reports the drag location in the
  /// panel, so the screen position comes from `NSEvent`.
  private func drag(_ item: DragItem, isEnded: Bool) {
    let point = cursorLocation()
    if isEnded {
      engine?.dragEnded(item, at: point)
    } else {
      engine?.dragMoved(item, to: point)
    }
  }
}

/// Converts an AX frame (top-left origin on the primary display) to AppKit coordinates.
private func appKitFrame(_ frame: CGRect) -> CGRect {
  let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
  return CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
}

/// Takes the first click, so a header button works while another app is frontmost.
final class HeaderHostingView: NSHostingView<HeaderView> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }
}

/// Covers the macOS title-bar buttons: it dims them, swallows clicks, and shows the "not allowed"
/// cursor (PLAN.md "Title-bar buttons").
///
/// A background app gets no cursor rects, so the cursor comes from a tracking area that is active
/// always. Keyboard shortcuts such as Cmd-W still reach the app.
final class BlockView: NSView {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas {
      removeTrackingArea(area)
    }
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.cursorUpdate, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
        owner: self))
  }

  override func cursorUpdate(with event: NSEvent) {
    NSCursor.operationNotAllowed.set()
  }

  override func mouseEntered(with event: NSEvent) {
    NSCursor.operationNotAllowed.set()
  }

  override func mouseExited(with event: NSEvent) {
    NSCursor.arrow.set()
  }

  override func mouseMoved(with event: NSEvent) {
    NSCursor.operationNotAllowed.set()
  }

  // Swallow the click, so it never reaches the button under the panel.
  override func mouseDown(with event: NSEvent) {
    NSCursor.operationNotAllowed.set()
  }

  override func mouseUp(with event: NSEvent) {}

  override func draw(_ dirtyRect: NSRect) {
    NSColor.windowBackgroundColor.withAlphaComponent(0.7).setFill()
    NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
  }

  override func isAccessibilityElement() -> Bool {
    false
  }
}

/// The tab strip and the cell controls of one header.
struct HeaderView: View {
  let header: Header?
  let send: (Event) -> Void
  /// Receives each drag step, then the end with `isEnded` set.
  let drag: (DragItem, _ isEnded: Bool) -> Void
  /// Presses the close button of a window.
  let close: (WindowID) -> Void

  var body: some View {
    if let header {
      HStack(spacing: 2) {
        windowControls(header)
        ForEach(Array(header.tabs.enumerated()), id: \.element.id) { index, tab in
          TabButton(tab: tab, isActive: index == header.activeIndex) {
            send(.selectTab(header.cell, index: index))
          }
          .simultaneousGesture(dragGesture(.window(tab.id)))
        }
        if header.tabs.isEmpty {
          Text(header.name).font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 6)
        }
        Spacer(minLength: 4)
        if header.isOverflowing {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
            .help("The window is bigger than its cell")
            .accessibilityLabel("Window bigger than cell")
        }
        control("rectangle.split.2x1", "Split horizontal", .split(.horizontal), header)
        control("rectangle.split.1x2", "Split vertical", .split(.vertical), header)
        control("arrow.left.and.right", "Expand horizontal", .expand(.horizontal), header)
        control("arrow.up.and.down", "Expand vertical", .expand(.vertical), header)
      }
      .padding(.horizontal, 4)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(
        RoundedRectangle(cornerRadius: 6)
          .fill(.regularMaterial)
          .stroke(header.isFocused ? Color.accentColor : .clear, lineWidth: 1.5)
      )
      .contentShape(Rectangle())
      .gesture(dragGesture(.cell(header.cell)))
      .accessibilityHint("Drag a tab or the header onto another cell")
    }
  }

  /// Close, minimize, and zoom for the active window (M8). They replace the blocked macOS buttons.
  ///
  /// Minimize shows the next tab, so the window stays in the cell as an inactive tab. A cell with one
  /// tab has nothing to show instead, so the button is off there.
  @ViewBuilder
  private func windowControls(_ header: Header) -> some View {
    if let window = header.activeWindow {
      HStack(spacing: 0) {
        WindowControl(symbol: "xmark", label: "Close window", tint: .red) {
          close(window)
        }
        WindowControl(symbol: "minus", label: "Minimize to a background tab", tint: .yellow) {
          send(.focus(header.cell))
          send(.selectTab(header.cell, index: (header.activeIndex + 1) % header.tabs.count))
        }
        .disabled(header.tabs.count < 2)
        WindowControl(symbol: "plus", label: "Zoom", tint: .green) {
          send(.focus(header.cell))
          send(.expand(.zoom))
        }
      }
      .padding(.trailing, 4)
    }
  }

  /// A drag that starts after 6 pt, so a click on a tab or a control stays a click.
  private func dragGesture(_ item: DragItem) -> some Gesture {
    DragGesture(minimumDistance: 6)
      .onChanged { _ in drag(item, false) }
      .onEnded { _ in drag(item, true) }
  }

  /// A cell control. It focuses the cell first, because Core commands act on the focused cell.
  private func control(_ symbol: String, _ label: String, _ event: Event, _ header: Header) -> some View {
    Button {
      send(.focus(header.cell))
      send(event)
    } label: {
      Image(systemName: symbol).font(.system(size: 10)).frame(width: 18, height: 18)
    }
    .buttonStyle(.borderless)
    .help(label)
    .accessibilityLabel(label)
  }
}

/// A round window button in the colour of the macOS button it replaces. The symbol shows on hover,
/// as on macOS, and always for VoiceOver through the label.
private struct WindowControl: View {
  let symbol: String
  let label: String
  let tint: Color
  let action: () -> Void
  @State private var isHovering = false
  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    Button(action: action) {
      ZStack {
        Circle().fill(isEnabled ? tint : Color.secondary.opacity(0.35)).frame(width: 12, height: 12)
        Image(systemName: symbol)
          .font(.system(size: 7, weight: .bold))
          .foregroundStyle(.black.opacity(0.6))
          .opacity(isHovering && isEnabled ? 1 : 0)
      }
      .frame(width: 20, height: 20)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { isHovering = $0 }
    .help(label)
    .accessibilityLabel(label)
  }
}

/// One tab: the app icon and the window title.
private struct TabButton: View {
  let tab: Header.Tab
  let isActive: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        if let icon = appIcon(tab.bundleID) {
          Image(nsImage: icon).resizable().frame(width: 14, height: 14).accessibilityHidden(true)
        }
        Text(tab.title.isEmpty ? "Untitled" : tab.title).font(.system(size: 11)).lineLimit(1)
      }
      .padding(.horizontal, 6)
      .frame(maxWidth: 220, minHeight: 20)
      .background(RoundedRectangle(cornerRadius: 4).fill(isActive ? Color.primary.opacity(0.15) : .clear))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(tab.title.isEmpty ? "Untitled tab" : tab.title)
    .accessibilityAddTraits(isActive ? .isSelected : [])
  }
}

/// The app icon for a bundle ID, cached because the header redraws on every change.
@MainActor
private func appIcon(_ bundleID: String) -> NSImage? {
  if let cached = iconCache[bundleID] {
    return cached
  }
  let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map {
    NSWorkspace.shared.icon(forFile: $0.path)
  }
  iconCache[bundleID] = icon
  return icon
}

@MainActor private var iconCache: [String: NSImage?] = [:]
