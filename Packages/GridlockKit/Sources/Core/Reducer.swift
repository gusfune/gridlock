// AI-generated (Claude, Gridlock M1 Core): the pure reducer `(State, Event) -> (State, [Effect])`.
//
// The reducer changes the state, renders the visible scene before and after, and emits the
// difference as effects. Raises come last, so a window is in place before it comes to the front.
import CoreGraphics

/// An OS event or a user command.
public enum Event: Sendable, Hashable {
  /// A window was first seen. `restoreHint` is a manual assignment restored from `state.json`.
  case windowAppeared(WindowInfo, restoreHint: CellRef? = nil)
  case windowGone(WindowID)
  /// The OS focused a window. A managed window becomes the active tab and its cell gets focus.
  case windowFocused(WindowID)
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
  /// Split the focused cell. The active tab moves into the new cell.
  case split(Axis)
  /// Expand or zoom the focused cell. The same command again toggles back.
  case expand(ExpandMode)
}

/// A side effect for the engine to apply through AX and the overlay.
public enum Effect: Sendable, Equatable {
  case setFrame(WindowID, CGRect)
  case raise(WindowID)
  case showHeader(CellRef, CGRect)
  case hideHeader(CellRef)
}

/// Applies `event` to `state`.
///
/// Assignment precedence: restore hint, then rule, then the focused cell. Rules apply only when a
/// window is first seen, so a known window never moves back to its rule cell. Commands other than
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
  case .windowAppeared(let info, let restoreHint):
    raises = next.place(info, restoreHint: restoreHint)
  case .windowGone(let window):
    raises = next.removeWindow(window)
  case .windowFocused(let window):
    next.focusWindow(window)
  case .windowReplaced(let old, let new):
    if let ref = next.cell(of: old), next.cell(of: new) == nil {
      next.update(ref) { $0.replace(old, with: new) }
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
  case .split(let axis):
    raises = next.split(axis)
  case .expand(let mode):
    raises = next.toggleExpand(mode)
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
  fileprivate mutating func place(_ info: WindowInfo, restoreHint: CellRef?) -> [WindowID] {
    guard info.isManageable, cell(of: info.id) == nil else {
      return []
    }
    let rule = matchRule(rules, bundleID: info.bundleID, title: info.title)
    let hinted = restoreHint.flatMap(existing)
    if hinted == nil, rule == .float {
      return []
    }
    guard let target = hinted ?? rule.flatMap(ruleCell) ?? focus else {
      return []
    }
    update(target) { $0.append(info.id) }
    if focus == nil {
      focus = target
    }
    return isActive(target.workspace) ? [info.id] : []
  }

  fileprivate mutating func removeWindow(_ window: WindowID) -> [WindowID] {
    guard let ref = cell(of: window), let before = contents(of: ref) else {
      return []
    }
    update(ref) { $0.remove(window) }
    guard before.active == window, isActive(ref.workspace), let active = contents(of: ref)?.active else {
      return []
    }
    return [active]
  }

  /// The OS already raised the window, so this returns no raises.
  fileprivate mutating func focusWindow(_ window: WindowID) {
    guard let ref = cell(of: window) else {
      return
    }
    update(ref) { $0.activate(window) }
    if isActive(ref.workspace) {
      focus = ref
    }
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

  /// Both cells must be on active workspaces, so a drop never moves a window to a hidden workspace.
  fileprivate mutating func assign(_ window: WindowID, to target: CellRef) -> [WindowID] {
    guard let source = cell(of: window), source != target, existing(target) != nil,
      isActive(source.workspace), isActive(target.workspace)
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

  fileprivate mutating func split(_ axis: Axis) -> [WindowID] {
    guard let source = focus, let index = workspaceIndex(source.workspace) else {
      return []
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

    let target = CellRef(workspace: source.workspace, cell: newID)
    focus = target
    guard let window = contents(of: source)?.active else {
      return []
    }
    update(source) { $0.remove(window) }
    update(target) { $0.append(window) }
    return [window]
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

  // MARK: Helpers

  /// The neighbour of the focused cell in the same workspace.
  private func neighbour(_ direction: Direction) -> CellRef? {
    guard let ref = focus, let index = workspaceIndex(ref.workspace),
      let id = frames(of: workspaces[index])?.neighbour(of: ref.cell, toward: direction)
    else {
      return nil
    }
    return CellRef(workspace: ref.workspace, cell: id)
  }

  /// Returns `ref` when that cell exists.
  private func existing(_ ref: CellRef) -> CellRef? {
    contents(of: ref) == nil ? nil : ref
  }

  /// Resolves a rule target to a cell. Without a workspace, the focused workspace is tried first.
  private func ruleCell(_ target: RuleTarget) -> CellRef? {
    guard case .cell(let workspace, let cell) = target else {
      return nil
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

/// What the screen shows for the active workspaces: window frames and visible headers.
struct Scene: Equatable {
  var windows: [WindowID: CGRect] = [:]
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

/// Renders the active workspaces. Covered cells keep their window frames, but their headers hide.
func scene(of state: State) -> Scene {
  renderedCells(of: state).reduce(into: Scene()) { scene, cell in
    if !cell.isCovered {
      scene.headers[cell.ref] = cell.geometry.header
    }
    for window in cell.contents.windows {
      scene.windows[window] = cell.geometry.window
    }
  }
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

/// Returns frame writes, then header hides, then header shows. Sorted for stable output.
func diff(_ old: Scene, _ new: Scene) -> [Effect] {
  let frames = new.windows.keys.sorted().compactMap { window in
    old.windows[window] == new.windows[window] ? nil : Effect.setFrame(window, new.windows[window]!)
  }
  let hides = old.headers.keys.sorted().compactMap { ref in
    new.headers[ref] == nil ? Effect.hideHeader(ref) : nil
  }
  let shows = new.headers.keys.sorted().compactMap { ref in
    old.headers[ref] == new.headers[ref] ? nil : Effect.showHeader(ref, new.headers[ref]!)
  }
  return frames + hides + shows
}
