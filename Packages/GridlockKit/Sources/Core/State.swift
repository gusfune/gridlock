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

  public init(name: String, display: DisplayID, layout: Layout) {
    self.name = name
    self.display = display
    home = display
    self.layout = layout
    cells = Dictionary(uniqueKeysWithValues: layout.cellIDs.map { ($0, CellContents()) })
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

  /// Returns the frames of `workspace` on its display, or `nil` when the display is not connected.
  public func frames(of workspace: Workspace) -> LayoutFrames? {
    displays[workspace.display].map {
      LayoutFrames(layout: workspace.layout, display: $0.frame, settings: settings)
    }
  }
}
