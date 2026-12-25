// AI-generated (Claude, Gridlock M3): what one cell header shows.
import CoreGraphics
import GridlockCore

/// The content of one cell header, derived from the engine state.
public struct Header: Sendable, Equatable {
  /// One tab: a window in the cell.
  public struct Tab: Sendable, Equatable {
    public let id: WindowID
    public let bundleID: String
    public let title: String
    /// `true` when the app of the window is hidden (Cmd-H).
    public let isHidden: Bool
  }

  public let cell: CellRef
  /// The cell name from the layout.
  public let name: String
  /// The header frame in AX coordinates.
  public let frame: CGRect
  public let tabs: [Tab]
  public let activeIndex: Int
  public let isFocused: Bool
  /// `true` when the active window is bigger than its cell (PLAN.md "Min-size conflicts").
  public let isOverflowing: Bool
  /// The close, minimize, and zoom buttons of the active window in AX space, while the window
  /// sits still in its cell. `nil` when the window has none or is moving.
  public let titleBarButtons: CGRect?
  /// The frame of the active window in AX space, while the window sits still in its cell. `nil`
  /// when the window is moving or parked.
  public let windowFrame: CGRect?
  /// `true` when the cell takes new windows as tabs.
  public let hasTabs: Bool
  /// `true` when the workspace of the cell keeps its grid: a new window never splits a cell.
  public let isFixedLayout: Bool
  /// `true` for an empty cell that is not the last cell of its workspace.
  public let isRemovable: Bool
  /// The window area below the header in AX space, only for a cell with no visible window: an
  /// empty cell or a cell whose tabs are all hidden. The overlay shows a background there.
  public let bodyFrame: CGRect?
  /// The bundle IDs of the cell's blueprint slot, in order. Empty without a slot.
  public let slotApps: [String]

  /// The active window, or `nil` for an empty cell or a hidden active window.
  public var activeWindow: WindowID? {
    tabs.indices.contains(activeIndex) && !tabs[activeIndex].isHidden ? tabs[activeIndex].id : nil
  }
}
