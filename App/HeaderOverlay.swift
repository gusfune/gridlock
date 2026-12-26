// AI-generated (Claude, Gridlock M3): one nonactivating panel per visible cell header.
import AppKit
import GridlockCore
import GridlockEngine
import GridlockHotkeys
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
/// the active window in the window's own top colour. Hover shows a lock. A click on the lock goes
/// nowhere else and uncovers the buttons for `unlockDuration`.
///
/// Empty cells (M9): a placeholder panel fills the body of an empty cell with "Drop a window here".
/// It sits just above the desktop icons, so it never covers an app window. A click focuses the cell,
/// so the next new window goes there.
///
/// Tooltips: the app is in the background, so AppKit tooltips do not show. A click-through panel
/// shows the label of the hovered control instead.
///
/// Key hints: while the user holds all modifiers of a hotkey, every tab shows the chords that reach it
/// (`KeyHints`).
@MainActor
final class HeaderOverlay {
  private static let settleDelay = Duration.milliseconds(150)
  /// Space around the title-bar buttons that the block also covers, in points.
  private static let blockMargin: CGFloat = 3
  private static let unlockDuration = Duration.seconds(15)
  private static let tooltipDelay = Duration.milliseconds(500)
  /// How often visible windows are sampled again, so corner and cover colours follow the content.
  private static let resampleInterval: TimeInterval = 3
  private static let borderWidth: CGFloat = 3
  private var panels: [CellRef: PanelSet] = [:]
  private let sampler = CornerSampler()
  private let styles = HeaderStyleStore()
  /// Windows whose title-bar buttons are uncovered, until the date.
  private var unlocked: [WindowID: Date] = [:]
  private var resampleTimer: Timer?
  private var tooltipTask: Task<Void, Never>?
  /// Hides the tooltip when a menu opens, because the tooltip can cover the menu.
  private var menuObserver: (any NSObjectProtocol)?
  private lazy var tooltipPanel = makeTooltipPanel()
  private var activeWindows: [CellRef: WindowID] = [:]
  private var reorderTask: Task<Void, Never>?
  private lazy var dropPanel = makeDropPanel()
  private lazy var borderPanel = makeBorderPanel()
  private let previews = WindowPreviews()
  /// The window the focus border sits above, for `reorder`.
  private var borderWindow: WindowID?
  /// The text in the drop preview, so the panel content is only rebuilt when it changes.
  private var dropLabel = ""
  private var dragMonitor: Any?
  private weak var engine: Engine?
  private var modifierWatcher: ModifierWatcher?
  /// The registered hotkeys. The hints only show chords that work.
  var keymap: [KeyChord: Command] = [:] {
    didSet { hints = .none }
  }
  /// The hints for the held modifiers, or `.none`.
  private var hints = KeyHints.none {
    didSet {
      if hints != oldValue {
        update()
      }
    }
  }
  /// `true` fills the corner cut-outs of active windows with the window's own colours.
  var fillsCorners = false {
    didSet {
      if fillsCorners != oldValue {
        update()
      }
    }
  }
  /// `false` draws headers, tabs, and the drop preview with square corners.
  var isRounded = true {
    didSet {
      guard isRounded != oldValue else {
        return
      }
      dropPanel.contentView = dropView(label: dropLabel)
      borderPanel.contentView = borderView()
      update()
    }
  }

  /// Debug mode: each tab shows its window ID, the number the log uses for that window.
  /// Draws the tints of unfocused headers faint.
  var fadesUnfocusedTints: Bool {
    get { styles.fadesUnfocused }
    set {
      styles.fadesUnfocused = newValue
      update()
    }
  }

  /// Gives each header with no style a random tint.
  var hasRandomTints: Bool {
    get { styles.isRandom }
    set {
      styles.isRandom = newValue
      update()
    }
  }

  var showsWindowIDs = false {
    didSet {
      if showsWindowIDs != oldValue {
        update()
      }
    }
  }

  /// Shows a picture of the window in the tooltip of a background tab.
  var showsTabPreviews = true

  var cellApps: (CellRef) -> CellApps = { _ in CellApps() }
  /// Saves a choice from the right-click menu of an empty cell.
  var onAppAction: (CellAppAction, CellRef) -> Void = { _, _ in }
  /// Draws an accent outline around the focused cell: its header and its window or empty body.
  var showsFocusBorder = false {
    didSet {
      if showsFocusBorder != oldValue {
        borderPanel.contentView = borderView()
        update()
      }
    }
  }

  /// - Parameter engine: Receives header clicks and drags.
  init(engine: Engine) {
    self.engine = engine
    allowCursorInBackground()
    watchDrags()
    menuObserver = NotificationCenter.default.addObserver(
      forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.showTooltip(nil) }
    }
    sampler.onChange = { [weak self] in self?.update() }
    modifierWatcher = ModifierWatcher { [weak self] held in
      guard let self else {
        return
      }
      hints = keyHints(keymap, held: held)
    }
    resampleTimer = Timer.scheduledTimer(withTimeInterval: Self.resampleInterval, repeats: true) {
      [weak self] _ in
      MainActor.assumeIsolated { self?.resample() }
    }
  }

  /// `true` when samples are needed: for the corner fill, or for the cover colour when Screen
  /// Recording is already granted. The cover never asks for the permission.
  private var isSampling: Bool {
    fillsCorners || hasScreenRecordingAccess()
  }

  private func resample() {
    guard isSampling else {
      return
    }
    for window in activeWindows.values {
      sampler.sampleIfDue(window)
    }
  }

  /// Shows the engine headers and the drop preview.
  func update() {
    guard let engine else {
      return
    }
    update(engine.headers)
    if let frame = engine.dropFrame {
      let label = dropText(engine.dropItem)
      if label != dropLabel {
        dropLabel = label
        dropPanel.contentView = dropView(label: label)
      }
      dropPanel.setFrame(appKitFrame(frame), display: true)
      dropPanel.orderFront(nil)
    } else {
      dropPanel.orderOut(nil)
    }
    if engine.dropItem != nil {
      NSCursor.closedHand.set()
    }
  }

  /// The drop preview text: the app that a window drop puts in the cell, or a swap for a header.
  private func dropText(_ item: DragItem?) -> String {
    switch item {
    case .window(let id):
      let bundleID = engine?.headers.lazy.flatMap(\.tabs).first { $0.id == id }?.bundleID
      let name = bundleID.flatMap {
        NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.localizedName
      }
      return "Lock \(name ?? "window") here"
    case .cell:
      return "Swap cells"
    case nil:
      return ""
    }
  }

  /// Keeps the grabbing hand while a window or a header is dragged. The app under the cursor, or
  /// the window server during a title-bar drag, sets its own cursor on each move.
  private func watchDrags() {
    dragMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in
      MainActor.assumeIsolated {
        if self?.engine?.dropItem != nil {
          NSCursor.closedHand.set()
        }
      }
    }
  }

  /// Shows `headers`, hides panels for cells that are not in the list, and fixes the order.
  private func update(_ headers: [Header]) {
    let visible = Set(headers.map(\.cell))
    for (ref, entry) in panels where !visible.contains(ref) {
      entry.panel.orderOut(nil)
      entry.block.orderOut(nil)
      entry.fill.orderOut(nil)
      entry.placeholder.orderOut(nil)
      panels[ref] = nil
    }
    activeWindows = headers.reduce(into: [:]) { $0[$1.cell] = $1.activeWindow }
    previews.keep(Set(headers.flatMap { $0.tabs.map(\.id) }))
    for header in headers {
      show(header)
    }
    showBorder(headers.first(where: \.isFocused))
    scheduleReorder()
  }

  /// Outlines `header` and its window, or hides the border. A window that still moves has no settled
  /// frame, so the border waits for the next update.
  private func showBorder(_ header: Header?) {
    guard showsFocusBorder, let header, let body = header.windowFrame ?? header.bodyFrame else {
      borderPanel.orderOut(nil)
      borderWindow = nil
      return
    }
    let outset = Self.borderWidth / 2 + 1
    borderPanel.setFrame(
      appKitFrame(header.frame.union(body).insetBy(dx: -outset, dy: -outset)), display: true)
    borderWindow = header.activeWindow
    order(borderPanel, above: borderWindow)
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
    if borderPanel.isVisible {
      order(borderPanel, above: borderWindow)
    }
    for (ref, entry) in panels {
      order(entry.panel, above: activeWindows[ref])
      if entry.block.isVisible {
        order(entry.block, above: activeWindows[ref])
      }
      if entry.fill.isVisible, let window = activeWindows[ref] {
        entry.fill.order(.below, relativeTo: Int(window))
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
    entry.host.rootView = HeaderView(
      header: header, isRounded: isRounded, showsWindowIDs: showsWindowIDs,
      style: styles.style(of: header.cell),
      actions: actions, fadesUnfocused: styles.fadesUnfocused, hint: hint(for: header))
    entry.panel.setFrame(appKitFrame(header.frame), display: true)
    order(entry.panel, above: header.activeWindow)
    if isSampling, let window = header.activeWindow {
      sampler.sampleIfDue(window)
    }
    showBlock(entry.block, for: header)
    showFill(entry.fill, for: header)
    showPlaceholder(entry.placeholder, for: header)
  }

  /// The key hints of `header`. The focused cell shows its tab chords. A neighbour cell shows its
  /// focus arrow before each tab chord. Any other cell shows the tab digits, greyed.
  private func hint(for header: Header) -> HeaderHint {
    guard !hints.isEmpty, let state = engine?.state else {
      return HeaderHint()
    }
    if header.isFocused {
      return HeaderHint(tabs: hints.tabs.mapValues { [$0] })
    }
    let directions: [Direction] = [.left, .right, .up, .down]
    let focus = directions.lazy.filter { state.neighbour($0) == header.cell }.compactMap {
      self.hints.focus[$0]
    }
    .first
    guard let focus else {
      return HeaderHint(
        tabs: hints.tabs.keys.reduce(into: [:]) { $0[$1] = ["\($1 + 1)"] }, isUnreachable: true)
    }
    return HeaderHint(tabs: hints.tabs.mapValues { [focus, $0] }, focus: focus)
  }

  /// Fills the body of a cell with no visible window: the empty-cell state, or the hidden-apps
  /// state when every tab is hidden. A click there shows the active tab, which unhides its app.
  /// Hides for a cell with a visible window.
  private func showPlaceholder(_ placeholder: NSPanel, for header: Header) {
    guard let frame = header.bodyFrame, let host = placeholder.contentView as? EmptyCellHostingView else {
      placeholder.orderOut(nil)
      return
    }
    let cell = header.cell
    let index = header.activeIndex
    let hiddenApps = header.tabs.reduce(into: [String]()) { names, tab in
      let name = appName(tab.bundleID)
      if !names.contains(name) {
        names.append(name)
      }
    }
    var apps = header.tabs.isEmpty ? cellApps(cell) : CellApps()
    if !header.isFixedLayout {
      apps.recent = []
    }
    host.rootView = EmptyCellView(
      name: header.name, slotApps: header.slotApps, cellApps: apps,
      hiddenApps: hiddenApps, isRounded: isRounded,
      onFocus: { [weak self] in
        self?.engine?.send(hiddenApps.isEmpty ? .focus(cell) : .selectTab(cell, index: index))
      },
      onLaunch: { [weak self] bundleID, url in
        if self?.engine?.openHere(bundleID: bundleID, cell: cell) == true {
          NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
      },
      onAppAction: { [weak self] action in
        self?.onAppAction(action, cell)
        self?.update()
      },
      onHover: { [weak self] in self?.showTooltip($0) })
    placeholder.setFrame(appKitFrame(frame), display: true)
    placeholder.orderFront(nil)
  }

  /// Covers the title-bar buttons of the active window, unless the user unlocked them.
  private func showBlock(_ block: NSPanel, for header: Header) {
    guard let buttons = header.titleBarButtons, let window = header.activeWindow,
      (unlocked[window] ?? .distantPast) < Date(), let view = block.contentView as? BlockView
    else {
      block.orderOut(nil)
      return
    }
    view.color = sampler.colors(of: window)?.topLeft.nsColor
    view.onUnlock = { [weak self] in self?.unlock(window) }
    let frame = buttons.insetBy(dx: -Self.blockMargin, dy: -Self.blockMargin)
    block.setFrame(appKitFrame(frame), display: true)
    order(block, above: window)
  }

  private func unlock(_ window: WindowID) {
    gridlockLog("header: title-bar buttons of window \(window) unlocked")
    unlocked[window] = Date().addingTimeInterval(TimeInterval(Self.unlockDuration.components.seconds))
    update()
    Task { [weak self] in
      try? await Task.sleep(for: Self.unlockDuration)
      self?.unlocked[window] = nil
      self?.update()
    }
  }

  private var actions: HeaderActions {
    HeaderActions(
      send: { [weak self] in self?.engine?.send($0) },
      fit: { [weak self] in self?.engine?.fitOverflow(in: $0) },
      drag: { [weak self] in self?.drag($0, isEnded: $1) },
      hover: { [weak self] in self?.showTooltip($0) },
      hoverTab: { [weak self] in self?.showTooltip($0, preview: $1) },
      setStyle: { [weak self] style, cell in
        self?.styles.set(style, for: cell)
        self?.update()
      })
  }

  /// Shows `text` under the cursor after `tooltipDelay`, or hides the tooltip for `nil`. With
  /// `preview`, the tooltip also shows a picture of that window when Gridlock can capture it.
  private func showTooltip(_ text: String?, preview window: WindowID? = nil) {
    tooltipTask?.cancel()
    guard let text else {
      tooltipPanel.orderOut(nil)
      return
    }
    tooltipTask = Task { [weak self] in
      try? await Task.sleep(for: Self.tooltipDelay)
      guard let self, !Task.isCancelled else {
        return
      }
      var image: NSImage?
      if let window, showsTabPreviews {
        image = await previews.preview(of: window)
      }
      guard !Task.isCancelled else {
        return
      }
      let host = NSHostingView(rootView: TooltipView(text: text, preview: image))
      let size = host.fittingSize
      let cursor = NSEvent.mouseLocation
      let screen = NSScreen.screens.first { $0.frame.contains(cursor) }?.visibleFrame ?? .infinite
      let x = min(max(cursor.x - size.width / 2, screen.minX), screen.maxX - size.width)
      // Below the cursor, or above it when the bottom of the screen would cut the tooltip.
      let below = cursor.y - 24 - size.height
      let y = below >= screen.minY ? below : cursor.y + 16
      tooltipPanel.contentView = host
      tooltipPanel.setFrame(CGRect(x: x, y: y, width: size.width, height: size.height), display: true)
      tooltipPanel.orderFront(nil)
    }
  }

  private func makeTooltipPanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .popUpMenu
    panel.ignoresMouseEvents = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.collectionBehavior = [.transient, .fullScreenNone]
    return panel
  }

  /// Puts the corner fill behind the active window. It hides while the window moves, and until the
  /// first sample of the window is in.
  private func showFill(_ fill: NSPanel, for header: Header) {
    guard fillsCorners, let window = header.activeWindow, let frame = header.windowFrame else {
      fill.orderOut(nil)
      return
    }
    sampler.sampleIfDue(window)
    guard let colors = sampler.colors(of: window) else {
      fill.orderOut(nil)
      return
    }
    fill.contentView = NSHostingView(rootView: CornerFillView(colors: colors))
    fill.setFrame(appKitFrame(frame), display: true)
    fill.order(.below, relativeTo: Int(window))
  }

  private func makePanel() -> PanelSet {
    let panel = makeWindowPanel()
    let host = HeaderHostingView(
      rootView: HeaderView(
        header: nil, isRounded: isRounded, showsWindowIDs: false, style: HeaderStyle(), actions: actions))
    panel.contentView = host
    let block = makeWindowPanel()
    // Explicit, so the window server does not pass clicks through the transparent pixels.
    block.ignoresMouseEvents = false
    block.acceptsMouseMovedEvents = true
    block.contentView = BlockView()
    let fill = makeWindowPanel()
    fill.ignoresMouseEvents = true
    let placeholder = makeWindowPanel()
    placeholder.level = Self.placeholderLevel
    placeholder.collectionBehavior = [.stationary, .ignoresCycle, .fullScreenNone]
    placeholder.contentView = EmptyCellHostingView(
      rootView: EmptyCellView(
        name: "", slotApps: [], cellApps: CellApps(), isRounded: isRounded, onFocus: {},
        onLaunch: { _, _ in },
        onAppAction: { _ in }, onHover: { _ in }))
    return PanelSet(panel: panel, host: host, block: block, fill: fill, placeholder: placeholder)
  }

  /// Just above the desktop icons and below every app window.
  private static let placeholderLevel = NSWindow.Level(
    rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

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
    // `.transient` keeps Mission Control from showing the panel as a blank window of its own.
    // `.ignoresCycle` keeps it out of the Cmd-` window cycle.
    panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenNone]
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
    panel.contentView = dropView(label: "")
    return panel
  }

  /// A click-through panel at the level of normal windows, so windows in front of the focused cell
  /// cover the outline.
  private func makeBorderPanel() -> NSPanel {
    let panel = makeWindowPanel()
    panel.ignoresMouseEvents = true
    panel.contentView = borderView()
    return panel
  }

  private func borderView() -> NSView {
    NSHostingView(
      rootView: RoundedRectangle(cornerRadius: isRounded ? 10 : 0)
        .strokeBorder(Color.accentColor, lineWidth: Self.borderWidth)
        .accessibilityHidden(true))
  }

  private func dropView(label: String) -> NSView {
    NSHostingView(
      rootView: RoundedRectangle(cornerRadius: isRounded ? 8 : 0)
        .fill(Color.accentColor.opacity(0.18))
        .stroke(Color.accentColor, lineWidth: 3)
        .overlay {
          if !label.isEmpty {
            Text(label).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
              .padding(.horizontal, 14).padding(.vertical, 8)
              .background(Capsule().fill(Color.accentColor))
          }
        }
        .accessibilityHidden(true))
  }

  /// Forwards a header drag with the cursor position. SwiftUI reports the drag location in the
  /// panel, so the screen position comes from `NSEvent`.
  private func drag(_ item: DragItem, isEnded: Bool) {
    let point = cursorLocation()
    if isEnded {
      engine?.dragEnded(item, at: point)
      NSCursor.arrow.set()
    } else {
      engine?.dragMoved(item, to: point)
      NSCursor.closedHand.set()
    }
  }
}

/// The panels of one cell header.
private struct PanelSet {
  let panel: NSPanel
  let host: HeaderHostingView
  /// Covers the macOS title-bar buttons.
  let block: NSPanel
  /// Fills the corner cut-outs behind the active window.
  let fill: NSPanel
  /// The empty-cell state in the body of an empty cell.
  let placeholder: NSPanel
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

/// Covers the macOS title-bar buttons in the window's top colour (PLAN.md "Title-bar buttons").
///
/// Hover shows a lock. A click never reaches the buttons below; it calls `onUnlock`, which uncovers
/// them for a while. A background app gets no cursor rects, so hover comes from a tracking area that
/// is active always. Keyboard shortcuts such as Cmd-W still reach the app.
final class BlockView: NSView {
  /// The sampled title-bar colour, or `nil` for the window background colour.
  var color: NSColor? {
    didSet {
      if color != oldValue {
        needsDisplay = true
      }
    }
  }
  var onUnlock: (() -> Void)?
  private var isHovering = false {
    didSet { needsDisplay = true }
  }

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
        rect: .zero,
        options: [.cursorUpdate, .mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
        owner: self))
  }

  override func cursorUpdate(with event: NSEvent) {
    NSCursor.operationNotAllowed.set()
  }

  override func mouseEntered(with event: NSEvent) {
    isHovering = true
    NSCursor.operationNotAllowed.set()
  }

  // The app under the cover resets the cursor as the mouse moves, so the cover sets it again.
  override func mouseMoved(with event: NSEvent) {
    NSCursor.operationNotAllowed.set()
  }

  override func mouseExited(with event: NSEvent) {
    isHovering = false
    NSCursor.arrow.set()
  }

  // The click stops here, so it never reaches the button under the panel.
  override func mouseDown(with event: NSEvent) {}

  override func mouseUp(with event: NSEvent) {
    isHovering = false
    NSCursor.arrow.set()
    onUnlock?()
  }

  override func draw(_ dirtyRect: NSRect) {
    let fill = (color ?? .windowBackgroundColor).withAlphaComponent(0.97)
    fill.setFill()
    NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    guard isHovering,
      let lock = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: bounds.height * 0.5, weight: .semibold))
    else {
      return
    }
    // Light text on a dark title bar, dark text on a light one.
    let brightness =
      fill.usingColorSpace(.sRGB).map {
        0.299 * $0.redComponent + 0.587 * $0.greenComponent + 0.114 * $0.blueComponent
      } ?? 1
    let tinted = NSImage(size: lock.size, flipped: false) { rect in
      lock.draw(in: rect)
      (brightness < 0.5 ? NSColor.white : NSColor.black).withAlphaComponent(0.75).set()
      rect.fill(using: .sourceAtop)
      return true
    }
    tinted.draw(
      in: CGRect(
        x: bounds.midX - lock.size.width / 2, y: bounds.midY - lock.size.height / 2,
        width: lock.size.width, height: lock.size.height))
  }

  override func isAccessibilityElement() -> Bool {
    true
  }

  override func accessibilityRole() -> NSAccessibility.Role? {
    .button
  }

  override func accessibilityLabel() -> String? {
    "Unlock title-bar buttons for 15 seconds"
  }

  override func accessibilityPerformPress() -> Bool {
    onUnlock?()
    return true
  }
}

/// The callbacks of a header, from the overlay.
struct HeaderActions {
  let send: (Event) -> Void
  /// Grows a cell to the size its overflowing window accepts.
  let fit: (CellRef) -> Void
  /// Receives each drag step, then the end with `isEnded` set.
  let drag: (DragItem, _ isEnded: Bool) -> Void
  /// Shows a tooltip with the text, or hides it for `nil`.
  let hover: (String?) -> Void
  /// Shows a tab tooltip with a picture of the window, or hides it for `nil` text.
  let hoverTab: (String?, WindowID) -> Void
  let setStyle: (HeaderStyle, CellRef) -> Void
}

/// A tooltip: a short label on a small rounded background.
struct TooltipView: View {
  let text: String
  /// A picture of the window above the text, for a background tab.
  var preview: NSImage?

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      if let preview {
        Image(nsImage: preview)
          .clipShape(RoundedRectangle(cornerRadius: 4))
          .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
          .accessibilityHidden(true)
      }
      Text(text)
        .font(.system(size: 11))
        .lineLimit(1)
        .frame(maxWidth: preview.map { $0.size.width }, alignment: .leading)
    }
    .padding(.horizontal, preview == nil ? 7 : 5)
    .padding(.vertical, preview == nil ? 3 : 5)
    .background(RoundedRectangle(cornerRadius: preview == nil ? 5 : 7).fill(.regularMaterial))
    .fixedSize()
  }
}

/// The tab strip and the cell controls of one header.
struct HeaderView: View {
  let header: Header?
  let isRounded: Bool
  let showsWindowIDs: Bool
  let style: HeaderStyle
  let actions: HeaderActions
  /// Draws the tint faint while the cell does not have focus.
  var fadesUnfocused = false
  var hint = HeaderHint()
  @Environment(\.accessibilityReduceMotion) private var isReduceMotion

  var body: some View {
    if let header {
      HStack(spacing: 2) {
        if showsWindowIDs {
          Text("\(header.cell.workspace)/\(header.cell.cell)")
            .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .accessibilityLabel("Cell \(header.cell.workspace)/\(header.cell.cell)")
        }
        ForEach(Array(header.tabs.enumerated()), id: \.element.id) { index, tab in
          TabButton(
            tab: tab, isActive: index == header.activeIndex && !tab.isHidden, isRounded: isRounded,
            showsWindowID: showsWindowIDs, keys: hint.tabs[index] ?? [],
            isUnreachable: hint.isUnreachable
          ) {
            actions.send(.selectTab(header.cell, index: index))
          }
          .onHover { isHovering in
            let title =
              (tab.title.isEmpty ? "Untitled" : tab.title) + (tab.isHidden ? " (hidden; click to show)" : "")
            let text = isHovering ? (showsWindowIDs ? "#\(tab.id) \(tab.bundleID): \(title)" : title) : nil
            // The active window is in view below the header, so only background tabs get a picture.
            if index == header.activeIndex && !tab.isHidden {
              actions.hover(text)
            } else {
              actions.hoverTab(text, tab.id)
            }
          }
          .simultaneousGesture(dragGesture(.window(tab.id)))
        }
        if header.tabs.isEmpty {
          Text(header.name).font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 6)
        }
        Spacer(minLength: 4)
        if header.isOverflowing {
          Button {
            actions.fit(header.cell)
          } label: {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10))
              .foregroundStyle(.orange).frame(width: 18, height: 18)
          }
          .buttonStyle(.borderless)
          .hoverHighlight(cornerRadius: isRounded ? 4 : 0)
          .onHover { actions.hover($0 ? "The window is bigger than its cell. Click to grow the cell." : nil) }
          .accessibilityLabel("Window bigger than cell. Grow the cell to fit.")
        }
        if !header.isFixedLayout {
          control(
            header.hasTabs ? "square.stack.fill" : "square.stack",
            header.hasTabs
              ? "Tabs are on: new windows stack in this cell as tabs.\nClick to turn tabs off."
              : "Tabs are off: a new window splits this cell.\nClick to turn tabs on.",
            .toggleTabs, header)
        }
        control(
          header.isFixedLayout ? "lock.fill" : "lock.open",
          header.isFixedLayout
            ? "Fixed grid is on: new windows never split a cell.\nClick to turn it off."
            : "Fixed grid is off: a new window can split a cell.\nClick to keep this grid.",
          .setFixedLayout(workspace: header.cell.workspace, isOn: !header.isFixedLayout), header)
        control("rectangle.split.2x1", "Split horizontal", .split(.horizontal), header)
        control("rectangle.split.1x2", "Split vertical", .split(.vertical), header)
        control("arrow.left.and.right", "Expand horizontal", .expand(.horizontal), header)
        control("arrow.up.and.down", "Expand vertical", .expand(.vertical), header)
        if header.isRemovable {
          control("xmark.square", "Remove cell", .removeCell, header)
        }
        styleMenu(header.cell)
      }
      .padding(.horizontal, 4)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(background(header))
      .overlay { FocusHintBadge(chord: header.tabs.isEmpty ? hint.focus : nil) }
      .animation(isReduceMotion ? nil : .snappy(duration: 0.18), value: hint)
      .contentShape(Rectangle())
      .gesture(dragGesture(.cell(header.cell)))
      .accessibilityHint("Drag a tab or the header onto another cell")
    }
  }

  /// The header background in the cell's style: solid or see-through, with an optional tint.
  private func background(_ header: Header) -> some View {
    let shape = RoundedRectangle(cornerRadius: isRounded ? 6 : 0)
    let isFocused = header.isFocused
    let fade = fadesUnfocused && !isFocused ? 0.3 : 1
    let app =
      header.tabs.indices.contains(header.activeIndex) ? header.tabs[header.activeIndex].bundleID : nil
    return ZStack {
      if style.isOpaque {
        shape.fill(Color(nsColor: .windowBackgroundColor))
      } else {
        shape.fill(.regularMaterial)
      }
      if let tint = style.tintColor(appBundleID: app) {
        shape.fill(tint.opacity((style.isOpaque ? 0.45 : 0.3) * fade))
      }
      if let colors = style.shimmer {
        ShimmerFill(colors: colors, shape: shape, opacity: (style.isOpaque ? 0.55 : 0.4) * fade)
      }
      shape.stroke(isFocused ? Color.accentColor : .clear, lineWidth: 1.5)
    }
  }

  /// The style button: background (opaque or transparent) and tint, for this header only.
  private func styleMenu(_ cell: CellRef) -> some View {
    Menu {
      Section("Background") {
        ForEach([false, true], id: \.self) { isOpaque in
          Toggle(
            isOpaque ? "Opaque" : "Transparent",
            isOn: Binding(
              get: { style.isOpaque == isOpaque },
              set: { _ in
                var next = style
                next.isOpaque = isOpaque
                actions.setStyle(next, cell)
              }))
        }
      }
      Section("Tint") {
        ForEach([nil] + HeaderStyle.tints, id: \.self) { (tint: String?) in
          Toggle(
            HeaderStyle.title(of: tint),
            isOn: Binding(
              get: { style.tint == tint },
              set: { _ in
                var next = style
                next.tint = tint
                actions.setStyle(next, cell)
              }))
        }
      }
    } label: {
      Image(systemName: "pencil").font(.system(size: 10)).frame(width: 18, height: 18)
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    // AppKit draws a borderless menu and ignores modifiers on its label, so hover sits outside.
    .hoverHighlight(cornerRadius: isRounded ? 4 : 0)
    .onHover { actions.hover($0 ? "Header style" : nil) }
    .accessibilityLabel("Header style")
  }

  /// A drag that starts after 6 pt, so a click on a tab or a control stays a click.
  private func dragGesture(_ item: DragItem) -> some Gesture {
    DragGesture(minimumDistance: 6)
      .onChanged { _ in actions.drag(item, false) }
      .onEnded { _ in actions.drag(item, true) }
  }

  /// A cell control. It focuses the cell first, because Core commands act on the focused cell.
  private func control(_ symbol: String, _ label: String, _ event: Event, _ header: Header) -> some View {
    Button {
      actions.send(.focus(header.cell))
      actions.send(event)
    } label: {
      Image(systemName: symbol).font(.system(size: 10)).frame(width: 18, height: 18)
    }
    .buttonStyle(.borderless)
    // A borderless button is an AppKit button that takes the hover, so hover sits outside it.
    .hoverHighlight(cornerRadius: isRounded ? 4 : 0)
    .onHover { actions.hover($0 ? label : nil) }
    .accessibilityLabel(label)
  }
}

/// One tab: the app icon and the window title.
private struct TabButton: View {
  let tab: Header.Tab
  let isActive: Bool
  let isRounded: Bool
  let showsWindowID: Bool
  /// The keycaps that reach the tab while hotkey modifiers are held, in press order. They take the
  /// place of the icon.
  let keys: [String]
  /// Draws the keycaps grey, for a tab that no chord reaches.
  let isUnreachable: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        if !keys.isEmpty {
          HStack(spacing: 2) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
              Keycap(text: key, isDimmed: isUnreachable)
            }
          }
          .transition(.scale(scale: 0.6).combined(with: .opacity))
        } else if let icon = appIcon(tab.bundleID) {
          Image(nsImage: icon).resizable().frame(width: 14, height: 14).accessibilityHidden(true)
            .transition(.opacity)
        }
        if showsWindowID {
          Text("#\(tab.id)").font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
        }
        Text(tab.title.isEmpty ? "Untitled" : tab.title).font(.system(size: 11)).lineLimit(1)
      }
      .padding(.horizontal, 6)
      .frame(maxWidth: 220, minHeight: 20)
      .background(
        RoundedRectangle(cornerRadius: isRounded ? 4 : 0).fill(
          isActive ? Color.primary.opacity(0.15) : .clear)
      )
      .opacity(tab.isHidden ? 0.45 : 1)
      .hoverHighlight(cornerRadius: isRounded ? 4 : 0)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(tab.title.isEmpty ? "Untitled tab" : tab.title)
    .accessibilityValue(tab.isHidden ? "Hidden" : "")
    .accessibilityAddTraits(isActive ? .isSelected : [])
  }
}

/// The key hints of one header, from `KeyHints`.
struct HeaderHint: Equatable {
  /// Tab index to the keycaps that reach the tab, in press order: `⌃⌥2` in the focused cell,
  /// `⌃⌥⇧→` then `⌃⌥2` in a neighbour cell, and the digit alone in any other cell.
  var tabs: [Int: [String]] = [:]
  /// `true` when no chord reaches this cell from the focused cell.
  var isUnreachable = false
  /// The chord that focuses this cell, for the badge of an empty neighbour cell.
  var focus: String?
}

/// A key on a small keycap, sized to the 14 pt tab icon. Accent-coloured, or grey when dimmed.
private struct Keycap: View {
  let text: String
  var isDimmed = false

  var body: some View {
    Text(text)
      .font(.system(size: 10, weight: .bold, design: .rounded)).monospacedDigit()
      .foregroundStyle(.white)
      .padding(.horizontal, 3)
      .frame(minWidth: 14, minHeight: 14)
      .background(
        RoundedRectangle(cornerRadius: 3.5).fill(isDimmed ? Color.secondary.opacity(0.6) : Color.accentColor)
          .shadow(color: .black.opacity(0.3), radius: 0, y: 1)
      )
      .fixedSize()
      .accessibilityHidden(true)
  }
}

/// The focus chord of an empty neighbour cell, centred on its header. A cell with tabs shows the
/// chord on each tab instead.
private struct FocusHintBadge: View {
  let chord: String?

  var body: some View {
    if let chord {
      HStack(spacing: 4) {
        Keycap(text: chord)
        Text("Focus").font(.system(size: 11, weight: .medium))
      }
      .padding(.horizontal, 6)
      .padding(.vertical, 2)
      .background(Capsule().fill(.thickMaterial))
      .overlay(Capsule().stroke(Color.accentColor.opacity(0.6), lineWidth: 1))
      .fixedSize()
      .allowsHitTesting(false)
      .transition(.scale(scale: 0.85).combined(with: .opacity))
      .accessibilityHidden(true)
    }
  }
}

/// The app icon for a bundle ID, cached because the header redraws on every change.
@MainActor
func appIcon(_ bundleID: String) -> NSImage? {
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

/// A band of colours that slides along the header without end. With Reduce Motion on, it stands
/// still.
///
/// The gradient is two loops wide and moves left by one loop per period, so its start and end look
/// the same and the motion has no jump. Redraws are capped at 30 per second to keep many headers cheap.
private struct ShimmerFill<S: Shape>: View {
  /// The time for one loop of the colours to cross the header.
  private static var period: Double { 4 }

  let colors: [Color]
  let shape: S
  let opacity: Double
  @Environment(\.accessibilityReduceMotion) private var isReduceMotion

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: isReduceMotion)) { context in
      let phase =
        isReduceMotion
        ? 0
        : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.period)
          / Self.period
      GeometryReader { geometry in
        LinearGradient(colors: colors + colors.dropFirst(), startPoint: .leading, endPoint: .trailing)
          .frame(width: geometry.size.width * 2)
          .offset(x: -phase * geometry.size.width)
      }
      .clipShape(shape)
      .opacity(opacity)
    }
    .allowsHitTesting(false)
  }
}

/// Lets Gridlock set the cursor while another app is active. Without it, macOS ignores
/// `NSCursor.set()` from a background app, so the cursors of the covers and headers never show.
///
/// This uses the private CoreGraphics call `CGSSetConnectionProperty` with the
/// "SetsCursorInBackground" key. It is looked up at run time, so a macOS without it only loses the
/// cursor change.
@MainActor
private func allowCursorInBackground() {
  typealias DefaultConnection = @convention(c) () -> Int32
  typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
  let handle = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
  guard let connectionSymbol = dlsym(handle, "_CGSDefaultConnection"),
    let setSymbol = dlsym(handle, "CGSSetConnectionProperty")
  else {
    gridlockLog("header: background cursor not available")
    return
  }
  let connection = unsafeBitCast(connectionSymbol, to: DefaultConnection.self)()
  let result = unsafeBitCast(setSymbol, to: SetProperty.self)(
    connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
  if result != 0 {
    gridlockLog("header: background cursor refused, error \(result)")
  }
}

/// A light fill and the pointing-hand cursor while the mouse is over a tab or a header button.
private struct HoverHighlight: ViewModifier {
  let cornerRadius: CGFloat
  @State private var isHovering = false

  func body(content: Content) -> some View {
    content
      .background(
        RoundedRectangle(cornerRadius: cornerRadius).fill(Color.primary.opacity(isHovering ? 0.1 : 0))
      )
      // The app under the header resets the cursor as the mouse moves, so each move sets it again.
      .onContinuousHover { phase in
        switch phase {
        case .active:
          isHovering = true
          // A drag that starts on a tab keeps the grabbing hand, set by the overlay.
          if NSEvent.pressedMouseButtons & 1 == 0 {
            NSCursor.pointingHand.set()
          }
        case .ended:
          isHovering = false
          NSCursor.arrow.set()
        }
      }
  }
}

extension View {
  fileprivate func hoverHighlight(cornerRadius: CGFloat) -> some View {
    modifier(HoverHighlight(cornerRadius: cornerRadius))
  }
}
