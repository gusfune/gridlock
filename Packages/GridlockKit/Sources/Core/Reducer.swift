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
    guard let source = focus, let window = contents(of: source)?.active, let target = neighbour(direction)
    else {
      return []
    }
    collapse(source.workspace)
    update(source) { $0.remove(window) }
    update(target) { $0.append(window) }
    focus = target
    return [window]
  }

  fileprivate mutating func swap(_ direction: Direction) -> [WindowID] {
    guard let source = focus, let target = neighbour(direction), let index = workspaceIndex(source.workspace)
    else {
      return []
    }
    collapse(source.workspace)
    workspaces[index].cells.swapAt(source.cell, target.cell)
    focus = target
    return contents(of: target)?.active.map { [$0] } ?? []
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

extension Dictionary {
  /// Swaps the values of two existing keys.
  fileprivate mutating func swapAt(_ first: Key, _ second: Key) {
    let value = self[first]
    self[first] = self[second]
    self[second] = value
  }
}

// MARK: - Scene and diff

/// What the screen shows for the active workspaces: window frames and visible headers.
struct Scene: Equatable {
  var windows: [WindowID: CGRect] = [:]
  var headers: [CellRef: CGRect] = [:]
}

/// Renders the active workspace of each connected display.
///
/// An expanded cell gets its expanded frame. Covered cells keep their window frames, but their
/// headers hide. Windows on hidden workspaces are not in the scene (parking comes in M5).
func scene(of state: State) -> Scene {
  var scene = Scene()
  for name in state.activeWorkspaces.values {
    guard let index = state.workspaceIndex(name), let frames = state.frames(of: state.workspaces[index])
    else {
      continue
    }
    let workspace = state.workspaces[index]
    let expanded = workspace.expansion.flatMap { expansion in
      frames.expanded(expansion.cell, mode: expansion.mode).map { (expansion.cell, $0) }
    }
    let covered = expanded.map { frames.covered(by: $0.1.cell, except: $0.0) } ?? []

    for (id, contents) in workspace.cells {
      guard let normal = frames.cells[id] else {
        continue
      }
      let geometry = expanded?.0 == id ? expanded!.1 : normal
      if !covered.contains(id) {
        scene.headers[CellRef(workspace: name, cell: id)] = geometry.header
      }
      for window in contents.windows {
        scene.windows[window] = geometry.window
      }
    }
  }
  return scene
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
