// AI-generated (Claude, Gridlock M6): workspaces from the config, with saved layout edits applied.
import GridlockCore

/// A layout edit (split) saved in `state.json`, with the base layout it started from.
public struct StoredLayout: Codable, Sendable, Equatable {
  /// The TOML base layout as DSL (`Layout.dsl`), when the edit was made.
  public let base: String
  /// The edited layout as DSL.
  public let layout: String

  public init(base: String, layout: String) {
    self.base = base
    self.layout = layout
  }
}

/// The workspaces for a config, with the result of each saved layout edit.
public struct WorkspacePlan: Sendable, Equatable {
  public let workspaces: [Workspace]
  /// Workspaces whose saved edit was dropped, because their base layout changed in the TOML.
  public let droppedOverrides: [String]
}

/// Builds the workspaces of `config` for the connected `displays`.
///
/// With `[[workspace]]` tables, each one goes to its display, or to the main display when that one
/// is not connected. Without them, each display gets `workspacesPerDisplay` workspaces, numbered
/// from 1 across the displays in the given order. A saved edit replaces the base layout only when
/// its `base` still matches (PLAN.md "State ownership", precedence 2).
///
/// - Parameters:
///   - config: A valid config.
///   - displays: The connected displays, main display first.
///   - overrides: Saved layout edits by workspace name.
/// - Returns: The workspaces, and the names of workspaces whose edit was dropped.
public func planWorkspaces(_ config: Config, displays: [Display], overrides: [String: StoredLayout])
  -> WorkspacePlan
{
  guard let main = displays.first else {
    return WorkspacePlan(workspaces: [], droppedOverrides: [])
  }
  let bases: [(name: String, display: DisplayID, layout: Layout)]
  if config.workspaces.isEmpty {
    bases = generatedNames(config, displays: displays, startingAt: 1).map {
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
  var dropped: [String] = []
  let workspaces = bases.map { base in
    var layout = base.layout
    if let override = overrides[base.name] {
      if override.base == base.layout.dsl, let edited = try? parseLayout(override.layout) {
        layout = edited
      } else {
        dropped.append(base.name)
      }
    }
    return Workspace(name: base.name, display: base.display, layout: layout)
  }
  return WorkspacePlan(workspaces: workspaces, droppedOverrides: dropped)
}

/// Generated workspaces for displays seen for the first time, numbered from `first`. Returns none
/// when the config has `[[workspace]]` tables.
public func addedWorkspaces(_ config: Config, displays: [Display], startingAt first: Int) -> [Workspace] {
  guard config.workspaces.isEmpty else {
    return []
  }
  return generatedNames(config, displays: displays, startingAt: first).map {
    Workspace(name: $0.name, display: $0.display, layout: config.layout)
  }
}

private func generatedNames(_ config: Config, displays: [Display], startingAt first: Int)
  -> [(name: String, display: DisplayID)]
{
  let count = config.workspacesPerDisplay
  return displays.enumerated().flatMap { index, display in
    (0..<count).map { offset in ("\(first + index * count + offset)", display.id) }
  }
}

/// The layout edits of `state`: every workspace whose layout differs from its base in `config`.
public func layoutOverrides(of state: State, config: Config) -> [String: StoredLayout] {
  var overrides: [String: StoredLayout] = [:]
  for workspace in state.workspaces {
    let base = config.baseLayout(of: workspace.name).dsl
    let layout = workspace.layout.dsl
    if layout != base {
      overrides[workspace.name] = StoredLayout(base: base, layout: layout)
    }
  }
  return overrides
}
