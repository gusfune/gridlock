// AI-generated (Claude, Gridlock M1 Core): the pure reducer `(State, Event) -> (State, [Effect])`.
//
// The reducer changes the state, renders the visible scene before and after, and emits the
// difference as effects. Raises come last, so a window is in place before it comes to the front.
import CoreGraphics

/// An OS event or a user command.
public enum Event: Sendable, Hashable {
  /// A window was first seen. `restoreHint` is a manual assignment restored from `state.json`.
  /// `workspace` is the workspace of the window's macOS Space in spaces mode. It limits the hint, the
  /// rule cell, and the slot to that workspace.
  case windowAppeared(WindowInfo, restoreHint: RestoreTarget? = nil, workspace: String? = nil)
  case windowGone(WindowID)
  /// The OS focused a window. A managed window becomes the active tab and its cell gets focus.
  case windowFocused(WindowID)
  /// Makes a window the active tab of its cell with no focus change, for a tab that takes the place
  /// of a hidden app's window.
  case showTab(WindowID)
  /// A native tab (`new`) took the place of `old` at the same frame (M0 finding 8).
  /// `new` keeps the tab slot of `old`.
  case windowReplaced(old: WindowID, new: WindowID)
  /// Focuses a cell, such as the cell of a clicked header. Does not collapse an expanded cell.
  case focus(CellRef)
  /// Makes tab `index` of a cell active and focuses the cell. A header tab click sends this.
  case selectTab(CellRef, index: Int)
  /// Moves the active tab of the focused cell by `offset`, with wrap-around. Next tab is `1`.
  case cycleTab(Int)
  /// Makes tab `index` of the focused cell active. A jump-to-tab hotkey sends this.
  case jumpToTab(Int)
  case focusCell(Direction)
  /// Move the active tab of the focused cell to the neighbour cell.
  case moveTab(Direction)
  /// Swap all tabs of the focused cell with the neighbour cell.
  case swap(Direction)
  /// Moves a window into a cell, such as a dropped window or tab. The window becomes the active
  /// tab and the cell gets focus. A drop on the cell that holds the window does nothing.
  case assign(WindowID, to: CellRef)
  /// Swaps all tabs of two cells, such as a header dropped on another header. `to` gets focus.
  case swapCells(CellRef, to: CellRef)
  /// Split the focused cell. The active tab moves into the new cell. With `movesWindow` set to
  /// `false`, the new cell stays empty and takes focus, for a browser tab that arrives as a new window.
  case split(Axis, movesWindow: Bool = true)
  /// Expand or zoom the focused cell. The same command again toggles back.
  case expand(ExpandMode)
  /// Turns tabs on or off for the focused cell. A cell with tabs on takes new windows as tabs.
  case toggleTabs
  /// Removes the focused cell when it is empty and not the last cell. Its neighbours take its space.
  case removeCell
  /// Sets the ratios of the top split of a workspace. Ignored unless there is one ratio per part,
  /// each above 0, with a sum of 1.
  case setRatios(workspace: String, ratios: [Double])
  /// Turns the fixed layout of a workspace on or off. See `Workspace.isFixedLayout`.
  case setFixedLayout(workspace: String, isOn: Bool)
  /// Grows a cell so its window area is at least `width` by `height`, such as the smallest size its
  /// window accepts. The other parts of the nearest split on each axis give up the space in
  /// proportion. A cell takes at most `State.maxFitShare` of a split.
  case fitCell(CellRef, width: Double, height: Double)
  /// Moves the centre of a divider to a position on its split axis, in AX coordinates. The child
  /// before the divider takes the change, and the other children of the split keep their proportions.
  /// No child gets smaller than `State.minShare` of the split.
  case moveDivider(DividerID, to: Double)
  /// Removes every empty cell that is not the last cell of its workspace. Sent once after start, when
  /// the windows of the last session are back, so cells they no longer fill go away.
  case removeEmptyCells
  /// `removeEmptyCells` for the named workspaces only. Spaces mode prunes a workspace only after its
  /// Space showed once, so the windows on it had a chance to come back.
  case pruneEmptyCells(Set<String>)
  /// Shows a workspace on its display and focuses its entry cell. The workspace it replaces hides.
  case activateWorkspace(String)
  /// Sends the active tab of the focused cell to the entry cell of another workspace. Focus stays.
  case moveToWorkspace(String)
  /// Spaces mode: macOS shows other Spaces or moved windows between them. `shown` maps each display
  /// to the workspace of its current Space. Each window in `moves` goes to the entry cell of its
  /// workspace. One event gives one diff, so no in-between state writes a frame.
  case spacesObserved(shown: [DisplayID: String], moves: [WindowID: String])
  /// Moves the active tab of the focused cell to the entry cell of the active workspace on the
  /// display `offset` steps to the right (negative: left), with wrap-around. Focus follows.
  case moveToDisplay(Int)
  /// The connected displays changed. `added` holds new workspaces for displays seen first now.
  /// Workspaces of a disconnected display move to the primary display (the first in the list) and
  /// return home when it reconnects.
  case displaysChanged([Display], added: [Workspace])
  /// Floats the focused window, or puts a floating focused window back as a tab of the focused cell.
  case toggleFloat
  /// Shows the hidden scratchpad on the focused display. A shown scratchpad without focus comes to
  /// the front. A shown scratchpad with focus hides.
  case toggleScratchpad
  /// Focuses `window` wherever it is: a hidden workspace shows, the cell selects its tab, and a
  /// hidden scratchpad shows.
  case focusWindow(WindowID)
  /// Moves the focused window to the hidden scratchpad. A scratchpad window goes back as a tab of
  /// the focused cell.
  case moveToScratchpad
  /// The config changed (hot reload). `workspaces` replace the current ones and come with empty
  /// cells. Windows keep their cell when the workspace and cell still exist. Otherwise they move as
  /// tabs to the cell closest to where their cell was, in the same workspace, or in the first
  /// workspace of the same display. A window in `placements` goes to that cell when it exists.
  case reconfigure(
    FrameSettings, workspaces: [Workspace], rules: [Rule], placements: [WindowID: CellRef] = [:])
  /// Replaces the layout of a workspace, such as with a blueprint. Each window goes to its cell in
  /// `placements`. A window with no valid entry goes to the cell closest to where it was. `slots`
  /// replace the workspace slots. Tabs settings and the expansion reset, and the first cell gets
  /// focus when the workspace is visible.
  case applyLayout(
    workspace: String, layout: Layout, slots: [CellID: [String]], placements: [WindowID: CellID])
}

/// A side effect for the engine to apply through AX and the overlay.
public enum Effect: Sendable, Equatable {
  case setFrame(WindowID, CGRect)
  /// Hides a window of a hidden workspace at a parking frame. `restore` is its cell frame, where an
  /// orderly quit or a crash recovery puts it back.
  case park(WindowID, CGRect, restore: CGRect)
  /// Hides a window by minimizing it, on a display with no safe parking corner.
  case minimize(WindowID, restore: CGRect)
  /// Reverses `minimize`. A `setFrame` for the same window follows.
  case unminimize(WindowID)
  case raise(WindowID)
  case showHeader(CellRef, CGRect)
  case hideHeader(CellRef)
}

/// Applies `event` to `state`.
///
/// Assignment precedence: restore hint, then rule, then the focused cell. Rules apply only when a
/// window is first seen, so a known window never moves back to its rule cell. A hint or a rule
/// stacks the window as a tab. Without one, the window takes the focused cell when the cell is
/// empty or has tabs on. Otherwise the focused cell splits along its longer side, and the window
/// takes the new half. Commands other than
/// `expand` collapse an expanded cell first.
///
/// - Parameters:
///   - state: The current state.
///   - event: The event to apply.
/// - Returns: The next state and the effects to apply, in order.
public func reduce(_ state: State, _ event: Event) -> (State, [Effect]) {
  var next = state
  var raises: [WindowID] = []

  switch event {
  case .windowAppeared(let info, let restoreHint, let workspace):
    raises = next.place(info, restoreHint: restoreHint, scope: workspace)
  case .windowGone(let window):
    raises = next.removeWindow(window)
  case .windowFocused(let window):
    next.focusWindow(window)
  case .showTab(let window):
    raises = next.showTab(window)
  case .windowReplaced(let old, let new):
    if let ref = next.cell(of: old), next.cell(of: new) == nil {
      next.update(ref) { $0.replace(old, with: new) }
    } else if let index = next.scratchpad.firstIndex(of: old), !next.scratchpad.contains(new) {
      next.scratchpad[index] = new
    }
  case .focus(let ref):
    raises = next.focusCell(ref)
  case .selectTab(let ref, let index):
    raises = next.selectTab(ref, index: index)
  case .cycleTab(let offset):
    raises = next.cycleTab(offset)
  case .jumpToTab(let index):
    raises = next.focus.map { next.selectTab($0, index: index) } ?? []
  case .focusCell(let direction):
    raises = next.focusNeighbour(direction)
  case .moveTab(let direction):
    raises = next.moveTab(direction)
  case .swap(let direction):
    raises = next.swap(direction)
  case .assign(let window, let target):
    raises = next.assign(window, to: target)
  case .swapCells(let source, let target):
    raises = next.swapCells(source, target)
  case .split(let axis, let movesWindow):
    raises = next.split(axis, movesWindow: movesWindow)
  case .expand(let mode):
    raises = next.toggleExpand(mode)
  case .toggleTabs:
    next.toggleTabs()
  case .removeCell:
    next.removeCell()
  case .setRatios(let workspace, let ratios):
    next.setRatios(workspace, ratios)
  case .setFixedLayout(let workspace, let isOn):
    if let index = next.workspaceIndex(workspace) {
      next.workspaces[index].isFixedLayout = isOn
    }
  case .fitCell(let ref, let width, let height):
    next.fitCell(ref, width: width, height: height)
  case .moveDivider(let id, let position):
    next.moveDivider(id, to: position)
  case .removeEmptyCells:
    next.removeEmptyCells(in: Set(next.workspaces.map(\.name)))
  case .pruneEmptyCells(let names):
    next.removeEmptyCells(in: names)
  case .spacesObserved(let shown, let moves):
    next.observeSpaces(shown: shown, moves: moves)
  case .activateWorkspace(let name):
    raises = next.activateWorkspace(name)
  case .moveToWorkspace(let name):
    raises = next.moveToWorkspace(name)
  case .moveToDisplay(let offset):
    raises = next.moveToDisplay(offset)
  case .displaysChanged(let displays, let added):
    next.displaysChanged(displays, added: added)
  case .toggleFloat:
    raises = next.toggleFloat()
  case .toggleScratchpad:
    raises = next.toggleScratchpad()
  case .moveToScratchpad:
    raises = next.moveToScratchpad()
  case .focusWindow(let window):
    raises = next.focusAnyWindow(window)
  case .reconfigure(let settings, let workspaces, let rules, let placements):
    next.reconfigure(settings, workspaces: workspaces, rules: rules, placements: placements)
  case .applyLayout(let workspace, let layout, let slots, let placements):
    raises = next.applyLayout(workspace, layout: layout, slots: slots, placements: placements)
  }
  if event.removesEmptiedCells {
    next.removeEmptiedCells(since: state)
  }

  return (next, diff(scene(of: state), scene(of: next)) + raises.map(Effect.raise))
}

/// Returns the effects that bring the screen from empty to `state`. The engine uses this at start.
public func initialEffects(for state: State) -> [Effect] {
  let target = scene(of: state)
  let raises = target.headers.keys.sorted().compactMap { state.contents(of: $0)?.active }
  return diff(Scene(), target) + raises.map(Effect.raise)
}

// MARK: - Event handlers

extension State {
  /// With a `scope` (spaces mode), the window stays in that workspace: a hint for another workspace
  /// uses only its position, and a rule's workspace is ignored, because a move to another workspace
  /// would switch the user's Space.
  fileprivate mutating func place(_ info: WindowInfo, restoreHint: RestoreTarget?, scope: String?)
    -> [WindowID]
  {
    guard info.isManageable, cell(of: info.id) == nil, !scratchpad.contains(info.id) else {
      return []
    }
    let rule = matchRule(rules, bundleID: info.bundleID, title: info.title)
    // A hint whose cell is gone goes to the closest cell where that cell was.
    let hinted = restoreHint.flatMap { hint in
      let workspace = scope ?? hint.cell.workspace
      let cell = hint.cell.workspace == workspace ? existing(hint.cell) : nil
      return cell ?? hint.center.flatMap { closestCell(in: workspace, to: $0) }
    }
    if hinted == nil, rule == .float {
      return []
    }
    if hinted == nil, rule == .scratchpad {
      scratchpad.append(info.id)
      return []
    }
    let explicit = hinted ?? homeCell(for: info, scope: scope)
    let base = scope.map { scope in focus.flatMap { $0.workspace == scope ? $0 : nil } ?? entryCell(of: scope)
    }
    let fallback = explicit == nil ? (base ?? focus).map { cellForNewWindow($0) } : nil
    guard let target = explicit ?? fallback else {
      return []
    }
    update(target) { $0.append(info.id) }
    if focus == nil || (explicit == nil && target != focus) {
      focus = target
    }
    return isActive(target.workspace) ? [info.id] : []
  }

  fileprivate mutating func removeWindow(_ window: WindowID) -> [WindowID] {
    removeFromScratchpad(window)
    guard let ref = cell(of: window), let before = contents(of: ref) else {
      floating.remove(window)
      if focusedWindow == window {
        focusedWindow = nil
      }
      return []
    }
    update(ref) { $0.remove(window) }
    floating.remove(window)
    if focusedWindow == window {
      focusedWindow = nil
    }
    guard before.active == window, isActive(ref.workspace), let active = contents(of: ref)?.active else {
      return []
    }
    return [active]
  }

  /// The OS already raised the window, so this returns no raises. A window of a hidden workspace
  /// (focused with cmd-tab, for example) shows its workspace. In spaces mode only macOS shows a
  /// Space, so a focus event for a window of a hidden workspace changes nothing.
  fileprivate mutating func focusWindow(_ window: WindowID) {
    let ref = cell(of: window)
    if hidesWithSpaces, let ref, !isActive(ref.workspace) {
      return
    }
    focusedWindow = window
    if scratchpad.contains(window), scratchpadDisplay == nil {
      showScratchpad()
    }
    guard let ref, let index = workspaceIndex(ref.workspace) else {
      return
    }
    update(ref) { $0.activate(window) }
    if !isActive(ref.workspace), displays[workspaces[index].display] != nil {
      activeWorkspaces[workspaces[index].display] = ref.workspace
    }
    focus = ref
  }

  fileprivate mutating func showTab(_ window: WindowID) -> [WindowID] {
    guard let ref = cell(of: window) else {
      return []
    }
    update(ref) { $0.activate(window) }
    return isActive(ref.workspace) ? [window] : []
  }

  fileprivate mutating func focusCell(_ ref: CellRef) -> [WindowID] {
    guard contents(of: ref) != nil, isActive(ref.workspace) else {
      return []
    }
    focus = ref
    return contents(of: ref)?.active.map { [$0] } ?? []
  }

  fileprivate mutating func selectTab(_ ref: CellRef, index: Int) -> [WindowID] {
    guard let windows = contents(of: ref)?.windows, windows.indices.contains(index) else {
      return []
    }
    update(ref) { $0.activate(windows[index]) }
    return focusCell(ref)
  }

  fileprivate mutating func cycleTab(_ offset: Int) -> [WindowID] {
    guard let ref = focus, let contents = contents(of: ref), !contents.windows.isEmpty else {
      return []
    }
    let count = contents.windows.count
    return selectTab(ref, index: ((contents.activeIndex + offset) % count + count) % count)
  }

  fileprivate mutating func focusNeighbour(_ direction: Direction) -> [WindowID] {
    guard let target = neighbour(direction) else {
      return []
    }
    collapse(target.workspace)
    focus = target
    return contents(of: target)?.active.map { [$0] } ?? []
  }

  fileprivate mutating func moveTab(_ direction: Direction) -> [WindowID] {
    guard let window = focus.flatMap(contents)?.active, let target = neighbour(direction) else {
      return []
    }
    return assign(window, to: target)
  }

  fileprivate mutating func swap(_ direction: Direction) -> [WindowID] {
    guard let source = focus, let target = neighbour(direction) else {
      return []
    }
    return swapCells(source, target)
  }

  /// The target must be on an active workspace, so a window never moves to a hidden workspace.
  fileprivate mutating func assign(_ window: WindowID, to target: CellRef) -> [WindowID] {
    guard let source = cell(of: window), source != target, existing(target) != nil,
      isActive(target.workspace)
    else {
      return []
    }
    collapse(source.workspace)
    collapse(target.workspace)
    update(source) { $0.remove(window) }
    update(target) { $0.append(window) }
    focus = target
    return [window]
  }

  fileprivate mutating func swapCells(_ source: CellRef, _ target: CellRef) -> [WindowID] {
    guard source != target, let first = contents(of: source), let second = contents(of: target),
      isActive(source.workspace), isActive(target.workspace)
    else {
      return []
    }
    collapse(source.workspace)
    collapse(target.workspace)
    update(source) { $0 = second }
    update(target) { $0 = first }
    focus = target
    // The focused cell's window comes last, so it ends up frontmost.
    return [second.active, first.active].compactMap { $0 }
  }

  fileprivate mutating func split(_ axis: Axis, movesWindow: Bool) -> [WindowID] {
    guard let source = focus, let target = splitCell(source, axis: axis) else {
      return []
    }
    focus = target
    guard movesWindow, let window = contents(of: source)?.active else {
      return []
    }
    update(source) { $0.remove(window) }
    update(target) { $0.append(window) }
    return [window]
  }

  fileprivate mutating func setRatios(_ workspace: String, _ ratios: [Double]) {
    guard let index = workspaceIndex(workspace),
      case .split(let axis, _, let children) = workspaces[index].layout,
      ratios.count == children.count, ratios.allSatisfy({ $0 > 0 }),
      abs(ratios.reduce(0, +) - 1) < 0.001
    else {
      return
    }
    collapse(workspace)
    workspaces[index].layout = .split(axis: axis, ratios: ratios, children: children)
  }

  /// The biggest share of a split that `fitCell` gives one part, so its neighbours stay usable.
  static let maxFitShare = 0.9

  fileprivate mutating func fitCell(_ ref: CellRef, width: Double, height: Double) {
    guard let index = workspaceIndex(ref.workspace), let frames = frames(of: workspaces[index]),
      let window = frames.cells[ref.cell]?.window, let path = frames.ancestors[ref.cell]
    else {
      return
    }
    let needs: [(Axis, Double)] = [
      (.horizontal, width - Double(window.width)), (.vertical, height - Double(window.height)),
    ]
    for (axis, extra) in needs where extra > 0 {
      guard let split = path.last(where: { $0.axis == axis })?.frame else {
        continue
      }
      let extent = Double(axis == .horizontal ? split.width : split.height)
      let gap = Double(settings.gap)
      let layout = workspaces[index].layout.adjustingRatios(around: ref.cell, axis: axis) { ratios, child in
        let available = extent - gap * Double(ratios.count - 1)
        // One extra point covers the rounding of split edges to whole points.
        let share = min((ratios[child] * available + extra + 1) / available, Self.maxFitShare)
        guard share > ratios[child] else {
          return ratios
        }
        return Self.ratios(ratios, giving: share, to: child)
      }
      if let layout {
        collapse(ref.workspace)
        workspaces[index].layout = layout
      }
    }
  }

  /// The smallest share of a split that a divider drag leaves for one part.
  static let minShare = 0.1

  fileprivate mutating func moveDivider(_ id: DividerID, to position: Double) {
    guard let index = workspaceIndex(id.workspace), let divider = visibleDividers(of: self)[id] else {
      return
    }
    let isHorizontal = divider.axis == .horizontal
    let start = Double(isHorizontal ? divider.split.minX : divider.split.minY)
    let extent = Double(isHorizontal ? divider.split.width : divider.split.height)
    let gap = Double(settings.gap)
    let layout = workspaces[index].layout.adjustingRatios(between: id.before, and: id.after) {
      ratios, child in
      let available = extent - gap * Double(ratios.count - 1)
      guard available > 0 else {
        return ratios
      }
      let own = ratios[child]
      // The parts before `child` scale too, so the divider sits at share + (1 - share) * before.
      let edge = (position - start - gap * Double(child) - gap / 2) / available
      let before = ratios[..<child].reduce(0, +) / (1 - own)
      // A part that is already under the minimum keeps its size.
      let otherScale = ratios.indices.filter { $0 != child }.map { min(Self.minShare / ratios[$0], 1) }.max()!
      let share = max(
        min((edge - before) / (1 - before), 1 - (1 - own) * otherScale), min(Self.minShare, own))
      return Self.ratios(ratios, giving: share, to: child)
    }
    if let layout {
      workspaces[index].layout = layout
    }
  }

  /// Gives `child` the share `share`. The other parts keep their proportions to each other.
  private static func ratios(_ ratios: [Double], giving share: Double, to child: Int) -> [Double] {
    let scale = (1 - share) / (1 - ratios[child])
    return ratios.indices.map { $0 == child ? share : ratios[$0] * scale }
  }

  fileprivate mutating func toggleTabs() {
    guard let ref = focus, let index = workspaceIndex(ref.workspace) else {
      return
    }
    if workspaces[index].tabbedCells.remove(ref.cell) == nil {
      workspaces[index].tabbedCells.insert(ref.cell)
    }
  }

  /// Focus moves to a neighbour of the removed cell, so the next command has a cell to act on.
  fileprivate mutating func removeCell() {
    if let ref = focus {
      removeEmptyCell(ref)
    }
  }

  /// Removes every empty cell of the workspaces in `names` that is not the last cell of its workspace.
  /// A workspace with a fixed layout keeps its empty cells.
  fileprivate mutating func removeEmptyCells(in names: Set<String>) {
    for workspace in workspaces where names.contains(workspace.name) && !workspace.isFixedLayout {
      for cell in workspace.layout.cellIDs {
        removeEmptyCell(CellRef(workspace: workspace.name, cell: cell))
      }
    }
  }

  /// Removes `ref` when it is empty and not the last cell of its workspace. Its neighbours take its
  /// space. When it had focus, focus goes to a neighbour.
  fileprivate mutating func removeEmptyCell(_ ref: CellRef) {
    guard let index = workspaceIndex(ref.workspace),
      contents(of: ref)?.windows.isEmpty == true,
      let layout = workspaces[index].layout.removingCell(ref.cell)
    else {
      return
    }
    let neighbour = frames(of: workspaces[index]).flatMap { frames in
      [Direction.left, .up, .right, .down].lazy.compactMap { frames.neighbour(of: ref.cell, toward: $0) }
        .first
    }
    collapse(ref.workspace)
    workspaces[index].layout = layout
    workspaces[index].cells[ref.cell] = nil
    workspaces[index].tabbedCells.remove(ref.cell)
    workspaces[index].slots[ref.cell] = nil
    if workspaces[index].lastFocus == ref.cell {
      workspaces[index].lastFocus = nil
    }
    if focus == ref {
      focus = CellRef(workspace: ref.workspace, cell: neighbour ?? layout.cellIDs[0])
    }
  }

  /// Removes the cells that held windows in `previous` and hold none now, so the grid has no empty
  /// slots. A cell that was already empty (a new split) stays.
  fileprivate mutating func removeEmptiedCells(since previous: State) {
    for workspace in previous.workspaces where !workspace.isFixedLayout {
      for (cell, contents) in workspace.cells.sorted(by: { $0.key < $1.key }) where !contents.windows.isEmpty
      {
        removeEmptyCell(CellRef(workspace: workspace.name, cell: cell))
      }
    }
  }

  fileprivate mutating func toggleExpand(_ mode: ExpandMode) -> [WindowID] {
    guard let ref = focus, let index = workspaceIndex(ref.workspace) else {
      return []
    }
    let expansion = Expansion(cell: ref.cell, mode: mode)
    if workspaces[index].expansion == expansion {
      workspaces[index].expansion = nil
      return []
    }
    guard frames(of: workspaces[index])?.expanded(ref.cell, mode: mode) != nil else {
      return []
    }
    workspaces[index].expansion = expansion
    return contents(of: ref)?.active.map { [$0] } ?? []
  }

  /// Raises the active window of every cell of the workspace, the entry cell last.
  /// In spaces mode only macOS shows a Space, so this does nothing there.
  fileprivate mutating func activateWorkspace(_ name: String) -> [WindowID] {
    guard !hidesWithSpaces, let name = resolveWorkspace(name), let index = workspaceIndex(name),
      displays[workspaces[index].display] != nil,
      let entry = entryCell(of: name)
    else {
      return []
    }
    activeWorkspaces[workspaces[index].display] = name
    focus = entry
    let others = workspaces[index].cells.keys.sorted().filter { $0 != entry.cell }
    return (others + [entry.cell]).compactMap { workspaces[index].cells[$0]?.active }
  }

  /// The tab that takes the place of the sent window comes to the front.
  fileprivate mutating func moveToWorkspace(_ name: String) -> [WindowID] {
    guard let name = resolveWorkspace(name), let window = focus.flatMap(contents)?.active,
      let source = move(window, toWorkspace: name)
    else {
      return []
    }
    return contents(of: source)?.active.map { [$0] } ?? []
  }

  /// Moves `window` to the entry cell of the workspace `name`, also when that workspace is hidden.
  ///
  /// - Returns: The cell the window left, or `nil` when nothing moved.
  @discardableResult
  private mutating func move(_ window: WindowID, toWorkspace name: String) -> CellRef? {
    guard let source = cell(of: window), source.workspace != name, let target = entryCell(of: name) else {
      return nil
    }
    collapse(source.workspace)
    update(source) { $0.remove(window) }
    update(target) { $0.append(window) }
    return source
  }

  /// Applies what macOS shows. A display whose shown workspace changes moves focus to the entry
  /// cell of the new workspace when focus was on that display or on no visible workspace.
  fileprivate mutating func observeSpaces(shown: [DisplayID: String], moves: [WindowID: String]) {
    for (window, name) in moves.sorted(by: { $0.key < $1.key }) {
      move(window, toWorkspace: name)
    }
    let focusDisplay = focus.flatMap { ref in workspaceIndex(ref.workspace).map { workspaces[$0].display } }
    for (display, name) in shown.sorted(by: { $0.key < $1.key }) {
      guard displays[display] != nil, let index = workspaceIndex(name), workspaces[index].display == display,
        activeWorkspaces[display] != name
      else {
        continue
      }
      activeWorkspaces[display] = name
      if focusDisplay == display {
        focus = entryCell(of: name)
      }
    }
    if focus.map({ !isActive($0.workspace) || contents(of: $0) == nil }) ?? true {
      let active = activeWorkspaces
      focus = orderedDisplays.compactMap { active[$0.id] }.compactMap(entryCell).first
    }
  }

  fileprivate mutating func moveToDisplay(_ offset: Int) -> [WindowID] {
    let ordered = orderedDisplays
    guard ordered.count > 1, let source = focus, let window = contents(of: source)?.active,
      let display = workspaceIndex(source.workspace).map({ workspaces[$0].display }),
      let position = ordered.firstIndex(where: { $0.id == display })
    else {
      return []
    }
    let count = ordered.count
    let targetDisplay = ordered[((position + offset) % count + count) % count].id
    guard let name = activeWorkspaces[targetDisplay], let target = entryCell(of: name) else {
      return []
    }
    return assign(window, to: target)
  }

  /// Workspaces follow their home display, else the primary display.
  fileprivate mutating func displaysChanged(_ connected: [Display], added: [Workspace]) {
    guard let primary = connected.first else {
      return
    }
    displays = Dictionary(uniqueKeysWithValues: connected.map { ($0.id, $0) })
    let known = Set(workspaces.map(\.name))
    workspaces += added.filter { !known.contains($0.name) }
    for index in workspaces.indices {
      let home = workspaces[index].home
      workspaces[index].display = displays[home] == nil ? primary.id : home
    }
    chooseActiveWorkspaces(primary: primary.id)
    if let shown = scratchpadDisplay, displays[shown] == nil {
      scratchpadDisplay = nil
    }
  }

  /// See `Event.focusWindow`. A cell window of a hidden workspace raises the other windows of that
  /// workspace too, so the workspace shows whole.
  fileprivate mutating func focusAnyWindow(_ window: WindowID) -> [WindowID] {
    if scratchpad.contains(window) {
      showScratchpad()
      scratchpad.removeAll { $0 == window }
      scratchpad.append(window)
      focusedWindow = window
      return scratchpad
    }
    guard let ref = cell(of: window) else {
      if floating.contains(window) {
        focusedWindow = window
        return [window]
      }
      return []
    }
    let wasActive = isActive(ref.workspace)
    let others = wasActive ? [] : activateWorkspace(ref.workspace).filter { cell(of: $0) != ref }
    focusWindow(window)
    return others + [window]
  }

  /// See `Event.toggleScratchpad`. Raises the scratchpad windows, the top one last.
  fileprivate mutating func toggleScratchpad() -> [WindowID] {
    guard let top = scratchpad.last else {
      return []
    }
    if scratchpadDisplay != nil, let focused = focusedWindow, scratchpad.contains(focused) {
      scratchpadDisplay = nil
      focusedWindow = nil
      return []
    }
    showScratchpad()
    focusedWindow = top
    return scratchpad
  }

  /// See `Event.moveToScratchpad`. The window leaves its cell or the floating set, and the
  /// scratchpad hides. The tab that takes its place comes to the front.
  fileprivate mutating func moveToScratchpad() -> [WindowID] {
    if let window = focusedWindow, scratchpad.contains(window) {
      guard let target = focus, isActive(target.workspace) else {
        return []
      }
      removeFromScratchpad(window)
      collapse(target.workspace)
      update(target) { $0.append(window) }
      focusedWindow = window
      return [window]
    }
    if let window = focusedWindow, floating.contains(window) {
      floating.remove(window)
      scratchpad.append(window)
      scratchpadHome = scratchpadParkingDisplay
      scratchpadDisplay = nil
      focusedWindow = nil
      return []
    }
    guard
      let window = focusedWindow.flatMap({ cell(of: $0) == nil ? nil : $0 })
        ?? focus.flatMap(contents)?.active,
      let source = cell(of: window)
    else {
      return []
    }
    collapse(source.workspace)
    update(source) { $0.remove(window) }
    scratchpad.append(window)
    scratchpadHome = scratchpadParkingDisplay
    scratchpadDisplay = nil
    focusedWindow = nil
    return contents(of: source)?.active.map { [$0] } ?? []
  }

  /// Shows the scratchpad on the focused display.
  private mutating func showScratchpad() {
    scratchpadDisplay = focusedDisplay
    scratchpadHome = scratchpadDisplay ?? scratchpadHome
  }

  /// Takes `window` out of the scratchpad. An empty scratchpad hides.
  private mutating func removeFromScratchpad(_ window: WindowID) {
    scratchpad.removeAll { $0 == window }
    if scratchpad.isEmpty {
      scratchpadDisplay = nil
    }
  }

  /// The focused window floats: it leaves its cell and keeps its frame. A floating focused window
  /// becomes the last tab of the focused cell.
  fileprivate mutating func toggleFloat() -> [WindowID] {
    if let window = focusedWindow, floating.contains(window) {
      guard let target = focus, isActive(target.workspace) else {
        return []
      }
      floating.remove(window)
      collapse(target.workspace)
      update(target) { $0.append(window) }
      return [window]
    }
    guard
      let window = focusedWindow.flatMap({ cell(of: $0) == nil ? nil : $0 })
        ?? focus.flatMap(contents)?.active,
      let source = cell(of: window)
    else {
      return []
    }
    collapse(source.workspace)
    update(source) { $0.remove(window) }
    floating.insert(window)
    focusedWindow = window
    return []
  }

  /// Gridlock never drops a window: each one lands in a cell of the new workspaces.
  fileprivate mutating func reconfigure(
    _ settings: FrameSettings, workspaces fresh: [Workspace], rules: [Rule], placements: [WindowID: CellRef]
  ) {
    guard let first = fresh.first, !first.layout.cellIDs.isEmpty else {
      return
    }
    let old = workspaces
    let oldCenters = Dictionary(
      uniqueKeysWithValues: old.flatMap { workspace in
        workspace.layout.cellIDs.compactMap { id in
          let ref = CellRef(workspace: workspace.name, cell: id)
          return relativeCenter(of: ref).map { (ref, $0) }
        }
      })
    let previousFocus = focus
    self.settings = settings
    self.rules = rules
    workspaces = fresh
    for workspace in old {
      let sameName = workspaceIndex(workspace.name)
      let index = sameName ?? workspaces.firstIndex { $0.display == workspace.display } ?? 0
      let layout = workspaces[index].layout
      if sameName != nil {
        workspaces[index].lastFocus = workspace.lastFocus.flatMap { layout.name(of: $0) == nil ? nil : $0 }
        workspaces[index].expansion = workspace.expansion.flatMap {
          layout.name(of: $0.cell) == nil ? nil : $0
        }
      }
      for id in workspace.layout.cellIDs {
        guard let contents = workspace.cells[id], !contents.windows.isEmpty else {
          continue
        }
        let name = workspaces[index].name
        let kept = sameName != nil && layout.name(of: id) != nil ? CellRef(workspace: name, cell: id) : nil
        let closest = oldCenters[CellRef(workspace: workspace.name, cell: id)].flatMap {
          closestCell(in: name, to: $0)
        }
        update(kept ?? closest ?? CellRef(workspace: name, cell: layout.cellIDs[0])) { $0.merge(contents) }
      }
    }
    for (window, target) in placements.sorted(by: { $0.key < $1.key }) {
      guard let source = cell(of: window), source != target, existing(target) != nil else {
        continue
      }
      update(source) { $0.remove(window) }
      update(target) { $0.append(window) }
    }
    chooseActiveWorkspaces(primary: orderedDisplays.first?.id)
    if let previousFocus, isActive(previousFocus.workspace) {
      focus = existing(previousFocus) ?? entryCell(of: previousFocus.workspace)
    }
  }

  /// Windows keep their tab order within each old cell. Gridlock never drops a window.
  fileprivate mutating func applyLayout(
    _ name: String, layout: Layout, slots: [CellID: [String]], placements: [WindowID: CellID]
  ) -> [WindowID] {
    guard let index = workspaceIndex(name), let first = layout.cellIDs.first else {
      return []
    }
    let old = workspaces[index]
    let oldCenters = old.layout.cellIDs.reduce(into: [CellID: CGPoint]()) { centers, id in
      centers[id] = relativeCenter(of: CellRef(workspace: name, cell: id))
    }
    var fresh = Workspace(
      name: name, display: old.home, layout: layout, slots: slots,
      isFixedLayout: old.isFixedLayout)
    fresh.display = old.display
    workspaces[index] = fresh
    for id in old.layout.cellIDs {
      for window in old.cells[id]?.windows ?? [] {
        let placed = placements[window].flatMap { layout.name(of: $0) == nil ? nil : $0 }
        let closest = oldCenters[id].flatMap { closestCell(in: name, to: $0)?.cell }
        update(CellRef(workspace: name, cell: placed ?? closest ?? first)) { $0.append(window) }
      }
    }
    guard isActive(name) else {
      if focus?.workspace == name {
        focus = nil
      }
      return []
    }
    focus = CellRef(workspace: name, cell: first)
    return layout.cellIDs.compactMap { workspaces[index].cells[$0]?.active }
  }

  // MARK: Helpers

  /// Keeps each display's active workspace when it is still there. Otherwise a display shows a
  /// workspace whose home it is, else its first workspace. Focus moves to `primary` when its
  /// workspace is no longer visible.
  private mutating func chooseActiveWorkspaces(primary: DisplayID?) {
    let previous = activeWorkspaces
    activeWorkspaces = [:]
    for display in displays.keys {
      let candidates = workspaces.filter { $0.display == display }
      let kept = previous[display].flatMap { name in candidates.first { $0.name == name } }
      let chosen = kept ?? candidates.first { $0.home == display } ?? candidates.first
      activeWorkspaces[display] = chosen?.name
    }
    if focus.map({ !isActive($0.workspace) || contents(of: $0) == nil }) ?? true {
      focus = primary.flatMap { activeWorkspaces[$0] }.flatMap(entryCell)
    }
  }

  /// The neighbour of the focused cell in the same workspace. The headers use it for key hints.
  public func neighbour(_ direction: Direction) -> CellRef? {
    guard let ref = focus, let index = workspaceIndex(ref.workspace),
      let id = frames(of: workspaces[index])?.neighbour(of: ref.cell, toward: direction)
    else {
      return nil
    }
    return CellRef(workspace: ref.workspace, cell: id)
  }

  /// The cell for a new window with no hint and no rule: `focused` when it is empty, has tabs on, or
  /// is in a fixed layout, else a new half of `focused`, split along its longer side.
  private mutating func cellForNewWindow(_ focused: CellRef) -> CellRef {
    guard let index = workspaceIndex(focused.workspace), let contents = contents(of: focused),
      !contents.windows.isEmpty, !workspaces[index].isFixedLayout,
      !workspaces[index].tabbedCells.contains(focused.cell),
      let frame = frames(of: workspaces[index])?.cells[focused.cell]?.cell
    else {
      return focused
    }
    return splitCell(focused, axis: frame.width >= frame.height ? .horizontal : .vertical) ?? focused
  }

  /// Splits `source` in two equal halves. `source` keeps its ID, contents, and tab setting.
  ///
  /// - Returns: The new, empty half.
  private mutating func splitCell(_ source: CellRef, axis: Axis) -> CellRef? {
    guard let index = workspaceIndex(source.workspace) else {
      return nil
    }
    collapse(source.workspace)
    let layout = workspaces[index].layout
    let existing = Set(layout.cellIDs)
    let newID = (2...).lazy.map { "\(source.cell)-\($0)" }.first { !existing.contains($0) }!
    let name = layout.name(of: source.cell) ?? source.cell
    workspaces[index].layout = layout.replacingCell(
      source.cell,
      with: .split(
        axis: axis, ratios: [0.5, 0.5],
        children: [.cell(id: source.cell, name: name), .cell(id: newID, name: newID)]))
    workspaces[index].cells[newID] = CellContents()
    return CellRef(workspace: source.workspace, cell: newID)
  }

  /// Returns `ref` when that cell exists.
  /// The cell that a rule, else a blueprint slot, gives to the app of `info`. With a `scope`, only
  /// that workspace.
  public func homeCell(for info: WindowInfo, scope: String?) -> CellRef? {
    matchRule(rules, bundleID: info.bundleID, title: info.title).flatMap { ruleCell($0, scope: scope) }
      ?? slotCell(for: info.bundleID, scope: scope)
  }

  private func existing(_ ref: CellRef) -> CellRef? {
    contents(of: ref) == nil ? nil : ref
  }

  /// The first cell whose blueprint slot lists `bundleID`: the focused workspace first, then the
  /// others in order, each in layout order. With a `scope`, only that workspace.
  private func slotCell(for bundleID: String, scope: String?) -> CellRef? {
    let names = scope.map { [$0] } ?? (focus.map { [$0.workspace] } ?? []) + workspaces.map(\.name)
    for name in names {
      guard let index = workspaceIndex(name) else {
        continue
      }
      let workspace = workspaces[index]
      if let cell = workspace.layout.cellIDs.first(where: { workspace.slots[$0]?.contains(bundleID) == true })
      {
        return CellRef(workspace: name, cell: cell)
      }
    }
    return nil
  }

  /// Resolves a rule target to a cell. Without a workspace, the focused workspace is tried first.
  /// With a `scope`, only that workspace, and the rule's workspace is ignored.
  private func ruleCell(_ target: RuleTarget, scope: String?) -> CellRef? {
    guard case .cell(let workspace, let cell) = target else {
      return nil
    }
    if let scope {
      return existing(CellRef(workspace: scope, cell: cell))
    }
    if let workspace {
      return existing(CellRef(workspace: workspace, cell: cell))
    }
    let names = (focus.map { [$0.workspace] } ?? []) + workspaces.map(\.name)
    return names.lazy.map { CellRef(workspace: $0, cell: cell) }.first { contents(of: $0) != nil }
  }

  fileprivate mutating func update(_ ref: CellRef, _ change: (inout CellContents) -> Void) {
    guard let index = workspaceIndex(ref.workspace), workspaces[index].cells[ref.cell] != nil else {
      return
    }
    change(&workspaces[index].cells[ref.cell]!)
  }

  private mutating func collapse(_ workspace: String) {
    if let index = workspaceIndex(workspace) {
      workspaces[index].expansion = nil
    }
  }
}

// MARK: - Scene and diff

/// Where the screen shows a window.
enum WindowPlacement: Equatable {
  case visible(CGRect)
  /// On a hidden workspace, at a parking frame. `restore` is the cell frame.
  case parked(CGRect, restore: CGRect)
  /// On a hidden workspace of a display with no safe parking corner.
  case minimized(restore: CGRect)
  /// On a hidden workspace in spaces mode. macOS hides the window with its Space, so no effect
  /// applies. A change back to `visible` writes the cell frame again.
  case away

  var isMinimized: Bool {
    if case .minimized = self {
      return true
    }
    return false
  }
}

/// What the screen shows: window placements and visible headers.
struct Scene: Equatable {
  var windows: [WindowID: WindowPlacement] = [:]
  var headers: [CellRef: CGRect] = [:]
}

/// One cell of an active workspace as the screen shows it.
private struct RenderedCell {
  let ref: CellRef
  let contents: CellContents
  /// The expanded geometry for an expanded cell, else the layout geometry.
  let geometry: CellGeometry
  /// `true` when an expanded cell covers this cell. Its header hides.
  let isCovered: Bool
}

/// The cells of the active workspace of each connected display. Hidden workspaces are left out
/// (parking comes in M5).
private func renderedCells(of state: State) -> [RenderedCell] {
  state.activeWorkspaces.values.flatMap { name -> [RenderedCell] in
    guard let index = state.workspaceIndex(name), let frames = state.frames(of: state.workspaces[index])
    else {
      return []
    }
    let workspace = state.workspaces[index]
    let expanded = workspace.expansion.flatMap { expansion in
      frames.expanded(expansion.cell, mode: expansion.mode).map { (expansion.cell, $0) }
    }
    let covered = expanded.map { frames.covered(by: $0.1.cell, except: $0.0) } ?? []
    return workspace.cells.compactMap { id, contents in
      frames.cells[id].map { normal in
        RenderedCell(
          ref: CellRef(workspace: name, cell: id), contents: contents,
          geometry: expanded?.0 == id ? expanded!.1 : normal, isCovered: covered.contains(id))
      }
    }
  }
}

/// Renders the active workspaces, then parks the windows of hidden workspaces. Covered cells keep
/// their window frames, but their headers hide.
func scene(of state: State) -> Scene {
  var scene = renderedCells(of: state).reduce(into: Scene()) { scene, cell in
    if !cell.isCovered {
      scene.headers[cell.ref] = cell.geometry.header
    }
    for window in cell.contents.windows {
      scene.windows[window] = .visible(cell.geometry.window)
    }
  }
  for workspace in state.workspaces where !state.isActive(workspace.name) {
    if state.hidesWithSpaces {
      for window in workspace.cells.values.flatMap(\.windows) {
        scene.windows[window] = .away
      }
      continue
    }
    guard let display = state.displays[workspace.display], let frames = state.frames(of: workspace) else {
      continue
    }
    let corner = parkingCorner(of: display, among: state.displays.values)
    for (id, contents) in workspace.cells {
      guard let restore = frames.cells[id]?.window else {
        continue
      }
      for window in contents.windows {
        scene.windows[window] = hiddenPlacement(restore: restore, display: display, corner: corner)
      }
    }
  }
  if let id = state.scratchpadParkingDisplay, let display = state.displays[id] {
    let frame = scratchpadFrame(on: display.frame)
    let corner = parkingCorner(of: display, among: state.displays.values)
    for window in state.scratchpad {
      scene.windows[window] =
        state.scratchpadDisplay == id
        ? .visible(frame) : hiddenPlacement(restore: frame, display: display, corner: corner)
    }
  }
  return scene
}

/// A hidden window parks at `corner` of `display`, or minimizes when the display has no corner.
private func hiddenPlacement(restore: CGRect, display: Display, corner: ParkingCorner?) -> WindowPlacement {
  corner.map {
    .parked(parkedFrame(size: restore.size, display: display.frame, corner: $0), restore: restore)
  } ?? .minimized(restore: restore)
}

/// The frame of a shown scratchpad window: centred, 60 % of the display width and 70 % of its height.
public func scratchpadFrame(on display: CGRect) -> CGRect {
  let size = CGSize(width: (display.width * 0.6).rounded(), height: (display.height * 0.7).rounded())
  return CGRect(
    x: (display.midX - size.width / 2).rounded(), y: (display.midY - size.height / 2).rounded(),
    width: size.width, height: size.height)
}

/// The cells a user can see and drop onto, with the geometry the screen shows. An expanded cell
/// has its expanded geometry. Covered cells are left out.
public func visibleCells(of state: State) -> [CellRef: CellGeometry] {
  renderedCells(of: state).reduce(into: [:]) { cells, cell in
    if !cell.isCovered {
      cells[cell.ref] = cell.geometry
    }
  }
}

/// The dividers a user can drag: those of the active workspaces with no expanded cell.
public func visibleDividers(of state: State) -> [DividerID: CellDivider] {
  state.workspaces.reduce(into: [:]) { dividers, workspace in
    guard state.isActive(workspace.name), workspace.expansion == nil else {
      return
    }
    for divider in state.frames(of: workspace)?.dividers ?? [] {
      let id = DividerID(workspace: workspace.name, before: divider.before, after: divider.after)
      dividers[id] = divider
    }
  }
}

/// Returns window effects, then header hides, then header shows. Sorted for stable output.
/// An unminimize comes right before the frame write of the same window.
func diff(_ old: Scene, _ new: Scene) -> [Effect] {
  let frames = new.windows.keys.sorted().flatMap { window -> [Effect] in
    let before = old.windows[window]
    let after = new.windows[window]!
    let wasMinimized = before?.isMinimized ?? false
    guard before != after, !(wasMinimized && after.isMinimized), after != .away else {
      return []
    }
    return (wasMinimized ? [.unminimize(window)] : []) + [placementEffect(window, after)].compactMap { $0 }
  }
  let hides = old.headers.keys.sorted().compactMap { ref in
    new.headers[ref] == nil ? Effect.hideHeader(ref) : nil
  }
  let shows = new.headers.keys.sorted().compactMap { ref in
    old.headers[ref] == new.headers[ref] ? nil : Effect.showHeader(ref, new.headers[ref]!)
  }
  return frames + hides + shows
}

private func placementEffect(_ window: WindowID, _ placement: WindowPlacement) -> Effect? {
  switch placement {
  case .visible(let frame): .setFrame(window, frame)
  case .parked(let frame, let restore): .park(window, frame, restore: restore)
  case .minimized(let restore): .minimize(window, restore: restore)
  case .away: nil
  }
}

/// The frame of each window of a visible workspace, as the screen shows it. The engine uses it to
/// write a window to its cell again, also when no diff names the window.
public func visibleFrames(of state: State) -> [WindowID: CGRect] {
  scene(of: state).windows.compactMapValues { placement in
    if case .visible(let frame) = placement {
      return frame
    }
    return nil
  }
}

extension Event {
  /// Whether a cell that loses its last window to this event goes away. A floated window comes back
  /// to its cell, and a split, a reload, or a display change does not take windows away.
  fileprivate var removesEmptiedCells: Bool {
    switch self {
    case .toggleFloat, .split, .reconfigure, .displaysChanged, .removeCell, .setRatios, .setFixedLayout,
      .fitCell, .moveDivider,
      .removeEmptyCells, .pruneEmptyCells, .applyLayout, .spacesObserved, .toggleScratchpad,
      .moveToScratchpad:
      false
    default:
      true
    }
  }
}
