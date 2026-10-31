// AI-generated (Claude, Gridlock M6): workspaces from the config, with saved layout edits applied.
import GridlockCore

/// A layout edit (split, cell removal, tabs toggle) saved in `state.json`, with the base layout it
/// started from.
public struct StoredLayout: Codable, Sendable, Equatable {
  /// The TOML base layout as DSL (`Layout.dsl`), when the edit was made.
  public let base: String
  /// The edited layout as DSL.
  public let layout: String
  /// The cells with tabs on, sorted. `nil` in files from before tab toggles.
  public let tabs: [CellID]?
  /// The blueprint slots by cell. `nil` without slots and in files from before blueprints.
  public let slots: [CellID: [String]]?
  /// `true` for a fixed layout. `nil` when off and in files from before fixed layouts.
  public let fixed: Bool?

  public init(
    base: String, layout: String, tabs: [CellID]? = nil, slots: [CellID: [String]]? = nil, fixed: Bool? = nil
  ) {
    self.base = base
    self.layout = layout
    self.tabs = tabs
    self.slots = slots
    self.fixed = fixed
  }
}

/// The workspaces for a config, with the result of each saved layout edit.
public struct WorkspacePlan: Sendable, Equatable {
  public let workspaces: [Workspace]
  /// Workspaces whose saved edit was dropped, because their base layout changed in the TOML.
  public let droppedOverrides: [String]
  /// Workspaces whose saved edit was used or dropped. The archive of gated edits removes these names.
  public let consumedOverrides: Set<String>

  public init(workspaces: [Workspace], droppedOverrides: [String], consumedOverrides: Set<String> = []) {
    self.workspaces = workspaces
    self.droppedOverrides = droppedOverrides
    self.consumedOverrides = consumedOverrides
  }
}

/// Builds the workspaces of `config` for the connected `displays`.
///
/// With `[[workspace]]` tables, each one goes to its display, or to the main display when that one
/// is not connected. Without them, each display gets `workspacesPerDisplay` workspaces, numbered
/// from 1 across the displays in the given order. With `spaceCounts` (spaces mode), a display gets
/// one generated workspace per macOS Space instead (`generatedNames`). A saved edit replaces the base layout only when
/// its `base` still matches (PLAN.md "State ownership", precedence 2).
///
/// The Free edition plans one workspace on the main display: the first `[[workspace]]` table, or
/// workspace 1.
///
/// - Parameters:
///   - config: A valid config.
///   - displays: The connected displays, main display first. Names follow `setupOrder`.
///   - overrides: Saved layout edits by workspace name.
///   - edition: The product edition.
///   - spaceCounts: The number of user Spaces per display in spaces mode, else `nil`.
/// - Returns: The workspaces, and the names of workspaces whose edit was dropped or used.
public func planWorkspaces(
  _ config: Config, displays connected: [Display], overrides: [String: StoredLayout], edition: Edition,
  spaceCounts: [DisplayID: Int]? = nil
) -> WorkspacePlan {
  let displays = setupOrder(connected)
  guard let main = displays.first else {
    return WorkspacePlan(workspaces: [], droppedOverrides: [])
  }
  let bases: [(name: String, display: DisplayID, layout: Layout)]
  if edition == .free {
    let first = config.workspaces.first
    bases = [(first?.name ?? "1", main.id, first?.layout ?? config.layout)]
  } else if config.workspaces.isEmpty {
    bases = generatedNames(config, displays: displays, startingAt: 1, spaceCounts: spaceCounts).map {
      ($0.name, $0.display, config.layout)
    }
  } else {
    let ordered = displays.sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
    bases = config.workspaces.map { workspace in
      let display: Display
      switch workspace.display {
      case .main:
        display = main
      case .position(let position):
        display = ordered.indices.contains(position - 1) ? ordered[position - 1] : main
      }
      return (workspace.name, display.id, workspace.layout)
    }
  }
  return applying(overrides, to: bases)
}

/// Generated workspaces for displays seen for the first time, numbered from `first`, with their
/// saved edits. Returns none when the config has `[[workspace]]` tables, and none in the Free edition.
public func addedWorkspaces(
  _ config: Config, displays: [Display], startingAt first: Int, overrides: [String: StoredLayout] = [:],
  edition: Edition, spaceCounts: [DisplayID: Int]? = nil
) -> WorkspacePlan {
  guard config.workspaces.isEmpty, edition == .pro else {
    return WorkspacePlan(workspaces: [], droppedOverrides: [])
  }
  let bases = generatedNames(config, displays: displays, startingAt: first, spaceCounts: spaceCounts).map {
    ($0.name, $0.display, config.layout)
  }
  return applying(overrides, to: bases)
}

/// Splits saved edits into those of `names` (live) and the rest (archived).
public func partitionOverrides(_ overrides: [String: StoredLayout], keeping names: Set<String>)
  -> (live: [String: StoredLayout], archived: [String: StoredLayout])
{
  (overrides.filter { names.contains($0.key) }, overrides.filter { !names.contains($0.key) })
}

/// Builds the workspaces of `bases`. A saved edit replaces the base layout only when its `base` matches.
private func applying(
  _ overrides: [String: StoredLayout], to bases: [(name: String, display: DisplayID, layout: Layout)]
) -> WorkspacePlan {
  var dropped: [String] = []
  var consumed: Set<String> = []
  let workspaces = bases.map { base in
    var layout = base.layout
    var tabs: Set<CellID> = []
    var slots: [CellID: [String]] = [:]
    // The fixed setting outlives a dropped edit: it is about the workspace, not one layout.
    let isFixed = overrides[base.name]?.fixed ?? false
    if let override = overrides[base.name] {
      consumed.insert(base.name)
      if override.base == base.layout.dsl, let edited = try? parseLayout(override.layout) {
        layout = edited
        tabs = Set(override.tabs ?? [])
        slots = override.slots ?? [:]
      } else {
        dropped.append(base.name)
      }
    }
    return Workspace(
      name: base.name, display: base.display, layout: layout, tabbedCells: tabs, slots: slots,
      isFixedLayout: isFixed)
  }
  return WorkspacePlan(workspaces: workspaces, droppedOverrides: dropped, consumedOverrides: consumed)
}

/// The connected displays in setup order: the main display first, then the others by ID. Workspace
/// names follow this order, so in one setup each name stays on the same display.
public func setupOrder(_ displays: [Display]) -> [Display] {
  guard let main = displays.first else {
    return []
  }
  return [main] + displays.dropFirst().sorted { $0.id < $1.id }
}

/// The key of a display setup in `state.json`: the display IDs in `setupOrder`. Laptop only,
/// monitor only, and laptop with monitor are three setups, each with its own saved layouts.
public func setupKey(_ displays: [Display]) -> String {
  setupOrder(displays).map(\.id).joined(separator: "+")
}

/// Generated names, numbered from `first`. Each display gets a block of `stride` numbers, so the
/// names of one display stay the same when another display gains or loses a Space.
///
/// - Parameter spaceCounts: In spaces mode, the user Spaces per display. A display gets one workspace
///   per Space (at least one), and `stride` grows to the largest count.
private func generatedNames(
  _ config: Config, displays: [Display], startingAt first: Int, spaceCounts: [DisplayID: Int]?
) -> [(name: String, display: DisplayID)] {
  let count = { (display: Display) in
    spaceCounts.map { max($0[display.id] ?? 1, 1) } ?? config.workspacesPerDisplay
  }
  let stride = displays.map(count).reduce(config.workspacesPerDisplay, max)
  return displays.enumerated().flatMap { index, display in
    (0..<count(display)).map { offset in ("\(first + index * stride + offset)", display.id) }
  }
}

/// Carries a ratio change of a base layout's top split into the edits made on that base, so a new
/// ratio keeps the splits the user made. An edit whose top split has another axis or child count
/// stays as it is, and `planWorkspaces` drops it as usual.
public func rebasedOverrides(_ overrides: [String: StoredLayout], from old: Layout, to new: Layout)
  -> [String: StoredLayout]
{
  guard case .split(let axis, _, let oldChildren) = old, case .split(axis, let ratios, oldChildren) = new,
    old != new
  else {
    return overrides
  }
  return overrides.mapValues { stored in
    guard stored.base == old.dsl, let edited = try? parseLayout(stored.layout),
      case .split(axis, _, let children) = edited, children.count == ratios.count
    else {
      return stored
    }
    let layout = Layout.split(axis: axis, ratios: ratios, children: children)
    return StoredLayout(
      base: new.dsl, layout: layout.dsl, tabs: stored.tabs, slots: stored.slots, fixed: stored.fixed)
  }
}

/// The layout edits of `state`: every workspace whose layout differs from its base in `config`, or
/// that has a cell with tabs on, a blueprint slot, or a fixed layout.
public func layoutOverrides(of state: State, config: Config) -> [String: StoredLayout] {
  var overrides: [String: StoredLayout] = [:]
  for workspace in state.workspaces {
    let base = config.baseLayout(of: workspace.name).dsl
    let layout = workspace.layout.dsl
    if layout != base || !workspace.tabbedCells.isEmpty || !workspace.slots.isEmpty || workspace.isFixedLayout
    {
      let tabs = workspace.tabbedCells.isEmpty ? nil : workspace.tabbedCells.sorted()
      let slots = workspace.slots.isEmpty ? nil : workspace.slots
      overrides[workspace.name] = StoredLayout(
        base: base, layout: layout, tabs: tabs, slots: slots, fixed: workspace.isFixedLayout ? true : nil)
    }
  }
  return overrides
}
