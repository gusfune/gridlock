// AI-generated (Claude, Gridlock M1 Core): plain-value model of displays, workspaces, and cells.
import CoreGraphics

/// The window server ID of a window (`CGWindowID`). Valid only while the window exists.
public typealias WindowID = UInt32

/// The display UUID string (`CGDisplayCreateUUIDFromDisplayID`).
public typealias DisplayID = String

/// A connected display.
public struct Display: Sendable, Hashable {
  public let id: DisplayID
  /// The visible frame (without menu bar and Dock), in AX coordinates.
  public var frame: CGRect

  public init(id: DisplayID, frame: CGRect) {
    self.id = id
    self.frame = frame
  }

  /// `CGRect` is not `Hashable`, so this hashes its four values.
  public func hash(into hasher: inout Hasher) {
    hasher.combine(id)
    for value in [frame.minX, frame.minY, frame.width, frame.height] {
      hasher.combine(value)
    }
  }
}

/// A cell address across workspaces.
public struct CellRef: Sendable, Hashable, Comparable, Codable {
  public let workspace: String
  public let cell: CellID

  public init(workspace: String, cell: CellID) {
    self.workspace = workspace
    self.cell = cell
  }

  public static func < (lhs: CellRef, rhs: CellRef) -> Bool {
    (lhs.workspace, lhs.cell) < (rhs.workspace, rhs.cell)
  }
}

/// Where a window was before a restart: its cell, and the centre of that cell as a fraction of the
/// display (0 to 1 on each axis). The centre finds the closest cell when the cell is gone.
public struct RestoreTarget: Sendable, Hashable, Codable {
  public let cell: CellRef
  public let center: CGPoint?

  public init(cell: CellRef, center: CGPoint? = nil) {
    self.cell = cell
    self.center = center
  }

  /// The cell of `workspace` closest to `center`. The empty cell ID matches no cell, so placement
  /// always uses the position.
  public init(workspace: String, center: CGPoint) {
    self.init(cell: CellRef(workspace: workspace, cell: ""), center: center)
  }
}

/// The tabs of one cell: an ordered list of windows and the index of the active tab.
public struct CellContents: Sendable, Hashable {
  public private(set) var windows: [WindowID] = []
  public private(set) var activeIndex = 0

  public init() {}

  /// The active tab, or `nil` when the cell is empty.
  public var active: WindowID? {
    windows.indices.contains(activeIndex) ? windows[activeIndex] : nil
  }

  /// Adds `window` as the last tab and makes it active.
  mutating func append(_ window: WindowID) {
    windows.append(window)
    activeIndex = windows.count - 1
  }

  /// Makes `window` the active tab. Does nothing when the cell does not hold it.
  mutating func activate(_ window: WindowID) {
    if let index = windows.firstIndex(of: window) {
      activeIndex = index
    }
  }

  /// Puts `new` in the tab slot of `old`. The active index does not change.
  mutating func replace(_ old: WindowID, with new: WindowID) {
    if let index = windows.firstIndex(of: old) {
      windows[index] = new
    }
  }

  /// Adds the tabs of `other` after the existing tabs. The active tab does not change. An empty cell
  /// takes `other` as it is, with its active tab.
  mutating func merge(_ other: CellContents) {
    guard let current = active else {
      self = other
      return
    }
    windows += other.windows
    activate(current)
  }

  /// Removes `window`. When it was active, the tab that takes its place becomes active.
  mutating func remove(_ window: WindowID) {
    guard let index = windows.firstIndex(of: window) else {
      return
    }
    windows.remove(at: index)
    if index < activeIndex {
      activeIndex -= 1
    }
    activeIndex = min(activeIndex, max(windows.count - 1, 0))
  }
}

/// An expanded cell. Expand never changes the layout tree.
public struct Expansion: Sendable, Hashable {
  public let cell: CellID
  public let mode: ExpandMode
}

/// A workspace: one layout on one display, with the tabs of each cell.
public struct Workspace: Sendable, Hashable {
  public let name: String
  /// The display that shows the workspace now. It differs from `home` while `home` is disconnected.
  public internal(set) var display: DisplayID
  /// The display the workspace belongs to. The workspace returns there when it reconnects.
  public let home: DisplayID
  public internal(set) var layout: Layout
  /// One entry per cell in `layout`.
  public internal(set) var cells: [CellID: CellContents]
  public internal(set) var expansion: Expansion?
  /// The cell that had focus last. Activation and moves into the workspace use it.
  public internal(set) var lastFocus: CellID?
  /// Cells that take a new window as a tab. Any other occupied cell splits for a new window.
  public internal(set) var tabbedCells: Set<CellID>
  /// Blueprint app slots: the bundle IDs whose new windows go to each cell. They rank below
  /// `[[rule]]` and above the focused-cell default. A slot goes away with its cell.
  public internal(set) var slots: [CellID: [String]]

  public init(
    name: String, display: DisplayID, layout: Layout, tabbedCells: Set<CellID> = [],
    slots: [CellID: [String]] = [:]
  ) {
    self.name = name
    self.display = display
    home = display
    self.layout = layout
    cells = Dictionary(uniqueKeysWithValues: layout.cellIDs.map { ($0, CellContents()) })
    self.tabbedCells = tabbedCells.intersection(layout.cellIDs)
    let ids = Set(layout.cellIDs)
    self.slots = slots.filter { ids.contains($0.key) && !$0.value.isEmpty }
  }

  /// `true` when no cell holds a window.
  public var isEmpty: Bool {
    cells.values.allSatisfy { $0.windows.isEmpty }
  }
}

/// A window as the AX layer reports it.
public struct WindowInfo: Sendable, Hashable {
  public let id: WindowID
  public let bundleID: String
  public let title: String
  public let role: String
  public let subrole: String
  /// `true` when the window has a zoom or full-screen button.
  public let hasZoomButton: Bool

  public init(
    id: WindowID, bundleID: String, title: String, role: String, subrole: String, hasZoomButton: Bool
  ) {
    self.id = id
    self.bundleID = bundleID
    self.title = title
    self.role = role
    self.subrole = subrole
    self.hasZoomButton = hasZoomButton
  }

  /// `true` for windows Gridlock can place in a cell.
  ///
  /// `AXStandardWindow` only, so help tags and popups float (M0 finding 1). Catalyst apps such as
  /// WhatsApp report the main window as `AXDialog`, so a dialog with a zoom button counts too
  /// (M0 finding 6).
  public var isManageable: Bool {
    role == "AXWindow" && (subrole == "AXStandardWindow" || (subrole == "AXDialog" && hasZoomButton))
  }
}

/// The full Core state. The reducer is the only writer.
public struct State: Sendable {
  public var settings: FrameSettings
  public var displays: [DisplayID: Display]
  public internal(set) var workspaces: [Workspace]
  /// The visible workspace name per display.
  public internal(set) var activeWorkspaces: [DisplayID: String]
  public internal(set) var focus: CellRef? {
    didSet {
      if let focus, let index = workspaceIndex(focus.workspace) {
        workspaces[index].lastFocus = focus.cell
      }
    }
  }
  public var rules: [Rule]
  /// Managed windows that the user floated with `toggleFloat`. They are in no cell, and Gridlock
  /// leaves their frames alone.
  public internal(set) var floating: Set<WindowID> = []
  /// The window the OS focused last, managed or floating.
  public internal(set) var focusedWindow: WindowID?
  /// Workspaces on a macOS desktop (native Space) that is not on screen. macOS hides their windows,
  /// so Gridlock neither places nor parks them, and they show no headers.
  public internal(set) var offDesktop: Set<String> = []
  /// Displays that show a desktop seen for the first time, before a window lands there. The first
  /// window with a target in an empty hidden workspace of that display makes the desktop show it,
  /// so a restored window brings back the workspace it had on that desktop.
  var freshDesktops: Set<DisplayID> = []

  /// Activates the first workspace of each display and focuses the first cell of the first one.
  public init(settings: FrameSettings, displays: [Display], workspaces: [Workspace], rules: [Rule]) {
    self.settings = settings
    self.displays = Dictionary(uniqueKeysWithValues: displays.map { ($0.id, $0) })
    self.workspaces = workspaces
    self.rules = rules
    var active: [DisplayID: String] = [:]
    for workspace in workspaces where active[workspace.display] == nil {
      active[workspace.display] = workspace.name
    }
    activeWorkspaces = active
    focus = workspaces.first { active.values.contains($0.name) }.flatMap { workspace in
      workspace.layout.cellIDs.first.map { CellRef(workspace: workspace.name, cell: $0) }
    }
  }

  func workspaceIndex(_ name: String) -> Int? {
    workspaces.firstIndex { $0.name == name }
  }

  /// The workspace named `name`. A number with no workspace of that name picks the workspace at that
  /// position (from 1), so `workspace:2` works with named workspaces too.
  func resolveWorkspace(_ name: String) -> String? {
    if workspaceIndex(name) != nil {
      return name
    }
    return Int(name).flatMap { workspaces.indices.contains($0 - 1) ? workspaces[$0 - 1].name : nil }
  }

  func isActive(_ workspace: String) -> Bool {
    activeWorkspaces.values.contains(workspace)
  }

  /// A workspace of `display` for a desktop seen the first time: the first empty one that is neither
  /// visible nor on another desktop. A hidden workspace with windows parks them on the desktop it
  /// left, so it is not free. `excluded` holds workspaces bound to a desktop the user turned off.
  /// `nil` when none is free.
  public func freeWorkspace(on display: DisplayID, excluding excluded: Set<String> = []) -> String? {
    workspaces.first {
      $0.display == display && $0.isEmpty && !isActive($0.name) && !offDesktop.contains($0.name)
        && !excluded.contains($0.name)
    }?.name
  }

  /// The window to focus so that macOS shows the desktop of `name`: the active tab of its entry
  /// cell, else any of its windows. `nil` when the workspace is not on another desktop.
  public func desktopWindow(of name: String) -> WindowID? {
    guard let name = resolveWorkspace(name), offDesktop.contains(name), let index = workspaceIndex(name)
    else {
      return nil
    }
    let entry = entryCell(of: name).flatMap(contents)?.active
    return entry
      ?? workspaces[index].layout.cellIDs.lazy.compactMap { self.workspaces[index].cells[$0]?.active }.first
  }

  /// The cell a workspace focuses on activation: the last focused cell, else the first cell.
  public func entryCell(of workspace: String) -> CellRef? {
    workspaceIndex(workspace).flatMap { index in
      let workspace = workspaces[index]
      return (workspace.lastFocus ?? workspace.layout.cellIDs.first).map {
        CellRef(workspace: workspace.name, cell: $0)
      }
    }
  }

  /// Connected displays from left to right, then top to bottom.
  public var orderedDisplays: [Display] {
    displays.values.sorted { ($0.frame.minX, $0.frame.minY, $0.id) < ($1.frame.minX, $1.frame.minY, $1.id) }
  }

  /// Returns the cell that holds `window`. O(cells).
  public func cell(of window: WindowID) -> CellRef? {
    for workspace in workspaces {
      for (id, contents) in workspace.cells where contents.windows.contains(window) {
        return CellRef(workspace: workspace.name, cell: id)
      }
    }
    return nil
  }

  /// Returns the contents of `ref`, or `nil` when the cell does not exist.
  public func contents(of ref: CellRef) -> CellContents? {
    workspaceIndex(ref.workspace).flatMap { workspaces[$0].cells[ref.cell] }
  }

  /// The centre of the cell `ref` as a fraction of its display, or `nil` when the cell or the display
  /// is missing. Fractions stay valid when the display or the gap changes.
  public func relativeCenter(of ref: CellRef) -> CGPoint? {
    guard let index = workspaceIndex(ref.workspace), let display = displays[workspaces[index].display],
      let cell = frames(of: workspaces[index])?.cells[ref.cell]?.cell,
      display.frame.width > 0, display.frame.height > 0
    else {
      return nil
    }
    return CGPoint(
      x: (cell.midX - display.frame.minX) / display.frame.width,
      y: (cell.midY - display.frame.minY) / display.frame.height)
  }

  /// A target near `frame` (AX space): the visible workspace of the display that holds the frame's
  /// centre, else of the nearest display. `nil` when no display has a visible workspace.
  public func positionTarget(of frame: CGRect) -> RestoreTarget? {
    let point = CGPoint(x: frame.midX, y: frame.midY)
    let distance = { (display: Display) -> CGFloat in
      display.frame.contains(point)
        ? -1 : hypot(display.frame.midX - point.x, display.frame.midY - point.y)
    }
    guard let display = orderedDisplays.min(by: { distance($0) < distance($1) }),
      let workspace = activeWorkspaces[display.id], display.frame.width > 0, display.frame.height > 0
    else {
      return nil
    }
    return RestoreTarget(
      workspace: workspace,
      center: CGPoint(
        x: (point.x - display.frame.minX) / display.frame.width,
        y: (point.y - display.frame.minY) / display.frame.height))
  }

  /// The cell of `workspace` that contains `center` (a display fraction), else the cell whose
  /// centre is nearest to it. Returns `nil` when the workspace or its display is missing.
  public func closestCell(in workspace: String, to center: CGPoint) -> CellRef? {
    guard let index = workspaceIndex(workspace), let display = displays[workspaces[index].display],
      let cells = frames(of: workspaces[index])?.cells
    else {
      return nil
    }
    let point = CGPoint(
      x: display.frame.minX + center.x * display.frame.width,
      y: display.frame.minY + center.y * display.frame.height)
    let distance = { (frame: CGRect) -> CGFloat in
      frame.contains(point) ? -1 : hypot(frame.midX - point.x, frame.midY - point.y)
    }
    // Sorted IDs make a tie pick the same cell every time.
    let id = cells.keys.sorted().min { distance(cells[$0]!.cell) < distance(cells[$1]!.cell) }
    return id.map { CellRef(workspace: workspace, cell: $0) }
  }

  /// Returns the frames of `workspace` on its display, or `nil` when the display is not connected.
  public func frames(of workspace: Workspace) -> LayoutFrames? {
    displays[workspace.display].map {
      LayoutFrames(layout: workspace.layout, display: $0.frame, settings: settings)
    }
  }
}
