// AI-generated (Claude, Gridlock M2): the engine loop. OS events and commands go through the Core
// reducer, and the resulting effects become window writes through a `WindowBackend`.
import CoreGraphics
import GridlockAX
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
/// - Browser tab split: see `splitTab(_:)`.
/// - Native Spaces: with a `spaceDriver`, workspace N of a display is macOS Space N. See
///   `spacesChanged()` and `isEligible(_:)`.
@MainActor
public final class Engine {
  /// The unexpected moves the engine writes back for one placement before it gives up.
  public static let maxSnapBacks = 3
  /// How often the app calls `audit`.
  public static let auditInterval = Duration.seconds(10)
  /// How long a window that won `maxSnapBacks` fights keeps its own frame before `audit` puts it
  /// back in its cell.
  var auditRetryDelay = Duration.seconds(60)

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
  /// `true` makes a split of a browser window with more than one tab move only the active tab.
  public var splitsBrowserTabs = true
  /// `true` puts an opened window in the cell nearest to the cursor, unless its app has a home cell.
  public var snapsToCursor = false
  /// Called with the bundle ID and the cell when an opened window gets its first cell, and when
  /// `openHere` moves a window.
  public var onWindowOpened: ((String, CellRef) -> Void)?
  /// The cell where the user last kept a window of the app (`onMoveKept`), by bundle ID.
  public var keptCell: ((String) -> RestoreTarget?)?
  /// Called with the bundle ID and the cell when a window the user moved stays there for `keepDelay`.
  public var onMoveKept: ((String, RestoreTarget) -> Void)?
  var keepDelay = Duration.seconds(10)
  /// When the user last moved each window, while `keepDelay` runs.
  private var moves: [WindowID: ContinuousClock.Instant] = [:]
  /// How long a window counts as opened after it is first seen, and how long `openHere` waits.
  var openingLifetime = Duration.seconds(30)
  /// How long a moved tab's new window has to appear before the split gives up on it.
  var tabWindowTimeout = Duration.seconds(2)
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
  /// Windows whose drag the engine ignored, logged once per drag. Diagnostic for drops that fail.
  private var ignoredDrags: Set<WindowID> = []
  /// The cell that a drop at the current cursor position goes to.
  public private(set) var dropTarget: CellRef?
  /// What the user drags now: a window or a header. `nil` when no drag is in progress.
  public private(set) var dropItem: DragItem?
  /// `true` while the user drags a divider.
  public private(set) var isResizing = false
  /// Windows that owe a write: one that waited for the write before it, or a size that the app did
  /// not accept during a resize or a pause.
  private var unsettled: Set<WindowID> = []
  /// Displays that show another native desktop (PLAN.md "Native Spaces").
  private var suspended: Set<DisplayID> = []
  /// Displays that show another macOS Space. Gridlock pauses them.
  public var suspendedDisplays: Set<DisplayID> { suspended }
  /// The displays the edition covers. `nil` means every display. A display outside the set acts as
  /// suspended: its windows are not adopted, and a drop there snaps back.
  private var licensed: Set<DisplayID>?
  public var licensedDisplays: Set<DisplayID>? { licensed }
  /// Windows of a release in progress. `apply` skips every effect for them, so none is parked again.
  private var releasing: Set<WindowID> = []
  /// Gets each hide record whose restore failed during a release, before the engine forgets it. The
  /// receiver must save the record before it returns.
  public var onReleaseFailed: ((HideRecord) -> Void)?
  /// Apps hidden with Cmd-H. Their windows keep their tabs, but no hidden tab shows as active.
  private var hiddenApps: Set<Int32> = []
  /// The browser tab split in progress, if any. Only one runs at a time.
  private var tabSplit: TabSplit?
  private var nextTabSplitID = 0
  /// Windows that the user or an app opened. An entry stays after its placement with an old deadline,
  /// so the same window never counts as opened again.
  private var openings: [WindowID: Opening] = [:]
  /// The app that `openHere` waits for. A new click replaces it.
  private var pendingLaunch: PendingLaunch?

  /// Spaces mode when set: macOS Spaces show and hide workspaces. `nil` is parked mode. Set it before
  /// `start`.
  public var spaceDriver: SpaceDriver?
  /// Runs after a Space change shows other workspaces, so the app can find the windows of a Space
  /// on its first visit (AX lists only the windows of the shown Spaces).
  public var onSpacesShown: (() -> Void)?
  /// Gets the user Space count per display when Mission Control adds or removes a Space.
  public var onSpaceCountsChanged: (([DisplayID: Int]) -> Void)?
  /// Workspaces whose Space showed at least once. Only these lose their empty cells at startup.
  public private(set) var scannedWorkspaces: Set<String> = []
  /// The Spaces read by the last `spacesChanged`.
  public private(set) var spaceLayout: SpaceLayout?
  /// The Space of each managed window, read by the last `spacesChanged` or adoption.
  private var observedSpaces: [WindowID: SpaceID] = [:]
  /// The command that moves windows to another Space now. Only one runs at a time.
  private var transaction: SpaceTransaction?
  private var nextTransactionID = 0
  /// How long a frame write onto another display, or one carry step, may take.
  var transactionStepTimeout = Duration.seconds(2)
  /// The wait before a transfer that macOS has not done yet writes its frame again.
  var transferRetryDelay = Duration.milliseconds(100)
  /// How many `send` calls run now, one inside the other.
  private var sendDepth = 0
  /// The deepest `send` nesting allowed. A reload inside a Space change nests 2 deep, so this
  /// leaves a big margin.
  static let maxSendDepth = 16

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
    if let spaceDriver {
      // The native Spaces decide the visible workspaces before any effect.
      state.hidesWithSpaces = true
      let layout = spaceDriver.layout()
      spaceLayout = layout
      let shown = layout.shown(in: state)
      state = reduce(state, .spacesObserved(shown: shown, moves: [:])).0
      suspended = Set(state.displays.keys).subtracting(shown.keys)
      scannedWorkspaces.formUnion(shown.values)
      log("engine: spaces mode, shown \(shown.values.sorted())")
    }
    apply(initialEffects(for: state))
    onChange?()
  }

  /// Applies a Core event, such as a command, and writes the resulting effects.
  public func send(_ event: Event) {
    send(event, arrival: nil)
  }

  /// `arrival` is a new window that `event` places on another display than the one it is on.
  private func send(_ event: Event, arrival: Arrival?) {
    guard isManaging else {
      return
    }
    sendDepth += 1
    defer { sendDepth -= 1 }
    guard sendDepth <= Self.maxSendDepth else {
      // A callback loop sends events from inside `send`. Drop the event and log it, so the loop
      // shows in the log and ends before the main thread runs out of stack.
      log("engine: send nested \(sendDepth) deep, feedback loop suspected; \(event) dropped")
      return
    }
    if case .split(let axis, movesWindow: true) = event, splitTab(axis) {
      return
    }
    if spaceDriver != nil {
      switch event {
      case .activateWorkspace(let name):
        showWorkspace(name)
        return
      case .moveToWorkspace(let name):
        carryFocusedWindow(to: name)
        return
      case .assign, .swapCells, .moveToDisplay:
        // These can move windows to another display, so to another Space.
        guard transaction == nil else {
          log("engine: a Space move is running; \(event) ignored")
          return
        }
      default:
        break
      }
    }
    dispatch(event, arrival: arrival)
    if spaceDriver != nil, event.remapsWorkspaces {
      // A reload or a display change picks visible workspaces itself. macOS decides them here.
      spacesChanged()
    }
  }

  private func dispatch(_ event: Event, arrival: Arrival? = nil) {
    let previous = state
    let (next, effects) = reduce(state, event)
    state = next
    let isTransfer = (event.isCommand || arrival != nil) && beginTransfer(from: previous, arrival: arrival)
    if isTransfer {
      transaction?.raises = effects.compactMap { effect in
        if case .raise(let id) = effect {
          return id
        }
        return nil
      }
      transaction?.focus = arrival?.window
      apply(effects.filter { !$0.isRaise })
    } else {
      apply(effects)
    }
    if event.movesWindows {
      for id in owners.keys where state.cell(of: id) != previous.cell(of: id) {
        watchMove(of: id)
      }
    }
    for id in state.floating where placements[id] != nil {
      placements[id] = nil
      overflows[id] = nil
    }
    if event.isCommand, let window = focusTarget(after: event) {
      if isTransfer {
        transaction?.focus = window
      } else {
        backend.focus(window)
      }
    }
    onChange?()
  }

  /// Reports the cell of `id` when the window is still there after `keepDelay` with no other move. A
  /// failed move between displays puts the window back, so it is not reported.
  private func watchMove(of id: WindowID) {
    let cell = state.cell(of: id)
    let start = ContinuousClock.now
    let delay = keepDelay
    moves[id] = start
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: delay)
      guard let self, self.moves[id] == start else {
        return
      }
      self.moves[id] = nil
      guard let cell, self.state.cell(of: id) == cell, let bundleID = self.infos[id]?.bundleID else {
        return
      }
      self.log("engine: \(bundleID) now opens in \(cell.workspace)/\(cell.cell)")
      self.onMoveKept?(bundleID, RestoreTarget(cell: cell, center: self.state.relativeCenter(of: cell)))
    }
  }

  /// The window that takes focus after a command: the top scratchpad window when the command showed
  /// the scratchpad, else the active window of the focused cell.
  private func focusTarget(after event: Event) -> WindowID? {
    if case .toggleScratchpad = event, state.scratchpadDisplay != nil {
      return state.scratchpad.last
    }
    if case .focusWindow(let window) = event {
      return owners[window] == nil ? nil : window
    }
    return state.focus.flatMap(state.contents)?.active
  }

  /// The headers to show: visible cells on displays that are not suspended, in stable order.
  public var headers: [Header] {
    guard isManaging else {
      return []
    }
    let visible = visibleCells(of: state)
    return headerFrames.keys.sorted().compactMap { ref in
      guard let frame = headerFrames[ref], let contents = state.contents(of: ref),
        let workspace = state.workspaces.first(where: { $0.name == ref.workspace }),
        !isPaused(workspace.display)
      else {
        return nil
      }
      let tabs = contents.windows.map { id in
        Header.Tab(
          id: id, bundleID: infos[id]?.bundleID ?? "", title: infos[id]?.title ?? "", isHidden: isHidden(id))
      }
      // A hidden active window is off the screen, so nothing of it shows in the header.
      let active = contents.active.flatMap { isHidden($0) ? nil : $0 }
      return Header(
        cell: ref, name: workspace.layout.name(of: ref.cell) ?? ref.cell, frame: frame, tabs: tabs,
        activeIndex: contents.activeIndex, isFocused: state.focus == ref,
        isOverflowing: active.map { overflows[$0] != nil } ?? false,
        windowFrame: isResizing ? nil : active.flatMap(settledFrame),
        hasTabs: workspace.tabbedCells.contains(ref.cell),
        isFixedLayout: workspace.isFixedLayout,
        isRemovable: contents.windows.isEmpty && workspace.cells.count > 1,
        // A cell with only hidden tabs gets the body too, so Cmd-H does not leave a hole in the grid.
        bodyFrame: active == nil ? visible[ref]?.window : nil,
        slotApps: workspace.slots[ref.cell] ?? [])
    }
  }

  /// The dividers the user can drag, on displays that are not suspended.
  public var dividers: [DividerID: CellDivider] {
    guard isManaging else {
      return [:]
    }
    return visibleDividers(of: state).filter { !isSuspended(workspace: $0.key.workspace) }
  }

  /// Moves the centre of a divider to `position` on its axis, in AX coordinates. Call `resizeEnded`
  /// at mouse up.
  public func resize(_ id: DividerID, to position: CGFloat) {
    guard dividers[id] != nil else {
      return
    }
    isResizing = true
    send(.moveDivider(id, to: Double(position)))
  }

  /// Ends a divider drag and settles the windows that did not accept their size.
  public func resizeEnded() {
    guard isResizing else {
      return
    }
    isResizing = false
    settle()
    onChange?()
  }

  private func settle() {
    for id in unsettled where inFlight[id, default: 0] == 0 && isWritable(id) {
      write(id)
    }
  }

  /// `isEligible` does not check for a pause in parked mode.
  private func isWritable(_ id: WindowID) -> Bool {
    isManaging && isEligible(id) && !isSuspended(window: id)
  }

  /// Applies `blueprint` to `workspace`: the layout and slots replace the current ones, and the
  /// windows of the workspace move to the cells that match their apps (`blueprintPlacements`).
  public func applyBlueprint(_ blueprint: Blueprint, to workspace: String) {
    guard let target = state.workspaces.first(where: { $0.name == workspace }) else {
      return
    }
    let windows = target.layout.cellIDs.flatMap { target.cells[$0]?.windows ?? [] }.map {
      (id: $0, bundleID: infos[$0]?.bundleID ?? "")
    }
    log("engine: blueprint \(blueprint.name) on workspace \(workspace), \(windows.count) windows")
    send(
      .applyLayout(
        workspace: workspace, layout: blueprint.layout, slots: blueprint.slots,
        placements: blueprintPlacements(blueprint, windows: windows)))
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

  /// Marks `id` as opened now, with the cursor in AX coordinates. Call it before the window is
  /// placed. A later call for the same window changes nothing.
  public func windowOpened(_ id: WindowID, at cursor: CGPoint) {
    if openings[id] == nil {
      openings[id] = Opening(cursor: cursor, start: .now, deadline: .now + openingLifetime)
    }
  }

  /// The opening of `id` while the window waits for its first placement.
  private func opening(of id: WindowID) -> Opening? {
    openings[id].flatMap { $0.deadline > .now ? $0 : nil }
  }

  /// Puts the app in `cell`: moves its frontmost window there, or gives the cell to the next window
  /// that the app opens. Returns `true` when the caller must open the app.
  ///
  /// Spaces mode moves only windows in shown workspaces. macOS lets no app pull a window off a
  /// hidden Space.
  public func openHere(bundleID: String, cell: CellRef) -> Bool {
    let candidates = owners.keys.filter { id in
      guard infos[id]?.bundleID == bundleID, let source = state.cell(of: id) else {
        return false
      }
      return spaceDriver == nil
        || state.isActive(source.workspace) && !isSuspended(workspace: source.workspace)
    }
    guard let window = backend.windowOrder().first(where: candidates.contains) ?? candidates.max() else {
      send(.focus(cell))
      pendingLaunch = PendingLaunch(
        bundleID: bundleID, cell: cell, start: .now, deadline: .now + openingLifetime)
      return true
    }
    send(.assign(window, to: cell))
    if state.cell(of: window) == cell {
      onWindowOpened?(bundleID, cell)
    }
    return false
  }

  /// The cell that `openHere` keeps for `bundleID`. Drops the entry when it is too old or its cell
  /// does not show any more.
  private func pendingCell(for bundleID: String) -> CellRef? {
    guard let pending = pendingLaunch, pending.bundleID == bundleID else {
      return nil
    }
    guard pending.deadline > .now, state.contents(of: pending.cell) != nil,
      state.isActive(pending.cell.workspace), !isSuspended(workspace: pending.cell.workspace)
    else {
      pendingLaunch = nil
      return nil
    }
    return pending.cell
  }

  /// The kept cell of an app with no rule. `nil` when its workspace does not show, because a new
  /// window cannot go to a hidden Space.
  private func keptTarget(for info: WindowInfo) -> RestoreTarget? {
    guard matchRule(state.rules, bundleID: info.bundleID, title: info.title) == nil,
      let kept = keptCell?(info.bundleID), state.isActive(kept.cell.workspace),
      !isSuspended(workspace: kept.cell.workspace)
    else {
      return nil
    }
    return kept
  }

  /// Snap mode: the visible cell nearest to `cursor`, for a window with no home cell and no `float`
  /// or `scratchpad` rule. `nil` when that cell is on a paused display.
  private func snapCell(for info: WindowInfo, scope: String?, cursor: CGPoint) -> CellRef? {
    guard snapsToCursor, state.homeCell(for: info, scope: scope) == nil else {
      return nil
    }
    let rule = matchRule(state.rules, bundleID: info.bundleID, title: info.title)
    guard rule != .float, rule != .scratchpad else {
      return nil
    }
    let nearest = visibleCells(of: state).min {
      ($0.value.cell.distance(to: cursor), $0.key) < ($1.value.cell.distance(to: cursor), $1.key)
    }
    return nearest.flatMap { isSuspended(workspace: $0.key.workspace) ? nil : $0.key }
  }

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
    if tabSplit?.pid == snapshot.pid {
      tabWindowAppeared(snapshot, isNearPosition: isNearPosition)
      return
    }
    place(snapshot, isNearPosition: isNearPosition, target: nil)
  }

  /// Places a new window. `target` comes before the restore hint and the rules.
  private func place(_ snapshot: WindowSnapshot, isNearPosition: Bool, target: RestoreTarget?) {
    let id = snapshot.info.id
    // Spaces mode: the window's Space decides its workspace. AX lists only the windows of the
    // shown Spaces, so a window of an unknown or hidden Space waits for the next rescan.
    var scope: String?
    var space: SpaceID?
    if let spaceDriver {
      let center = CGPoint(x: snapshot.report.frame.midX, y: snapshot.report.frame.midY)
      let display = state.displays.values.first { $0.frame.contains(center) }?.id
      space = spaceDriver.spaces(of: [id])[id]
      guard let space, let name = spaceLayout?.workspace(of: space, preferring: display, in: state),
        state.isActive(name)
      else {
        return
      }
      scope = name
    }
    if let old = replacedNativeTab(by: snapshot) {
      log("engine: window \(id) replaces native tab \(old)")
      forget(old)
      owners[id] = snapshot.pid
      infos[id] = snapshot.info
      observedSpaces[id] = space
      openings[id]?.deadline = .now
      send(.windowReplaced(old: old, new: id))
      readTitleBarButtons(of: id)
      return
    }
    // Owner and info come first: a rule for a hidden workspace parks the window at once, and the
    // hide record needs both.
    let order = owners.filter { $0.value == snapshot.pid && $0.key < id }.count
    infos[id] = snapshot.info
    owners[id] = snapshot.pid
    let opening = opening(of: id)
    openings[id]?.deadline = .now
    var target = target
    var arrival: Arrival?
    if target == nil, let opening,
      let opened = pendingCell(for: snapshot.info.bundleID).map({ RestoreTarget(cell: $0) })
        ?? keptTarget(for: snapshot.info)
        ?? snapCell(for: snapshot.info, scope: scope, cursor: opening.cursor).map({ RestoreTarget(cell: $0) })
    {
      target = opened
      if let source = scope, source != opened.cell.workspace {
        if transaction == nil {
          arrival = state.workspaces.first { $0.name == source }.map { (id, $0.display) }
          scope = opened.cell.workspace
        } else {
          log("engine: a Space move is running; window \(id) stays on its display")
          target = state.positionTarget(of: snapshot.report.frame)
        }
      }
    }
    // An activation rescan can find an opened window first. Its position must not outrank the rules.
    let hint =
      target
      ?? restoreHint?(snapshot, order)
      ?? (isNearPosition && opening == nil ? state.positionTarget(of: snapshot.report.frame) : nil)
    observedSpaces[id] = space
    send(.windowAppeared(snapshot.info, restoreHint: hint, workspace: scope), arrival: arrival)
    if opening != nil, let cell = state.cell(of: id) {
      if pendingLaunch?.bundleID == snapshot.info.bundleID {
        pendingLaunch = nil
      }
      onWindowOpened?(snapshot.info.bundleID, cell)
    }
    if state.scratchpad.contains(id) {
      log("engine: placed \(snapshot.info.bundleID) window \(id) in the scratchpad")
    } else if state.cell(of: id) == nil {
      infos[id] = nil
      owners[id] = nil
      observedSpaces[id] = nil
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
  ///
  /// Spaces mode: a focus event for a window that is not on a shown Space is dropped, so a late focus
  /// read from the previous Space cannot move focus, headers, or command targets.
  public func windowFocused(_ snapshot: WindowSnapshot) {
    let id = snapshot.info.id
    windowAppeared(snapshot)
    // The app showed a window from before the click, so it opens no new one.
    if let pending = pendingLaunch, pending.bundleID == snapshot.info.bundleID,
      openings[id].map({ $0.start < pending.start }) ?? true
    {
      pendingLaunch = nil
    }
    guard owners[id] != nil else {
      return
    }
    if let spaceDriver {
      guard transaction?.holds(id) != true, let display = display(of: id),
        let space = spaceDriver.spaces(of: [id])[id], space == spaceLayout?.displays[display]?.current
      else {
        return
      }
    }
    send(.windowFocused(id))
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
    if let deferred = tabSplit?.deferred, tabSplit?.pid == pid {
      for id in deferred.keys where !backend.exists(id) {
        tabSplit?.deferred[id] = nil
      }
    }
    openings = openings.filter { backend.exists($0.key) }
    let shownSpaces = spaceDriver.map { Set($0.layout().displays.values.map(\.current)) }
    for (id, owner) in owners where owner == pid {
      if !backend.exists(id) {
        windowGone(id, reason: "destroyed")
      } else if isClosedButKept(id, shownSpaces: shownSpaces) {
        windowGone(id, reason: "closed")
      }
    }
  }

  /// `true` for a window that its app closed but keeps offscreen, such as the Settings window of Rex.
  /// A window on a hidden Space, of a hidden app, or hidden by Gridlock is offscreen too, and stays.
  /// `shownSpaces` is `nil` in parked mode, where every window is on the shown Space.
  private func isClosedButKept(_ id: WindowID, shownSpaces: Set<SpaceID>?) -> Bool {
    guard !backend.isOnscreen(id), !isHidden(id), hideRecords[id] == nil, transaction?.holds(id) != true
    else {
      return false
    }
    guard let shownSpaces, let space = spaceDriver?.spaces(of: [id])[id] else {
      // Parked mode, or a window on no Space, which only an ordered-out window is.
      return true
    }
    return shownSpaces.contains(space)
  }

  /// Removes a window that no longer exists. `reason` goes to the log.
  public func windowGone(_ id: WindowID, reason: String) {
    tabSplit?.deferred[id] = nil
    openings[id] = nil
    guard let info = infos[id] else {
      return
    }
    log("engine: \(info.bundleID) window \(id) leaves the grid: \(reason)")
    forget(id)
    send(.windowGone(id))
    finishParticipant(id, isGone: true)
  }

  /// Stops managing the windows of `pid`. Hidden windows come back first, at their saved frame.
  public func release(pid: Int32) {
    cancelTabSplit(pid: pid)
    hiddenApps.remove(pid)
    for (id, owner) in owners where owner == pid {
      if let record = hideRecords[id] {
        if record.method == .minimized {
          backend.setMinimized(false, of: id)
        }
        backend.setFrame(record.restore, of: id) { _ in }
      }
      windowGone(id, reason: "app released")
    }
  }

  /// Removes every window of a terminated app.
  public func appTerminated(pid: Int32) {
    cancelTabSplit(pid: pid)
    hiddenApps.remove(pid)
    for (id, owner) in owners where owner == pid {
      windowGone(id, reason: "app quit")
    }
    openings = openings.filter { backend.exists($0.key) }
  }

  /// Handles a move or resize event with the frame read after the event.
  ///
  /// - Parameters:
  ///   - id: The window.
  ///   - report: The current frame.
  ///   - cursor: The cursor in AX coordinates while the left mouse button is down, else `nil`.
  public func windowMoved(_ id: WindowID, report: FrameReport, cursor: CGPoint?) {
    // A late resize event during a divider drag is not a drag of the window.
    guard !isResizing || cursor == nil else {
      return
    }
    guard let placement = placements[id], inFlight[id, default: 0] == 0, !isSuspended(window: id),
      isEligible(id)
    else {
      if cursor != nil, ignoredDrags.insert(id).inserted {
        log(
          "engine: drag of window \(id) ignored: placed \(placements[id] != nil), "
            + "in flight \(inFlight[id, default: 0]), suspended \(isSuspended(window: id)), "
            + "eligible \(isEligible(id))")
      }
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
    ignoredDrags = []
    dropItem = nil
    setDropTarget(nil)
    for (id, isMove) in windows {
      if isMove, dragEnded(.window(id), at: point) {
        continue
      }
      log("engine: drag of window \(id) ended at \(point) with no target cell")
      backend.readFrame(of: id) { [weak self] report in
        guard let self, let report, let placement = self.placements[id], self.isEligible(id),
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
    settle()
    for id in placements.keys where self.display(of: id) == display {
      backend.readFrame(of: id) { [weak self] report in
        guard let self, let report else {
          return
        }
        self.windowMoved(id, report: report, cursor: nil)
      }
    }
  }

  // MARK: Audit

  /// Puts back every managed window that is not where the engine expects it.
  ///
  /// Moves normally arrive as AX events, but some come with none: an app shown again, or a missed
  /// notification. A window the engine gave up on gets its cell again after `auditRetryDelay`.
  /// Cost: one frame read per settled window, on the app executors.
  public func audit() {
    guard isManaging else {
      return
    }
    // A Mission Control move or a new Space comes with no Space change notification.
    spacesChanged()
    for (id, placement) in placements where isSettled(id) {
      guard let gaveUpAt = placement.gaveUpAt else {
        verify(id)
        continue
      }
      if gaveUpAt.duration(to: .now) >= auditRetryDelay {
        log("engine: audit puts window \(id) back in its cell")
        placements[id]?.gaveUpAt = nil
        placements[id]?.snapBacks = 0
        placements[id]?.attempt = .first
        write(id)
      }
    }
  }

  /// Writes every placed window to its frame again: cells for visible windows, parking frames for
  /// hidden ones. Old fights, give-ups, and overflow sizes are forgotten, so a window the engine gave
  /// up on gets a fresh start. For the menu item "Re-place all windows", after a window got lost.
  public func replaceAll() {
    guard isManaging else {
      return
    }
    log("engine: re-place all \(placements.count) window(s)")
    overflows = [:]
    for id in placements.keys
    where dragged[id] == nil && !isSuspended(window: id) && !isHidden(id) && isEligible(id) {
      placements[id]?.gaveUpAt = nil
      placements[id]?.snapBacks = 0
      placements[id]?.attempt = .first
      write(id)
    }
    onChange?()
  }

  /// `true` for a placed window that sits still and that the engine may write.
  private func isSettled(_ id: WindowID) -> Bool {
    guard let placement = placements[id] else {
      return false
    }
    return !placement.isParked && inFlight[id, default: 0] == 0 && dragged[id] == nil
      && !isSuspended(window: id) && !isHidden(id) && isEligible(id)
  }

  /// Reads the frame of `id` and snaps it back when it is not at the expected frame. A window found
  /// in place starts with no fights again, so old fights do not add up to a give-up.
  private func verify(_ id: WindowID) {
    backend.readFrame(of: id) { [weak self] report in
      guard let self, let report, !report.isFullScreen, self.isSettled(id),
        let placement = self.placements[id], placement.gaveUpAt == nil
      else {
        return
      }
      guard !report.frame.isClose(to: placement.expected) else {
        self.placements[id]?.snapBacks = 0
        return
      }
      self.log("engine: window \(id) is out of its cell at \(report.frame)")
      self.snapBack(id, to: report.frame, isFight: false)
    }
  }

  // MARK: Hidden apps

  /// An app was hidden (Cmd-H). Each cell whose active tab belongs to the app shows its nearest
  /// visible tab instead. A cell with only hidden tabs shows no active tab.
  public func appHidden(pid: Int32) {
    guard isManaging, hiddenApps.insert(pid).inserted else {
      return
    }
    log("engine: app \(pid) hidden")
    for workspace in state.workspaces {
      for cell in workspace.layout.cellIDs {
        guard let contents = state.contents(of: CellRef(workspace: workspace.name, cell: cell)),
          let active = contents.active, owners[active] == pid, let next = visibleTab(near: contents)
        else {
          continue
        }
        dispatch(.showTab(next))
      }
    }
    onChange?()
  }

  /// A hidden app came back. Its windows are tabs again; the app's focused window becomes active
  /// through the focus event that follows.
  public func appUnhidden(pid: Int32) {
    guard isManaging, hiddenApps.remove(pid) != nil else {
      return
    }
    log("engine: app \(pid) unhidden")
    // A shown app can put its windows back at a frame of its own and send no move event.
    for (id, owner) in owners where owner == pid {
      placements[id]?.snapBacks = 0
      verify(id)
    }
    onChange?()
  }

  private func isHidden(_ id: WindowID) -> Bool {
    owners[id].map(hiddenApps.contains) ?? false
  }

  /// The nearest tab before the active one that is not hidden, else the nearest after it.
  private func visibleTab(near contents: CellContents) -> WindowID? {
    let windows = contents.windows
    let index = contents.activeIndex
    return (windows[..<index].reversed() + windows[(index + 1)...]).first { !isHidden($0) }
  }

  // MARK: Browser tab split

  /// Starts a tab split when the focused cell's active window is a supported browser.
  ///
  /// Flow: the backend presses the browser's "Move tab to new window" item. Until it reports,
  /// new windows of the browser wait in `deferred`, so no rule, float, or park acts on the new
  /// window. On `.moved`, the cell splits with the new half empty, and the new window goes there.
  /// Other deferred windows then get normal placement. On `.notMoved` (one tab, no menu item), the
  /// whole window moves, as in a plain split.
  ///
  /// - Returns: `false` when a plain split applies at once.
  private func splitTab(_ axis: Axis) -> Bool {
    guard splitsBrowserTabs, tabSplit == nil, let source = state.focus.flatMap(state.contents)?.active,
      let info = infos[source], let pid = owners[source], BrowserTabs.supports(info.bundleID)
    else {
      return false
    }
    nextTabSplitID += 1
    let id = nextTabSplitID
    tabSplit = TabSplit(id: id, pid: pid, source: source, axis: axis)
    log("engine: split moves the active tab of \(info.bundleID) window \(source)")
    backend.detachTab(of: source, bundleID: info.bundleID) { [weak self] result in
      self?.tabDetached(id, result)
    }
    return true
  }

  private func tabDetached(_ id: Int, _ result: TabDetach) {
    guard isManaging, let split = tabSplit, split.id == id else {
      return
    }
    switch result {
    case .notMoved:
      endTabSplit()
      dispatch(.split(split.axis))
    case .unconfirmed:
      log("engine: tab move not confirmed; no split")
      endTabSplit()
    case .moved(let window):
      // The split acts on the focused cell, so it must still hold the source window.
      guard let cell = state.cell(of: split.source), state.focus == cell else {
        log("engine: focus moved during the tab move; no split")
        endTabSplit()
        return
      }
      dispatch(.split(split.axis, movesWindow: false))
      guard let target = state.focus, target != cell else {
        endTabSplit()
        return
      }
      tabSplit?.destination = (window, target)
      if let deferred = split.deferred[window] {
        endTabSplit(placing: deferred)
        return
      }
      let timeout = tabWindowTimeout
      Task { @MainActor [weak self] in
        try? await Task.sleep(for: timeout)
        guard let self, self.tabSplit?.id == id else {
          return
        }
        self.log("engine: new tab window \(window) not seen; the new cell stays empty")
        self.endTabSplit()
      }
    }
  }

  /// Holds a new window of the browser during a tab split, or places the moved tab's window.
  private func tabWindowAppeared(_ snapshot: WindowSnapshot, isNearPosition: Bool) {
    let deferred = DeferredWindow(snapshot: snapshot, isNearPosition: isNearPosition)
    if tabSplit?.destination?.window == snapshot.info.id {
      endTabSplit(placing: deferred)
    } else {
      tabSplit?.deferred[snapshot.info.id] = deferred
    }
  }

  /// Ends the tab split. `placing` goes to the new cell. The other held windows get normal
  /// placement. A held window that is gone by now is dropped.
  private func endTabSplit(placing destination: DeferredWindow? = nil) {
    guard let split = tabSplit else {
      return
    }
    tabSplit = nil
    if let destination, let target = split.destination?.cell {
      log("engine: new tab window \(destination.snapshot.info.id) goes to \(target.cell)")
      place(destination.snapshot, isNearPosition: false, target: RestoreTarget(cell: target))
    }
    for (id, held) in split.deferred.sorted(by: { $0.key < $1.key })
    where id != destination?.snapshot.info.id && backend.exists(id) {
      windowAppeared(held.snapshot, isNearPosition: held.isNearPosition)
    }
  }

  /// Drops a tab split of `pid` without placing its held windows, for a released or quit app.
  private func cancelTabSplit(pid: Int32) {
    if tabSplit?.pid == pid {
      tabSplit = nil
    }
  }

  // MARK: Effects

  private func apply(_ effects: [Effect]) {
    for effect in effects where !isReleasing(effect) {
      switch effect {
      case .setFrame(let id, let frame):
        placements[id] = Placement(requested: frame)
        // Spaces mode: a window off the shown Space keeps the placement, and `enforce` writes it
        // when its Space shows. A transfer's own write moves the window to the other display.
        if isEligible(id) || (transaction?.participants[id]?.frame).map({ $0 == frame }) == true {
          write(id)
        }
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
  /// During a resize, a window has one write in flight at most, so a slow app gets only the last frame.
  private func write(_ id: WindowID) {
    guard var placement = placements[id] else {
      return
    }
    if isResizing, !placement.isParked, inFlight[id, default: 0] > 0, transaction?.holds(id) != true {
      unsettled.insert(id)
      return
    }
    unsettled.remove(id)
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
    if let transaction, let participant = transaction.participants[id], participant.frame == requested,
      !participant.isDone
    {
      if let actual, placements[id]?.requested == requested {
        placements[id]?.expected = actual
      }
      if transaction.carry?.window == id, transaction.phase == .write, actual != nil {
        navigate(transaction.id)
      } else if transaction.carry == nil, actual != nil,
        spaceDriver?.spaces(of: [id])[id] != participant.space
      {
        retryTransfer(of: id, in: transaction.id)
      } else {
        finishParticipant(id, isGone: false)
      }
      return
    }
    if inFlight[id] == 0, unsettled.contains(id) {
      if isWritable(id) {
        write(id)
      }
      return
    }
    guard isManaging, var placement = placements[id], placement.requested == requested, let actual,
      isEligible(id)
    else {
      // A newer placement replaced this one, the window is gone and the destroy path cleans up, or
      // the window left the shown Space.
      return
    }
    let isTooBig = actual.width > requested.width + 1 || actual.height > requested.height + 1
    switch placement.attempt {
    case .first where isTooBig && !placement.isParked && (isResizing || !isWritable(id)),
      .retry where isTooBig && !placement.isParked && (isResizing || !isWritable(id)):
      placement.expected = actual
      placement.attempt = .first
      placements[id] = placement
      unsettled.insert(id)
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
      if !placement.isParked, inFlight[id, default: 0] == 0 {
        // The window sits still now, so its focus border and corner fill can show at the new frame.
        onChange?()
      }
    }
  }

  // MARK: Hiding

  /// Unhides every hidden window, stops management, then calls `completion`. For orderly quit and
  /// `Restore all windows`. A window that does not answer keeps its record for startup recovery.
  public func restoreAll(completion: @escaping @MainActor () -> Void) {
    isManaging = false
    isResizing = false
    unsettled = []
    tabSplit = nil
    dragged = [:]
    dropItem = nil
    dropTarget = nil
    onChange?()
    if !hideRecords.isEmpty {
      log("engine: restoring \(hideRecords.count) hidden window(s)")
    }
    restore(hideRecords.values.sorted { $0.window < $1.window }, onFailure: { _ in }, completion: completion)
  }

  /// Sets the displays the edition covers, then calls `completion`.
  ///
  /// When the set gets smaller, the windows whose workspace is on a display that left the set are
  /// released in one batch: the reducer drops them, hidden ones go back to their saved frame, and the
  /// engine forgets them after every restore has answered. A failed restore goes to `onReleaseFailed`.
  ///
  /// - Parameters:
  ///   - ids: The licensed displays, or `nil` for every display.
  ///   - completion: Runs once, after the release.
  public func setLicensedDisplays(_ ids: Set<DisplayID>?, completion: @escaping @MainActor () -> Void) {
    licensed = ids
    onChange?()
    guard let ids else {
      completion()
      return
    }
    // The workspace display decides, not the frame, so a window still moving to its cell stays.
    let targets = owners.keys.filter { id in display(of: id).map { !ids.contains($0) } ?? false }.sorted()
    guard !targets.isEmpty else {
      completion()
      return
    }
    log("engine: releasing \(targets.count) window(s) on unlicensed displays")
    releasing.formUnion(targets)
    for id in targets {
      placements[id] = nil
      overflows[id] = nil
      dragged[id] = nil
      unsettled.remove(id)
    }
    for id in targets {
      dispatch(.windowGone(id))
    }
    let records = targets.compactMap { hideRecords[$0] }
    restore(
      records,
      onFailure: { [weak self] record in
        self?.log("engine: window \(record.window) did not come back; kept for a later restore")
        self?.onReleaseFailed?(record)
        self?.hideRecords[record.window] = nil
      },
      completion: { [weak self] in
        guard let self else {
          return
        }
        for id in targets where releasing.contains(id) {
          forget(id)
        }
        releasing.subtract(targets)
        saveHideRecords()
        onChange?()
        completion()
      })
  }

  /// Restores `records` through the backend. A record goes away when its window came back; a failed
  /// one goes to `onFailure`. Calls `completion` once, after every restore has answered.
  private func restore(
    _ records: [HideRecord], onFailure: @escaping @MainActor (HideRecord) -> Void,
    completion: @escaping @MainActor () -> Void
  ) {
    var pending = records.count
    guard pending > 0 else {
      completion()
      return
    }
    for record in records {
      backend.restore(record) { [weak self] isRestored in
        if isRestored {
          self?.hideRecords[record.window] = nil
        } else {
          onFailure(record)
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
        placement.gaveUpAt = .now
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
      // A window on another Space is offscreen too, so only windows of shown Spaces count.
      guard pid == snapshot.pid, let placement = placements[id], isEligible(id),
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
    unsettled.remove(id)
    titleBarButtons[id] = nil
    dragged[id] = nil
    observedSpaces[id] = nil
    moves[id] = nil
  }

  // MARK: Native Spaces

  /// `true` when the engine may write `id`. Parked mode: always. Spaces mode: the window is in a
  /// shown workspace of a running display, no transaction holds it, and its last observed Space is
  /// the Space its display shows. A window with no observed Space yet passes.
  private func isEligible(_ id: WindowID) -> Bool {
    guard spaceDriver != nil else {
      return true
    }
    // A scratchpad window has no cell, but it shows on the focused display like an active workspace.
    let isOnActiveWorkspace =
      state.scratchpad.contains(id) || state.cell(of: id).map { state.isActive($0.workspace) } == true
    guard transaction?.holds(id) != true, isOnActiveWorkspace, let display = display(of: id),
      !isPaused(display)
    else {
      return false
    }
    guard let space = observedSpaces[id] else {
      return true
    }
    return space == spaceLayout?.displays[display]?.current
  }

  /// Applies what macOS Spaces show now. Call it on every Space change notification, after a display
  /// change, and from `audit`. Parked mode: does nothing.
  ///
  /// Order matters: read the snapshot, pause the displays whose Space has no workspace, apply one
  /// `.spacesObserved`, resume the mapped displays and write their windows, then report the shown
  /// Spaces. No frame write comes from a state between these steps.
  public func spacesChanged() {
    guard let spaceDriver, isManaging else {
      return
    }
    let layout = spaceDriver.layout()
    let oldCounts = spaceLayout?.counts
    // Stored before the callback: the callback reloads the config, and that reload calls this
    // function again. With the old counts still stored, each nested call saw a change and recursed
    // until the stack overflowed.
    spaceLayout = layout
    if let oldCounts, oldCounts != layout.counts {
      log("engine: Space counts changed to \(layout.counts.sorted { $0.key < $1.key }.map(\.value))")
      onSpaceCountsChanged?(layout.counts)
    }
    let windows = owners.keys.filter { transaction?.holds($0) != true }.sorted()
    let spaces = spaceDriver.spaces(of: windows)
    observedSpaces.merge(spaces) { $1 }

    let shown = layout.shown(in: state)
    for display in Set(state.displays.keys).subtracting(shown.keys) where !suspended.contains(display) {
      suspended.insert(display)
      log("engine: display \(display) shows a Space with no workspace; paused")
    }
    let moves: [WindowID: String] = spaces.reduce(into: [:]) { moves, entry in
      guard let ref = state.cell(of: entry.key),
        let name = layout.workspace(of: entry.value, preferring: display(of: entry.key), in: state),
        name != ref.workspace
      else {
        return
      }
      moves[entry.key] = name
    }
    let newlyShown = shown.filter { state.activeWorkspaces[$0.key] != $0.value }
    if !newlyShown.isEmpty || !moves.isEmpty {
      for (window, name) in moves {
        log("engine: window \(window) is on the Space of \(name)")
      }
      dispatch(.spacesObserved(shown: shown, moves: moves))
    }

    let resumed = Set(shown.keys).intersection(suspended)
    for display in resumed {
      suspended.remove(display)
      log("engine: display \(display) resumed")
    }
    let displays = resumed.union(newlyShown.keys)
    enforce(placements.keys.filter { display(of: $0).map(displays.contains) ?? false })
    scannedWorkspaces.formUnion(shown.values)
    onChange?()
    if !displays.isEmpty {
      onSpacesShown?()
    }
  }

  /// Writes each eligible window in `windows` to the frame of its cell in the current state. A write
  /// that `apply` skipped, or a window macOS moved while its Space was hidden, gets its cell again,
  /// also when no diff names the window.
  func enforce(_ windows: [WindowID]) {
    let frames = visibleFrames(of: state)
    for id in windows where dragged[id] == nil && !isHidden(id) && isEligible(id) {
      guard let frame = frames[id] else {
        continue
      }
      if placements[id]?.requested == frame, inFlight[id, default: 0] > 0 {
        continue
      }
      placements[id] = Placement(requested: frame)
      write(id)
    }
  }

  /// Shows the Space of workspace `name`. The state changes when macOS reports the Space change.
  private func showWorkspace(_ name: String) {
    guard let spaceDriver, let name = state.resolveWorkspace(name) else {
      return
    }
    guard let position = spaceDriver.layout().position(of: name, in: state) else {
      log("engine: workspace \(name) has no Space; add a Space in Mission Control")
      return
    }
    spaceDriver.show(display: position.display, index: position.index)
  }

  /// Moves the focused window to the Space of workspace `name`. A workspace shown on another display
  /// takes the window with a frame write (a transfer). A hidden workspace takes it with a carry:
  /// a frame write onto its display when that is another display, then a title-bar hold while
  /// macOS shows the Space.
  private func carryFocusedWindow(to name: String) {
    guard let spaceDriver, let name = state.resolveWorkspace(name), let source = state.focus,
      source.workspace != name, let window = state.contents(of: source)?.active
    else {
      return
    }
    guard transaction == nil else {
      log("engine: a Space move is running; send to \(name) ignored")
      return
    }
    if state.isActive(name) {
      dispatch(.moveToWorkspace(name))
      return
    }
    let layout = spaceDriver.layout()
    spaceLayout = layout
    guard let position = layout.position(of: name, in: state),
      let space = layout.displays[position.display]?.user[position.index]
    else {
      log("engine: workspace \(name) has no Space; add a Space in Mission Control")
      return
    }
    // The frame the window takes on the target display while macOS still shows another Space there.
    var frame: CGRect?
    if display(of: window) != position.display {
      var preview = reduce(state, .moveToWorkspace(name)).0
      preview = reduce(preview, .spacesObserved(shown: [position.display: name], moves: [:])).0
      frame = visibleFrames(of: preview)[window]
    }
    nextTransactionID += 1
    transaction = SpaceTransaction(
      id: nextTransactionID, phase: frame == nil ? .navigate : .write,
      participants: [window: .init(frame: frame, space: space)],
      carry: .init(window: window, workspace: name, display: position.display, index: position.index),
      focus: window)
    log("engine: carry window \(window) to \(name)")
    guard let frame else {
      navigate(nextTransactionID)
      return
    }
    placements[window] = Placement(requested: frame)
    write(window)
    expire(nextTransactionID, phase: .write, after: transactionStepTimeout)
  }

  /// Starts the title-bar hold of carry transaction `id`.
  private func navigate(_ id: Int) {
    guard let spaceDriver, let carry = transaction?.carry, transaction?.id == id else {
      return
    }
    transaction?.phase = .navigate
    let frame = placements[carry.window]?.expected
    let grab =
      buttonFrame(of: carry.window).map { CGPoint(x: $0.maxX + 8, y: $0.midY) }
      ?? frame.map { CGPoint(x: $0.midX, y: $0.minY + 12) } ?? .zero
    let spaces = spaceLayout?.displays[carry.display]
    let steps = spaces.flatMap { spaces in
      spaces.user.firstIndex(of: spaces.current).map { abs($0 - carry.index) }
    }
    spaceDriver.carry(carry.window, grab: grab, display: carry.display, index: carry.index) { [weak self] in
      guard let self, self.transaction?.id == id, self.transaction?.phase == .navigate else {
        return
      }
      self.finishParticipant(carry.window, isGone: false)
    }
    expire(id, phase: .navigate, after: transactionStepTimeout * ((steps ?? 1) + 1))
  }

  /// Starts transfer transactions: windows the last command put in a workspace on another display.
  /// A frame write onto a display puts the window on the Space that display shows.
  ///
  /// - Returns: `true` when a transaction started, so the caller holds the raises and the focus.
  private func beginTransfer(from previous: State, arrival: Arrival?) -> Bool {
    guard spaceDriver != nil, transaction == nil else {
      return false
    }
    func display(of id: WindowID, in state: State) -> DisplayID? {
      state.cell(of: id).flatMap { ref in state.workspaces.first { $0.name == ref.workspace }?.display }
    }
    let frames = visibleFrames(of: state)
    let participants: [WindowID: SpaceTransaction.Participant] = owners.keys.reduce(into: [:]) { result, id in
      let source = arrival?.window == id ? arrival?.from : display(of: id, in: previous)
      guard let from = source, let to = display(of: id, in: state), from != to,
        let frame = frames[id]
      else {
        return
      }
      result[id] = .init(frame: frame, space: spaceLayout?.displays[to]?.current)
    }
    guard !participants.isEmpty else {
      return false
    }
    nextTransactionID += 1
    transaction = SpaceTransaction(
      id: nextTransactionID, phase: .write, participants: participants, carry: nil)
    expire(nextTransactionID, phase: .write, after: transactionStepTimeout)
    return true
  }

  /// Writes the frame of `window` again. An app can undo the first write while its drag ends, and
  /// macOS can report the old Space for a moment. `expire` ends the retries.
  private func retryTransfer(of window: WindowID, in id: Int) {
    let delay = transferRetryDelay
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: delay)
      guard let self, self.transaction?.id == id, self.transaction?.participants[window]?.isDone == false
      else {
        return
      }
      self.write(window)
    }
  }

  /// Ends transaction `id` when it is still in `phase` after `delay`. A carry gets its mouse
  /// released first.
  private func expire(_ id: Int, phase: SpaceTransaction.Phase, after delay: Duration) {
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: delay)
      guard let self, let transaction = self.transaction, transaction.id == id, transaction.phase == phase
      else {
        return
      }
      self.log("engine: Space move \(id) timed out")
      if phase == .navigate {
        self.spaceDriver?.cancelCarry()
      }
      for (window, participant) in transaction.participants where !participant.isDone {
        self.finishParticipant(window, isGone: false)
      }
    }
  }

  /// Marks `id` done in the running transaction and checks where macOS put it. The transaction ends
  /// when every participant is done.
  private func finishParticipant(_ id: WindowID, isGone: Bool) {
    guard let participant = transaction?.participants[id], !participant.isDone else {
      return
    }
    var hasSucceeded = false
    if !isGone, let space = spaceDriver?.spaces(of: [id])[id] {
      observedSpaces[id] = space
      hasSucceeded = space == participant.space
    }
    transaction?.participants[id]?.isDone = true
    transaction?.participants[id]?.hasSucceeded = hasSucceeded
    if !isGone, !hasSucceeded {
      log(
        "engine: \(transaction?.carry == nil ? "transfer" : "carry") of window \(id) failed, frame "
          + "\(placements[id].map { "\($0.expected)" } ?? "unknown")")
    }
    guard let transaction, transaction.participants.values.allSatisfy(\.isDone) else {
      return
    }
    self.transaction = nil
    // Reconcile: a window on an unexpected Space goes to that Space's workspace, and a carry that
    // landed moves its window to the target entry cell.
    spacesChanged()
    if let carry = transaction.carry, transaction.participants[carry.window]?.hasSucceeded == true {
      watchMove(of: carry.window)
    }
    let windows = Array(transaction.participants.keys)
    enforce(windows)
    let failed = Set(transaction.participants.filter { !$0.value.hasSucceeded }.keys)
    for window in transaction.raises where !failed.contains(window) && owners[window] != nil {
      backend.raise(window)
    }
    if let focus = transaction.focus, !failed.contains(focus), owners[focus] != nil {
      backend.focus(focus)
    }
    onChange?()
  }

  private func display(of window: WindowID) -> DisplayID? {
    if state.scratchpad.contains(window) {
      return state.scratchpadParkingDisplay
    }
    return state.cell(of: window).flatMap { ref in
      state.workspaces.first { $0.name == ref.workspace }?.display
    }
  }

  /// `true` when `display` shows a Space with no workspace or is outside the licensed displays.
  private func isPaused(_ display: DisplayID) -> Bool {
    suspended.contains(display) || !(licensed?.contains(display) ?? true)
  }

  private func isReleasing(_ effect: Effect) -> Bool {
    switch effect {
    case .setFrame(let id, _), .park(let id, _, _), .minimize(let id, _), .unminimize(let id), .raise(let id):
      releasing.contains(id)
    case .showHeader, .hideHeader:
      false
    }
  }

  private func isSuspended(window: WindowID) -> Bool {
    display(of: window).map(isPaused) ?? false
  }

  private func isSuspended(workspace: String) -> Bool {
    state.workspaces.first { $0.name == workspace }.map { isPaused($0.display) } ?? false
  }

  /// `true` when the display under the center of `frame` is suspended.
  private func isSuspended(at frame: CGRect) -> Bool {
    let center = CGPoint(x: frame.midX, y: frame.midY)
    return state.displays.values.first { $0.frame.contains(center) }.map { isPaused($0.id) } ?? false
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
  /// When the engine accepted the app's own frame after `maxSnapBacks` fights.
  var gaveUpAt: ContinuousClock.Instant?

  init(requested: CGRect, isParked: Bool = false) {
    self.requested = requested
    self.isParked = isParked
    expected = requested
  }
}

/// A window that was opened: the cursor then, and when that position stops to count.
private struct Opening {
  let cursor: CGPoint
  let start: ContinuousClock.Instant
  var deadline: ContinuousClock.Instant
}

/// The cell that the next window of an app gets (`Engine.openHere`).
private struct PendingLaunch {
  let bundleID: String
  let cell: CellRef
  let start: ContinuousClock.Instant
  let deadline: ContinuousClock.Instant
}

/// A new window that goes to another display than `from`, the one it opened on.
private typealias Arrival = (window: WindowID, from: DisplayID)

/// A browser tab split in progress (`Engine.splitTab`).
private struct TabSplit {
  let id: Int
  let pid: Int32
  let source: WindowID
  let axis: Axis
  /// New windows of the browser that wait for the split to end.
  var deferred: [WindowID: DeferredWindow] = [:]
  /// The moved tab's window and its cell, after the browser reports the move.
  var destination: (window: WindowID, cell: CellRef)?
}

private struct DeferredWindow {
  let snapshot: WindowSnapshot
  let isNearPosition: Bool
}

/// What a drag carries: a window (its title bar or its header tab) or a whole cell (its header).
public enum DragItem: Sendable, Equatable {
  case window(WindowID)
  case cell(CellRef)
}

extension CGRect {
  /// The distance from `point` to this rectangle, 0 inside it.
  fileprivate func distance(to point: CGPoint) -> CGFloat {
    hypot(max(minX - point.x, 0, point.x - maxX), max(minY - point.y, 0, point.y - maxY))
  }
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
    case .windowAppeared, .windowGone, .windowFocused, .showTab, .windowReplaced, .displaysChanged,
      .reconfigure,
      .setRatios, .setFixedLayout, .fitCell, .moveDivider, .removeEmptyCells, .pruneEmptyCells,
      .spacesObserved:
      false
    // A floated window keeps focus. A window put back is the active tab and has focus already.
    case .toggleFloat:
      false
    case .focus, .selectTab, .cycleTab, .jumpToTab, .focusCell, .moveTab, .swap, .assign, .swapCells, .split,
      .expand, .toggleTabs, .removeCell, .activateWorkspace, .moveToWorkspace, .moveToDisplay, .applyLayout,
      .toggleScratchpad, .moveToScratchpad, .focusWindow:
      true
    }
  }

  /// `true` for commands that put a window in another cell of the user's choice.
  fileprivate var movesWindows: Bool {
    switch self {
    case .assign, .swapCells, .swap, .moveTab, .moveToWorkspace, .moveToDisplay: true
    default: false
    }
  }

  /// `true` for events after which the reducer picks the visible workspaces itself. Spaces mode then
  /// reads the native Spaces again.
  fileprivate var remapsWorkspaces: Bool {
    switch self {
    case .reconfigure, .displaysChanged: true
    default: false
    }
  }
}

extension Effect {
  fileprivate var isRaise: Bool {
    if case .raise = self {
      return true
    }
    return false
  }
}
