// AI-generated (Claude, Gridlock M2): the engine loop. OS events and commands go through the Core
// reducer, and the resulting effects become window writes through a `WindowBackend`.
import CoreGraphics
import GridlockCore

/// Owns the Core state and keeps real windows at their cell frames.
///
/// Responsibilities beyond the reducer:
/// - Echo suppression: a move event whose frame matches the last accepted frame is Gridlock's own
///   write. Move events that arrive while a write is in flight are ignored, and the write
///   completion checks the result.
/// - Snap-back: an unexpected move or resize is written back. After `maxSnapBacks` for one
///   placement, the engine accepts the app's frame, so an app that fights cannot cause a loop.
/// - Overflow (PLAN.md "Min-size conflicts"): a result bigger than the request is retried once,
///   then anchored at the cell top-left at the accepted size. That size is reused for the same
///   cell size, so there is no resize loop.
/// - Unmanaged windows: offscreen, full-screen, and windows on a suspended display are not placed.
/// - Focus: after a command, the active window of the focused cell takes keyboard focus.
/// - Drops (M4): a window dragged with the mouse, a header tab, or a whole header drops on the cell
///   under the cursor. `dropTarget` tells the overlay where to show the preview.
/// - Hiding (M5): windows of hidden workspaces park at a display corner or minimize. `onHide`
///   receives the hide records before each hide, and again after each unhide completes.
@MainActor
public final class Engine {
  /// The unexpected moves the engine writes back for one placement before it gives up.
  public static let maxSnapBacks = 3

  public private(set) var state: State
  /// Called after every change that the header overlay shows.
  public var onChange: (() -> Void)?
  /// Receives all hide records when they change. Called before a hide starts (write-ahead).
  public var onHide: (([HideRecord]) -> Void)?
  /// The windows that Gridlock hid and has not brought back yet.
  public private(set) var hideRecords: [WindowID: HideRecord] = [:]
  /// Picks the cell of a window that appears, before rules apply (M6 restore hints). The second
  /// argument is the window's creation order: the rank of its ID among the app's managed windows.
  public var restoreHint: ((WindowSnapshot, Int) -> RestoreTarget?)?
  /// `false` after `restoreAll`. The engine then ignores all input.
  public private(set) var isManaging = true
  private let backend: WindowBackend
  private let log: (String) -> Void

  /// Owner process of each managed window.
  private var owners: [WindowID: Int32] = [:]
  /// The app and the current title of each managed window, for the headers.
  private var infos: [WindowID: WindowInfo] = [:]
  /// The header frame of each visible cell, from the Core header effects.
  private var headerFrames: [CellRef: CGRect] = [:]
  /// Where the close, minimize, and zoom buttons sit, relative to the window origin (PLAN.md
  /// "Title-bar buttons"). A window without the buttons maps to `nil`.
  private var titleBarButtons: [WindowID: CGRect?] = [:]
  /// Placement of each managed window on a visible workspace.
  private var placements: [WindowID: Placement] = [:]
  /// Writes sent and not yet completed, per window. Kept apart from `placements`, because a new
  /// placement can replace one that still has a write in flight.
  private var inFlight: [WindowID: Int] = [:]
  /// The size an app accepted for a cell size it refused.
  private var overflows: [WindowID: (cell: CGSize, accepted: CGSize)] = [:]
  /// Windows changed during a mouse drag, with `true` while only the position changed. A moved
  /// window drops on the cell under the cursor at mouse up. A resized window snaps back.
  private var dragged: [WindowID: Bool] = [:]
  /// The cell that a drop at the current cursor position goes to.
  public private(set) var dropTarget: CellRef?
  /// What the user drags now: a window or a header. `nil` when no drag is in progress.
  public private(set) var dropItem: DragItem?
  /// Displays that show another native desktop (PLAN.md "Native Spaces").
  private var suspended: Set<DisplayID> = []
  /// Displays that show another macOS Space. Gridlock pauses them.
  public var suspendedDisplays: Set<DisplayID> { suspended }

  /// - Parameters:
  ///   - state: The initial Core state.
  ///   - backend: Window operations.
  ///   - log: Receives one line per notable decision.
  public init(state: State, backend: WindowBackend, log: @escaping (String) -> Void = { _ in }) {
    self.state = state
    self.backend = backend
    self.log = log
  }

  /// Shows the headers of the initial state. Call once, before the tracker starts.
  public func start() {
    apply(initialEffects(for: state))
    onChange?()
  }

  /// Applies a Core event, such as a command, and writes the resulting effects.
  public func send(_ event: Event) {
    guard isManaging else {
      return
    }
    let (next, effects) = reduce(state, event)
    state = next
    apply(effects)
    for id in state.floating where placements[id] != nil {
      placements[id] = nil
      overflows[id] = nil
    }
    if event.isCommand, let window = state.focus.flatMap(state.contents)?.active {
      backend.focus(window)
    }
    onChange?()
  }

  /// The headers to show: visible cells on displays that are not suspended, in stable order.
  public var headers: [Header] {
    guard isManaging else {
      return []
    }
    return headerFrames.keys.sorted().compactMap { ref in
      guard let frame = headerFrames[ref], let contents = state.contents(of: ref),
        let workspace = state.workspaces.first(where: { $0.name == ref.workspace }),
        !suspended.contains(workspace.display)
      else {
        return nil
      }
      let tabs = contents.windows.map { id in
        Header.Tab(id: id, bundleID: infos[id]?.bundleID ?? "", title: infos[id]?.title ?? "")
      }
      return Header(
        cell: ref, name: workspace.layout.name(of: ref.cell) ?? ref.cell, frame: frame, tabs: tabs,
        activeIndex: contents.activeIndex, isFocused: state.focus == ref,
        isOverflowing: contents.active.map { overflows[$0] != nil } ?? false,
        titleBarButtons: contents.active.flatMap(buttonFrame),
        windowFrame: contents.active.flatMap(settledFrame),
        hasTabs: workspace.tabbedCells.contains(ref.cell),
        isRemovable: contents.windows.isEmpty && workspace.cells.count > 1)
    }
  }

  /// The title-bar buttons of `id` in AX space, while the window sits still at its placement.
  private func buttonFrame(of id: WindowID) -> CGRect? {
    guard let offset = titleBarButtons[id] ?? nil, let frame = settledFrame(of: id) else {
      return nil
    }
    return offset.offsetBy(dx: frame.minX, dy: frame.minY)
  }

  /// The frame of `id` in AX space, while the window sits still at a visible placement.
  private func settledFrame(of id: WindowID) -> CGRect? {
    guard let placement = placements[id], !placement.isParked, dragged[id] == nil,
      inFlight[id, default: 0] == 0
    else {
      return nil
    }
    return placement.expected
  }

  /// Reads the title-bar buttons of a managed window. An app that is still building its window (Chrome
  /// at launch) reports no buttons, so an empty read retries `attempts - 1` more times, 1 s apart.
  private func readTitleBarButtons(of id: WindowID, attempts: Int = 5) {
    guard titleBarButtons[id] == nil || attempts < 5 else {
      return
    }
    titleBarButtons[id] = .some(nil)
    backend.readTitleBarButtons(of: id) { [weak self] offset in
      guard let self, self.owners[id] != nil else {
        return
      }
      guard let offset else {
        if attempts > 1 {
          Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.readTitleBarButtons(of: id, attempts: attempts - 1)
          }
        }
        return
      }
      self.titleBarButtons[id] = offset
      self.onChange?()
    }
  }

  /// Grows the cell `ref` to the smallest size its overflowing active window accepts.
  public func fitOverflow(in ref: CellRef) {
    guard let window = state.contents(of: ref)?.active, let overflow = overflows[window] else {
      return
    }
    log("engine: fit cell \(ref.workspace)/\(ref.cell) to window \(window), \(overflow.accepted)")
    send(.fitCell(ref, width: Double(overflow.accepted.width), height: Double(overflow.accepted.height)))
  }

  /// The cell frame of `dropTarget`, for the drop preview.
  public var dropFrame: CGRect? {
    dropTarget.flatMap { visibleCells(of: state)[$0]?.cell }
  }

  // MARK: Drag and drop

  /// Updates the drop preview for a drag at `point` in AX coordinates.
  public func dragMoved(_ item: DragItem, to point: CGPoint) {
    dropItem = item
    setDropTarget(target(for: item, at: point))
  }

  /// Ends a drag at `point`. A drop on another visible cell assigns the window or swaps the cells.
  ///
  /// - Returns: `true` when the drop changed the state.
  @discardableResult
  public func dragEnded(_ item: DragItem, at point: CGPoint) -> Bool {
    dropItem = nil
    setDropTarget(nil)
    guard let target = target(for: item, at: point) else {
      return false
    }
    switch item {
    case .window(let id):
      log("engine: drop window \(id) on \(target.workspace)/\(target.cell)")
      send(.assign(id, to: target))
    case .cell(let source):
      log("engine: swap \(source.workspace)/\(source.cell) with \(target.workspace)/\(target.cell)")
      send(.swapCells(source, to: target))
    }
    return true
  }

  /// The visible cell under `point` on a display that is not suspended.
  public func cell(at point: CGPoint) -> CellRef? {
    visibleCells(of: state).first { ref, geometry in
      geometry.cell.contains(point) && !isSuspended(workspace: ref.workspace)
    }?.key
  }

  /// The cell under `point`, unless it is the cell the drag started from.
  private func target(for item: DragItem, at point: CGPoint) -> CellRef? {
    let source: CellRef? =
      switch item {
      case .window(let id): state.cell(of: id)
      case .cell(let ref): ref
      }
    guard let source, state.activeWorkspaces.values.contains(source.workspace), let target = cell(at: point),
      target != source
    else {
      return nil
    }
    return target
  }

  private func setDropTarget(_ target: CellRef?) {
    guard target != dropTarget else {
      return
    }
    dropTarget = target
    onChange?()
  }

  // MARK: OS events

  /// Places a newly seen window. Known windows are ignored, so rules apply only once.
  ///
  /// - Parameter isNearPosition: Without a restore hint, place the window in the cell closest to
  ///   where it is now, for windows found by a rescan rather than just opened.
  public func windowAppeared(_ snapshot: WindowSnapshot, isNearPosition: Bool = false) {
    let id = snapshot.info.id
    guard isManaging, owners[id] == nil else {
      return
    }
    guard snapshot.isOnscreen, !snapshot.report.isFullScreen, !isSuspended(at: snapshot.report.frame) else {
      return
    }
    if let old = replacedNativeTab(by: snapshot) {
      log("engine: window \(id) replaces native tab \(old)")
      forget(old)
      owners[id] = snapshot.pid
      infos[id] = snapshot.info
      send(.windowReplaced(old: old, new: id))
      readTitleBarButtons(of: id)
      return
    }
    // Owner and info come first: a rule for a hidden workspace parks the window at once, and the
    // hide record needs both.
    let order = owners.filter { $0.value == snapshot.pid && $0.key < id }.count
    infos[id] = snapshot.info
    owners[id] = snapshot.pid
    let hint =
      restoreHint?(snapshot, order)
      ?? (isNearPosition ? state.positionTarget(of: snapshot.report.frame) : nil)
    send(.windowAppeared(snapshot.info, restoreHint: hint))
    if state.cell(of: id) == nil {
      infos[id] = nil
      owners[id] = nil
    } else {
      log("engine: placed \(snapshot.info.bundleID) window \(id) in \(state.cell(of: id)!.cell)")
      readTitleBarButtons(of: id)
    }
  }

  /// The owner process and the current info of a managed window, for restore hints.
  public func managedWindow(_ id: WindowID) -> (pid: Int32, info: WindowInfo)? {
    guard let pid = owners[id], let info = infos[id] else {
      return nil
    }
    return (pid, info)
  }

  /// Marks the cell of the focused window. An unknown window is first handled as a new window.
  public func windowFocused(_ snapshot: WindowSnapshot) {
    windowAppeared(snapshot)
    if owners[snapshot.info.id] != nil {
      send(.windowFocused(snapshot.info.id))
    }
  }

  /// Updates the tab title of a managed window.
  public func titleChanged(_ id: WindowID, title: String) {
    guard let info = infos[id], info.title != title else {
      return
    }
    infos[id] = WindowInfo(
      id: id, bundleID: info.bundleID, title: title, role: info.role, subrole: info.subrole,
      hasZoomButton: info.hasZoomButton)
    onChange?()
  }

  /// Checks which windows of `pid` still exist (M0 finding 4: a destroy event has no window ID).
  public func windowsMaybeGone(pid: Int32) {
    for (id, owner) in owners where owner == pid && !backend.exists(id) {
      windowGone(id)
    }
  }

  /// Removes a window that no longer exists.
  public func windowGone(_ id: WindowID) {
    guard owners[id] != nil else {
      return
    }
    forget(id)
    send(.windowGone(id))
  }

  /// Stops managing the windows of `pid`. Hidden windows come back first, at their saved frame.
  public func release(pid: Int32) {
    for (id, owner) in owners where owner == pid {
      if let record = hideRecords[id] {
        if record.method == .minimized {
          backend.setMinimized(false, of: id)
        }
        backend.setFrame(record.restore, of: id) { _ in }
      }
      windowGone(id)
    }
  }

  /// Removes every window of a terminated app.
  public func appTerminated(pid: Int32) {
    for (id, owner) in owners where owner == pid {
      windowGone(id)
    }
  }

  /// Handles a move or resize event with the frame read after the event.
  ///
  /// - Parameters:
  ///   - id: The window.
  ///   - report: The current frame.
  ///   - cursor: The cursor in AX coordinates while the left mouse button is down, else `nil`.
  public func windowMoved(_ id: WindowID, report: FrameReport, cursor: CGPoint?) {
    guard let placement = placements[id], inFlight[id, default: 0] == 0, !isSuspended(window: id) else {
      return
    }
    guard !report.isFullScreen, !report.frame.isClose(to: placement.expected) else {
      return
    }
    if let cursor {
      let isMove = (dragged[id] ?? true) && report.frame.size.isClose(to: placement.expected.size)
      dragged[id] = isMove
      dropItem = isMove ? .window(id) : nil
      setDropTarget(isMove ? target(for: .window(id), at: cursor) : nil)
      return
    }
    snapBack(id, to: report.frame, isFight: true)
  }

  /// Drops the windows moved during the drag that just ended. Windows that do not drop on another
  /// cell snap back.
  ///
  /// - Parameter point: The cursor in AX coordinates.
  public func mouseReleased(at point: CGPoint) {
    let windows = dragged
    dragged = [:]
    dropItem = nil
    setDropTarget(nil)
    for (id, isMove) in windows {
      if isMove, dragEnded(.window(id), at: point) {
        continue
      }
      backend.readFrame(of: id) { [weak self] report in
        guard let self, let report, let placement = self.placements[id],
          !report.frame.isClose(to: placement.expected)
        else {
          return
        }
        self.snapBack(id, to: report.frame, isFight: false)
      }
    }
  }

  /// Suspends or resumes a display. On resume, windows that moved meanwhile snap back.
  public func setSuspended(_ display: DisplayID, _ isSuspended: Bool) {
    guard isSuspended != suspended.contains(display) else {
      return
    }
    log("engine: display \(display) \(isSuspended ? "suspended" : "resumed")")
    defer { onChange?() }
    guard !isSuspended else {
      suspended.insert(display)
      return
    }
    suspended.remove(display)
    for id in placements.keys where self.display(of: id) == display {
      backend.readFrame(of: id) { [weak self] report in
        guard let self, let report else {
          return
        }
        self.windowMoved(id, report: report, cursor: nil)
      }
    }
  }

  // MARK: Effects

  private func apply(_ effects: [Effect]) {
    for effect in effects {
      switch effect {
      case .setFrame(let id, let frame):
        placements[id] = Placement(requested: frame)
        write(id)
      case .park(let id, let frame, let restore):
        record(id, .parked, parkedFrame: frame, restore: restore)
        placements[id] = Placement(requested: frame, isParked: true)
        write(id)
      case .minimize(let id, let restore):
        record(id, .minimized, parkedFrame: nil, restore: restore)
        placements[id] = nil
        backend.setMinimized(true, of: id)
      case .unminimize(let id):
        backend.setMinimized(false, of: id)
      case .raise(let id):
        backend.raise(id)
      case .showHeader(let ref, let frame):
        headerFrames[ref] = frame
      case .hideHeader(let ref):
        headerFrames[ref] = nil
      }
    }
  }

  /// Writes the current placement of `id`. A known overflow for this cell size is used at once.
  private func write(_ id: WindowID) {
    guard var placement = placements[id] else {
      return
    }
    let requested = placement.requested
    var target = requested
    if let overflow = overflows[id], overflow.cell == requested.size {
      target.size = overflow.accepted
      placement.attempt = .anchored
    }
    placements[id] = placement
    inFlight[id, default: 0] += 1
    backend.setFrame(target, of: id) { [weak self] actual in
      self?.frameApplied(id, requested: requested, actual: actual)
    }
  }

  private func frameApplied(_ id: WindowID, requested: CGRect, actual: CGRect?) {
    inFlight[id, default: 1] -= 1
    guard var placement = placements[id], placement.requested == requested, let actual else {
      // A newer placement replaced this one, or the window is gone and the destroy path cleans up.
      return
    }
    let isTooBig = actual.width > requested.width + 1 || actual.height > requested.height + 1
    switch placement.attempt {
    case .first where isTooBig:
      placement.attempt = .retry
      placements[id] = placement
      write(id)
    case .retry where isTooBig:
      log("engine: window \(id) overflows its cell: requested \(requested.size), accepted \(actual.size)")
      overflows[id] = (requested.size, actual.size)
      onChange?()
      placement.attempt = .anchored
      placements[id] = placement
      write(id)
    default:
      // Exact, anchored, or limited by the app in another way: accept the result.
      placement.expected = actual
      placements[id] = placement
      if !isTooBig, overflows.removeValue(forKey: id) != nil {
        onChange?()
      }
      if placement.isParked {
        hideRecords[id]?.parkedFrame = actual
        saveHideRecords()
      } else if hideRecords.removeValue(forKey: id) != nil {
        saveHideRecords()
      }
      if !placement.isParked, inFlight[id, default: 0] == 0, titleBarButtons[id] ?? nil != nil {
        // The window sits still now, so its title-bar block can show at the new frame.
        onChange?()
      }
    }
  }

  // MARK: Hiding

  /// Unhides every hidden window, stops management, then calls `completion`. For orderly quit and
  /// `Restore all windows`. A window that does not answer keeps its record for startup recovery.
  public func restoreAll(completion: @escaping @MainActor () -> Void) {
    isManaging = false
    dragged = [:]
    dropItem = nil
    dropTarget = nil
    onChange?()
    var pending = hideRecords.count
    guard pending > 0 else {
      completion()
      return
    }
    log("engine: restoring \(pending) hidden window(s)")
    for record in hideRecords.values.sorted(by: { $0.window < $1.window }) {
      if record.method == .minimized {
        backend.setMinimized(false, of: record.window)
      }
      backend.setFrame(record.restore, of: record.window) { [weak self] actual in
        if actual != nil {
          self?.hideRecords[record.window] = nil
        }
        pending -= 1
        if pending == 0 {
          self?.saveHideRecords()
          completion()
        }
      }
    }
  }

  private func record(_ id: WindowID, _ method: HideRecord.Method, parkedFrame: CGRect?, restore: CGRect) {
    guard let pid = owners[id], let info = infos[id] else {
      return
    }
    hideRecords[id] = HideRecord(
      window: id, pid: pid, bundleID: info.bundleID, title: info.title, method: method,
      parkedFrame: parkedFrame,
      restore: restore)
    saveHideRecords()
  }

  private func saveHideRecords() {
    onHide?(hideRecords.values.sorted { $0.window < $1.window })
  }

  private func snapBack(_ id: WindowID, to frame: CGRect, isFight: Bool) {
    guard var placement = placements[id] else {
      return
    }
    if isFight {
      guard placement.snapBacks < Self.maxSnapBacks else {
        log("engine: window \(id) keeps moving itself; accepting \(frame)")
        placement.expected = frame
        placements[id] = placement
        return
      }
      placement.snapBacks += 1
    }
    log("engine: snap back window \(id)")
    placement.attempt = .first
    placements[id] = placement
    write(id)
  }

  // MARK: Helpers

  /// Finds the managed window that a new native tab replaces (M0 finding 8): same app, same frame,
  /// and no longer onscreen. Returns `nil` unless exactly one window matches.
  private func replacedNativeTab(by snapshot: WindowSnapshot) -> WindowID? {
    let matches = owners.compactMap { id, pid -> WindowID? in
      guard pid == snapshot.pid, let placement = placements[id],
        placement.expected.isClose(to: snapshot.report.frame), !backend.isOnscreen(id)
      else {
        return nil
      }
      return id
    }
    return matches.count == 1 ? matches[0] : nil
  }

  private func forget(_ id: WindowID) {
    if hideRecords.removeValue(forKey: id) != nil {
      saveHideRecords()
    }
    owners[id] = nil
    infos[id] = nil
    placements[id] = nil
    overflows[id] = nil
    titleBarButtons[id] = nil
    dragged[id] = nil
  }

  private func display(of window: WindowID) -> DisplayID? {
    state.cell(of: window).flatMap { ref in state.workspaces.first { $0.name == ref.workspace }?.display }
  }

  private func isSuspended(window: WindowID) -> Bool {
    display(of: window).map(suspended.contains) ?? false
  }

  private func isSuspended(workspace: String) -> Bool {
    state.workspaces.first { $0.name == workspace }.map { suspended.contains($0.display) } ?? false
  }

  /// `true` when the display under the center of `frame` is suspended.
  private func isSuspended(at frame: CGRect) -> Bool {
    let center = CGPoint(x: frame.midX, y: frame.midY)
    return state.displays.values.first { $0.frame.contains(center) }.map { suspended.contains($0.id) }
      ?? false
  }
}

/// The frame Core asked for, and what the engine expects to see after the write.
private struct Placement {
  enum Attempt {
    case first, retry, anchored
  }

  let requested: CGRect
  /// `true` at a parking frame of a hidden workspace.
  let isParked: Bool
  /// The frame the app accepted. Move events at this frame are echoes.
  var expected: CGRect
  var attempt = Attempt.first
  var snapBacks = 0

  init(requested: CGRect, isParked: Bool = false) {
    self.requested = requested
    self.isParked = isParked
    expected = requested
  }
}

/// What a drag carries: a window (its title bar or its header tab) or a whole cell (its header).
public enum DragItem: Sendable, Equatable {
  case window(WindowID)
  case cell(CellRef)
}

extension CGSize {
  /// `true` when both sides are within 1 pt.
  func isClose(to other: CGSize) -> Bool {
    abs(width - other.width) <= 1 && abs(height - other.height) <= 1
  }
}

extension CGRect {
  /// `true` when every edge is within 1 pt. AX reports whole points, and some apps round.
  func isClose(to other: CGRect) -> Bool {
    abs(minX - other.minX) <= 1 && abs(minY - other.minY) <= 1 && abs(maxX - other.maxX) <= 1
      && abs(maxY - other.maxY) <= 1
  }
}

extension Event {
  /// `true` for user commands. After a command, the focused cell's active window takes focus.
  fileprivate var isCommand: Bool {
    switch self {
    case .windowAppeared, .windowGone, .windowFocused, .windowReplaced, .displaysChanged, .reconfigure,
      .setRatios, .fitCell, .removeEmptyCells:
      false
    // A floated window keeps focus. A window put back is the active tab and has focus already.
    case .toggleFloat:
      false
    case .focus, .selectTab, .cycleTab, .jumpToTab, .focusCell, .moveTab, .swap, .assign, .swapCells, .split,
      .expand, .toggleTabs, .removeCell, .activateWorkspace, .moveToWorkspace, .moveToDisplay:
      true
    }
  }
}
