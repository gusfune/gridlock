// AI-generated (Claude, Gridlock M6): `gridlock.toml` schema and validation (PLAN.md "Config").
import GridlockCore
import GridlockHotkeys

/// The display that a configured workspace belongs to.
public enum DisplaySelector: Sendable, Equatable {
  /// The display with the menu bar.
  case main
  /// The display at this position from the left, from 1.
  case position(Int)
}

/// One `[[workspace]]` table.
public struct WorkspaceConfig: Sendable, Equatable {
  public let name: String
  public let display: DisplaySelector
  public let layout: Layout
}

/// How Gridlock hides the workspaces that do not show (PLAN.md "Native Spaces").
public enum WorkspacesMode: String, Sendable, Equatable {
  /// Workspace N of a display is macOS Space N of that display. macOS hides the other Spaces.
  case spaces
  /// All workspaces share one Space. Gridlock parks the windows of hidden workspaces.
  case parked
}

/// A valid config. `parseConfig` is the only way to make one, so every value is checked.
public struct Config: Sendable, Equatable {
  public let settings: FrameSettings
  /// The layout of generated workspaces.
  public let layout: Layout
  /// Generated workspaces per display, used when `workspaces` is empty, in parked mode.
  public let workspacesPerDisplay: Int
  /// How hidden workspaces hide. A change takes effect at the next start.
  public let workspacesMode: WorkspacesMode
  /// The `[[workspace]]` tables. Empty means generated workspaces named `1`, `2`, and so on.
  public let workspaces: [WorkspaceConfig]
  public let rules: [Rule]
  /// The default keymap with the `[keys]` overrides.
  public let keymap: [KeyChord: Command]
  /// The `[keys]` table as written, chord text to command text. The settings window edits it.
  public let keyOverrides: [String: String]
  /// The apps Gridlock manages. `nil` means all regular apps.
  public let managedApps: [String]?
  /// Apps Gridlock never manages, also when `managedApps` is `nil`.
  public let ignoredApps: [String]
  /// `false` draws headers, tabs, and the drop preview with square corners.
  public let roundedCorners: Bool
  /// `true` fills the corner cut-outs of windows with their own colours. Needs Screen Recording.
  public let cornerFill: Bool
  /// `true` makes a split of a browser window with more than one tab move only the active tab.
  public let splitBrowserTabs: Bool
  /// `true` opens a new window in the cell under the mouse cursor, with no split.
  public let snapsToCursor: Bool
  /// The `[[blueprint]]` tables in file order, then the built-in blueprints they do not replace.
  public let blueprints: [Blueprint]

  /// The config without a `gridlock.toml`.
  public static let defaults: Config = {
    do {
      return try parseConfig("")
    } catch {
      fatalError("the built-in defaults are invalid: \(error)")
    }
  }()

  /// `true` when Gridlock manages windows of `bundleID`.
  public func manages(_ bundleID: String) -> Bool {
    (managedApps?.contains(bundleID) ?? true) && !ignoredApps.contains(bundleID)
  }

  /// The base layout of the workspace `name`: its `[[workspace]]` layout, else `layout`.
  public func baseLayout(of name: String) -> Layout {
    workspaces.first { $0.name == name }?.layout ?? layout
  }
}

/// A config that Gridlock rejects. The message names the table and key.
public struct ConfigError: Error, Equatable, CustomStringConvertible {
  public let message: String

  public var description: String { message }
}

/// The layout of generated workspaces when `gridlock.toml` sets none.
public let defaultLayoutSource = "h(0.6, cell:main, cell:side)"

/// Parses and validates `gridlock.toml`.
///
/// Unknown keys are errors, so a typo does not pass silently. A rule must name a cell that exists,
/// and a rule workspace must be a `[[workspace]]` when the config has any.
///
/// - Parameter text: The file content. An empty text gives the defaults.
/// - Returns: The config.
/// - Throws: `ConfigError` with the first problem.
public func parseConfig(_ text: String) throws(ConfigError) -> Config {
  let root: [String: TomlValue]
  do {
    root = try parseToml(text)
  } catch {
    throw ConfigError(message: error.description)
  }
  var top = TableReader(table: root, context: "gridlock.toml")
  let gap = try top.number("gap", default: 8, range: 0...200)
  let headerHeight = try top.number("header-height", default: 24, range: 0...200)
  let roundedCorners = try top.bool("rounded-corners") ?? true
  let cornerFill = try top.bool("corner-fill") ?? false
  let splitBrowserTabs = try top.bool("split-browser-tabs") ?? true
  let snapsToCursor = try top.bool("snap-to-cursor") ?? false
  let layout = try top.layout("layout") ?? defaultLayout
  let perDisplay = try top.integer("workspaces-per-display", default: 3, range: 1...9)
  let modeText = try top.string("workspaces") ?? WorkspacesMode.spaces.rawValue
  guard let workspacesMode = WorkspacesMode(rawValue: modeText) else {
    throw top.failure("workspaces must be \"spaces\" or \"parked\", not \"\(modeText)\"")
  }
  let managedApps = try top.strings("managed-apps")
  let ignoredApps = try top.strings("ignored-apps") ?? []
  let keys = try top.stringTable("keys")
  let workspaceTables = try top.tables("workspace")
  let ruleTables = try top.tables("rule")
  let blueprintTables = try top.tables("blueprint")
  try top.rejectUnknownKeys()

  var workspaces: [WorkspaceConfig] = []
  for (index, table) in workspaceTables.enumerated() {
    var reader = TableReader(table: table, context: "workspace \(index + 1)")
    guard let name = try reader.string("name"), !name.isEmpty else {
      throw reader.failure("needs a name")
    }
    guard !workspaces.contains(where: { $0.name == name }) else {
      throw reader.failure("name \"\(name)\" is used twice")
    }
    let display = try reader.display("display")
    let workspaceLayout = try reader.layout("layout") ?? layout
    try reader.rejectUnknownKeys()
    workspaces.append(WorkspaceConfig(name: name, display: display, layout: workspaceLayout))
  }

  let rules = try ruleTables.enumerated().map { index, table throws(ConfigError) in
    var reader = TableReader(table: table, context: "rule \(index + 1)")
    let rule = try reader.rule(workspaces: workspaces, defaultLayout: layout)
    try reader.rejectUnknownKeys()
    return rule
  }

  var blueprints: [Blueprint] = []
  for (index, table) in blueprintTables.enumerated() {
    var reader = TableReader(table: table, context: "blueprint \(index + 1)")
    let blueprint = try reader.blueprint()
    try reader.rejectUnknownKeys()
    guard !blueprints.contains(where: { $0.name == blueprint.name }) else {
      throw reader.failure("name \"\(blueprint.name)\" is used twice")
    }
    blueprints.append(blueprint)
  }
  let custom = Set(blueprints.map(\.name))
  blueprints += builtInBlueprints.filter { !custom.contains($0.name) }

  let keymap: [KeyChord: Command]
  do {
    keymap = try parseKeymap(defaultKeymap, overrides: keys)
  } catch {
    throw ConfigError(message: "keys: \(error)")
  }

  return Config(
    settings: FrameSettings(gap: gap, headerHeight: headerHeight), layout: layout,
    workspacesPerDisplay: perDisplay, workspacesMode: workspacesMode, workspaces: workspaces, rules: rules,
    keymap: keymap,
    keyOverrides: keys,
    managedApps: managedApps, ignoredApps: ignoredApps, roundedCorners: roundedCorners,
    cornerFill: cornerFill,
    splitBrowserTabs: splitBrowserTabs, snapsToCursor: snapsToCursor, blueprints: blueprints
  )
}

/// The parsed `defaultLayoutSource`.
private let defaultLayout: Layout = {
  do {
    return try parseLayout(defaultLayoutSource)
  } catch {
    fatalError("the default layout is invalid: \(error)")
  }
}()

private func parseLayoutOrThrow(_ source: String, context: String) throws(ConfigError) -> Layout {
  do {
    return try parseLayout(source)
  } catch {
    throw ConfigError(message: "\(context): layout: \(error)")
  }
}

/// Reads typed keys from one table and remembers which keys it read.
private struct TableReader {
  let table: [String: TomlValue]
  let context: String
  var used: Set<String> = []

  init(table: [String: TomlValue], context: String) {
    self.table = table
    self.context = context
  }

  func failure(_ message: String) -> ConfigError {
    ConfigError(message: "\(context): \(message)")
  }

  mutating func value(_ key: String) -> TomlValue? {
    used.insert(key)
    return table[key]
  }

  mutating func string(_ key: String) throws(ConfigError) -> String? {
    switch value(key) {
    case nil:
      return nil
    case .string(let text)?:
      return text
    default:
      throw failure("\"\(key)\" must be a string")
    }
  }

  mutating func bool(_ key: String) throws(ConfigError) -> Bool? {
    switch value(key) {
    case nil:
      return nil
    case .bool(let flag)?:
      return flag
    default:
      throw failure("\"\(key)\" must be true or false")
    }
  }

  mutating func number(_ key: String, default fallback: Double, range: ClosedRange<Double>)
    throws(ConfigError)
    -> Double
  {
    let number: Double
    switch value(key) {
    case nil:
      return fallback
    case .integer(let integer)?:
      number = Double(integer)
    case .float(let float)?:
      number = float
    default:
      throw failure("\"\(key)\" must be a number")
    }
    guard range.contains(number) else {
      throw failure("\"\(key)\" must be from \(Int(range.lowerBound)) to \(Int(range.upperBound))")
    }
    return number
  }

  mutating func integer(_ key: String, default fallback: Int, range: ClosedRange<Int>) throws(ConfigError)
    -> Int
  {
    switch value(key) {
    case nil:
      return fallback
    case .integer(let integer)? where range.contains(integer):
      return integer
    default:
      throw failure("\"\(key)\" must be a whole number from \(range.lowerBound) to \(range.upperBound)")
    }
  }

  mutating func strings(_ key: String) throws(ConfigError) -> [String]? {
    switch value(key) {
    case nil:
      return nil
    case .array(let items)?:
      return try items.map { item throws(ConfigError) in
        guard case .string(let text) = item else {
          throw failure("\"\(key)\" must be an array of strings")
        }
        return text
      }
    default:
      throw failure("\"\(key)\" must be an array of strings")
    }
  }

  mutating func stringTable(_ key: String) throws(ConfigError) -> [String: String] {
    switch value(key) {
    case nil:
      return [:]
    case .table(let entries)?:
      var result: [String: String] = [:]
      for (name, entry) in entries {
        guard case .string(let text) = entry else {
          throw failure("[\(key)] \"\(name)\" must be a string")
        }
        result[name] = text
      }
      return result
    default:
      throw failure("\"\(key)\" must be a table")
    }
  }

  mutating func tables(_ key: String) throws(ConfigError) -> [[String: TomlValue]] {
    switch value(key) {
    case nil:
      return []
    case .array(let items)?:
      return try items.map { item throws(ConfigError) in
        guard case .table(let entries) = item else {
          throw failure("\"\(key)\" must be written as [[\(key)]] tables")
        }
        return entries
      }
    default:
      throw failure("\"\(key)\" must be written as [[\(key)]] tables")
    }
  }

  mutating func layout(_ key: String) throws(ConfigError) -> Layout? {
    try string(key).map { source throws(ConfigError) in
      try parseLayoutOrThrow(source, context: context)
    }
  }

  mutating func display(_ key: String) throws(ConfigError) -> DisplaySelector {
    switch value(key) {
    case nil, .string("main")?:
      return .main
    case .integer(let position)? where position >= 1:
      return .position(position)
    default:
      throw failure("\"\(key)\" must be \"main\" or a display position from 1 (left to right)")
    }
  }

  /// A `[[rule]]`: `app`, optional `title`, and `float = true`, `scratchpad = true`, or a `cell` with
  /// an optional `workspace`.
  mutating func rule(workspaces: [WorkspaceConfig], defaultLayout: Layout) throws(ConfigError) -> Rule {
    guard let app = try string("app"), !app.isEmpty else {
      throw failure("needs an app (bundle ID)")
    }
    let title = try string("title")
    let isFloat = try bool("float") ?? false
    let isScratchpad = try bool("scratchpad") ?? false
    let workspace = try string("workspace")
    let cell = try string("cell")
    let target: RuleTarget
    switch (isFloat, isScratchpad, cell) {
    case (true, true, _):
      throw failure("a rule takes float or scratchpad, not both")
    case (true, false, nil) where workspace == nil:
      target = .float
    case (false, true, nil) where workspace == nil:
      target = .scratchpad
    case (true, false, _), (false, true, _):
      throw failure("a float or scratchpad rule takes no cell or workspace")
    case (false, false, nil):
      throw failure("needs a cell, float = true, or scratchpad = true")
    case (false, false, let cell?):
      let layouts: [Layout]
      if workspaces.isEmpty {
        layouts = [defaultLayout]
      } else if let workspace {
        guard let match = workspaces.first(where: { $0.name == workspace }) else {
          throw failure("workspace \"\(workspace)\" does not exist")
        }
        layouts = [match.layout]
      } else {
        layouts = workspaces.map(\.layout)
      }
      guard layouts.contains(where: { $0.name(of: cell) != nil }) else {
        throw failure("cell \"\(cell)\" does not exist")
      }
      target = .cell(workspace: workspace, cell: cell)
    }
    do {
      return try Rule(app: app, title: title, target: target)
    } catch {
      throw failure("title \"\(title ?? "")\" is not a valid regular expression")
    }
  }

  /// A `[[blueprint]]`: `name`, `layout`, optional `summary`, and optional `slots`. A slot is
  /// `"<cell> = <app>, <app>"`, where `@group` expands to an `appGroups` list.
  mutating func blueprint() throws(ConfigError) -> Blueprint {
    guard let name = try string("name"), !name.isEmpty else {
      throw failure("needs a name")
    }
    guard let layout = try layout("layout") else {
      throw failure("needs a layout")
    }
    let summary = try string("summary") ?? ""
    var slots: [CellID: [String]] = [:]
    for entry in try strings("slots") ?? [] {
      let parts = entry.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
      guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
        throw failure("slot \"\(entry)\" must look like \"cell = app, app\"")
      }
      let cell = parts[0]
      guard layout.name(of: cell) != nil else {
        throw failure("slot cell \"\(cell)\" does not exist in the layout")
      }
      guard slots[cell] == nil else {
        throw failure("cell \"\(cell)\" has two slots")
      }
      var apps: [String] = []
      for app in parts[1].split(separator: ",", omittingEmptySubsequences: false).map({
        $0.trimmingCharacters(in: .whitespaces)
      }) {
        guard !app.isEmpty else {
          throw failure("slot \"\(entry)\" has an empty app")
        }
        let expanded: [String]
        if app.hasPrefix("@") {
          guard let group = appGroups[String(app.dropFirst())] else {
            let known = appGroups.keys.sorted().map { "@\($0)" }.joined(separator: ", ")
            throw failure("unknown app group \"\(app)\" (known: \(known))")
          }
          expanded = group
        } else {
          expanded = [app]
        }
        apps += expanded.filter { !apps.contains($0) }
      }
      slots[cell] = apps
    }
    return Blueprint(name: name, summary: summary, layout: layout, slots: slots)
  }

  func rejectUnknownKeys() throws(ConfigError) {
    if let unknown = table.keys.sorted().first(where: { !used.contains($0) }) {
      throw failure("unknown key \"\(unknown)\"")
    }
  }
}
