// AI-generated (Claude, Gridlock native Spaces): the seam between the engine and macOS Spaces, and
// the mapping from Spaces to workspaces (PLAN.md "Native Spaces").
import CoreGraphics
import GridlockCore

/// The window server ID of a Space (`CGSSpaceID`). IDs change across logins, so the mapping uses
/// positions.
public typealias SpaceID = UInt64

/// The user Spaces of each display, in Mission Control order, and the Space each display shows.
public struct SpaceLayout: Sendable, Equatable {
  public struct Spaces: Sendable, Equatable {
    /// User Spaces only. Full-screen Spaces are left out, so they map to no workspace.
    public let user: [SpaceID]
    public let current: SpaceID

    public init(user: [SpaceID], current: SpaceID) {
      self.user = user
      self.current = current
    }
  }

  /// With "Displays have separate Spaces" off, every display has the same list.
  public let displays: [DisplayID: Spaces]

  public init(displays: [DisplayID: Spaces]) {
    self.displays = displays
  }

  /// The workspaces of `display` in state order. Workspace i maps to user Space i.
  static func workspaces(on display: DisplayID, in state: State) -> [String] {
    state.workspaces.filter { $0.display == display }.map(\.name)
  }

  /// The workspace of the Space each connected display shows. A display whose Space maps to no
  /// workspace (a full-screen Space, or more Spaces than workspaces) is left out.
  func shown(in state: State) -> [DisplayID: String] {
    state.displays.keys.reduce(into: [:]) { shown, display in
      guard let spaces = displays[display], let index = spaces.user.firstIndex(of: spaces.current) else {
        return
      }
      let names = Self.workspaces(on: display, in: state)
      if names.indices.contains(index) {
        shown[display] = names[index]
      }
    }
  }

  /// The workspace that maps to `space`. With shared Spaces, every display lists `space`, so
  /// `preferred` decides.
  func workspace(of space: SpaceID, preferring preferred: DisplayID?, in state: State) -> String? {
    let candidates = displays.filter { $0.value.user.contains(space) && state.displays[$0.key] != nil }.keys
    guard
      let display = preferred.flatMap({ candidates.contains($0) ? $0 : nil }) ?? candidates.sorted().first,
      let index = displays[display]?.user.firstIndex(of: space)
    else {
      return nil
    }
    let names = Self.workspaces(on: display, in: state)
    return names.indices.contains(index) ? names[index] : nil
  }

  /// The display and the Space position of `workspace`, or `nil` when the display has too few Spaces.
  func position(of workspace: String, in state: State) -> (display: DisplayID, index: Int)? {
    guard let display = state.workspaces.first(where: { $0.name == workspace })?.display,
      let index = Self.workspaces(on: display, in: state).firstIndex(of: workspace),
      let spaces = displays[display], spaces.user.indices.contains(index)
    else {
      return nil
    }
    return (display, index)
  }

  /// The number of user Spaces per display.
  public var counts: [DisplayID: Int] {
    displays.mapValues(\.user.count)
  }
}

/// Space operations the engine needs. `SpaceControl` implements it with SkyLight reads and
/// simulated input. Tests use a fake. Completions run on the main actor.
@MainActor
public protocol SpaceDriver: AnyObject {
  /// The Spaces of every display. One window server call.
  func layout() -> SpaceLayout
  /// The Space of each window. A window on more than one Space reports the Space a display shows.
  /// Windows the window server does not know are left out.
  func spaces(of windows: [WindowID]) -> [WindowID: SpaceID]
  /// Shows user Space `index` of `display`, as the Mission Control shortcuts do.
  func show(display: DisplayID, index: Int)
  /// Moves `window` to user Space `index` of `display`: holds the title bar at `grab` (AX
  /// coordinates) with a simulated mouse press, shows the Space, then releases the mouse.
  /// `completion` runs after the mouse is up.
  func carry(
    _ window: WindowID, grab: CGPoint, display: DisplayID, index: Int,
    completion: @escaping @MainActor @Sendable () -> Void)
  /// Ends a running carry at once: releases the mouse and puts the cursor back. The carry's
  /// completion may still run later.
  func cancelCarry()
}

/// A command that moves windows to another Space (PLAN.md "Native Spaces", transactions).
struct SpaceTransaction {
  enum Phase {
    /// Frame writes onto another display are in flight.
    case write
    /// A carry holds the window and switches the Space.
    case navigate
  }

  /// One window that the command moves to another Space.
  struct Participant {
    /// The frame write that moves the window, or `nil` for a carry on the same display.
    var frame: CGRect?
    /// The Space the window must end on.
    let space: SpaceID?
    var isDone = false
    var hasSucceeded = false
  }

  /// A carry to a hidden workspace.
  struct Carry {
    let window: WindowID
    let workspace: String
    let display: DisplayID
    let index: Int
  }

  let id: Int
  var phase: Phase
  var participants: [WindowID: Participant]
  let carry: Carry?
  /// The command's raises, run when the transaction ends, for windows that did not fail.
  var raises: [WindowID] = []
  /// The window that takes focus when the transaction ends, unless it failed.
  var focus: WindowID?

  /// `true` for a window whose Space the transaction changes.
  func holds(_ window: WindowID) -> Bool {
    participants[window] != nil
  }
}
