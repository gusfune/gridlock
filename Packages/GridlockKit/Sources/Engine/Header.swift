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

  /// The active window, or `nil` for an empty cell.
  public var activeWindow: WindowID? {
    tabs.indices.contains(activeIndex) ? tabs[activeIndex].id : nil
  }
}
