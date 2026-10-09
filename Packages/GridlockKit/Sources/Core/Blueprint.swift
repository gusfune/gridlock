// AI-generated (Claude, Gridlock M9): blueprints, starting layouts with app slots (PLAN.md "M9 plan").

/// A starting layout with app slots. Applying it to a workspace replaces the layout and moves the
/// open windows into the cells that match their apps.
public struct Blueprint: Sendable, Hashable {
  public let name: String
  /// One line for menus and previews. Can be empty.
  public let summary: String
  public let layout: Layout
  /// Bundle IDs per cell, in order of preference. Every key is a cell of `layout`.
  public let slots: [CellID: [String]]

  public init(name: String, summary: String, layout: Layout, slots: [CellID: [String]]) {
    self.name = name
    self.summary = summary
    self.layout = layout
    self.slots = slots
  }
}

/// Named lists of bundle IDs that slots share. `gridlock.toml` refers to them as `@name`. The IDs
/// come from memory and are not checked against every install.
public let appGroups: [String: [String]] = [
  "browser": [
    "company.thebrowser.Browser", "com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox",
    "app.zen-browser.zen", "com.brave.Browser",
  ],
  "editor": ["dev.zed.Zed", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.apple.dt.Xcode"],
  "terminal": [
    "com.mitchellh.ghostty", "com.googlecode.iterm2", "com.apple.Terminal", "com.github.wez.wezterm",
    "dev.warp.Warp-Stable",
  ],
  "chat": ["com.tinyspeck.slackmacgap", "com.hnc.Discord", "com.apple.MobileSMS", "net.whatsapp.WhatsApp"],
  "mail": ["com.apple.mail"],
  "calendar": ["com.apple.iCal", "com.flexibits.fantastical2.mac"],
  "notes": ["com.apple.Notes", "md.obsidian"],
]

/// The blueprints that ship with Gridlock. `gridlock.toml` can replace one by name.
public let builtInBlueprints: [Blueprint] = [
  builtIn(
    "Focus", "Editor with a browser beside it", "h(0.65, cell:editor, cell:browser)",
    ["editor": "editor", "browser": "browser"]),
  builtIn(
    "Code", "Editor, browser, and terminal", "h(0.55, cell:editor, v(0.5, cell:browser, cell:terminal))",
    ["editor": "editor", "browser": "browser", "terminal": "terminal"]),
  builtIn(
    "Comms", "Chat, mail, and calendar", "h(0.5, cell:chat, v(0.5, cell:mail, cell:calendar))",
    ["chat": "chat", "mail": "mail", "calendar": "calendar"]),
  builtIn("Columns", "Three equal columns", "h(cell:left, cell:center, cell:right)", [:]),
  builtIn(
    "Quarters", "A 2 × 2 grid", "v(h(cell:top-left, cell:top-right), h(cell:bottom-left, cell:bottom-right))",
    [:]),
  builtIn(
    "Wide", "A wide centre for ultrawide displays", "h(0.25, 0.5, cell:left, cell:center, cell:right)", [:]),
]

/// The built-in layouts are constants, so a parse failure is a programming error.
private func builtIn(_ name: String, _ summary: String, _ source: String, _ groups: [CellID: String])
  -> Blueprint
{
  do {
    return Blueprint(
      name: name, summary: summary, layout: try parseLayout(source),
      slots: groups.mapValues { appGroups[$0] ?? [] })
  } catch {
    fatalError("built-in blueprint \(name) is invalid: \(error)")
  }
}

/// Picks a cell of `blueprint` for each window.
///
/// 1. A window goes to the first cell, in layout order, whose slot lists its app. Slot cells take
///    more than one window as tabs.
/// 2. The other windows fill the cells that have no window yet: cells without a slot first, then
///    slot cells, each in layout order. One window per cell.
/// 3. Windows left after that get no entry. The reducer puts them in the cell closest to where
///    they were.
///
/// - Parameter windows: The windows of the workspace with their bundle IDs, in a stable order.
/// - Returns: The cell per window.
public func blueprintPlacements(_ blueprint: Blueprint, windows: [(id: WindowID, bundleID: String)])
  -> [WindowID: CellID]
{
  let order = blueprint.layout.cellIDs
  var placements: [WindowID: CellID] = [:]
  var rest: [WindowID] = []
  for window in windows {
    if let cell = order.first(where: { blueprint.slots[$0]?.contains(window.bundleID) == true }) {
      placements[window.id] = cell
    } else {
      rest.append(window.id)
    }
  }
  let used = Set(placements.values)
  let free =
    order.filter { !used.contains($0) && blueprint.slots[$0] == nil }
    + order.filter { !used.contains($0) && blueprint.slots[$0] != nil }
  for (window, cell) in zip(rest, free) {
    placements[window] = cell
  }
  return placements
}
