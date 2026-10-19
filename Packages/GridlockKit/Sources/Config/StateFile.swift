// AI-generated (Claude, Gridlock M6): the `state.json` model and restore-hint matching
// (PLAN.md "State ownership" and "Window identity").
import CoreGraphics
import Darwin
import GridlockCore
import GridlockEngine

/// A hide record with the identity checks that make its window ID safe to trust later.
public struct StoredHide: Codable, Sendable, Equatable {
  public let record: HideRecord
  /// Start time of the owner process. A different value means the pid was reused.
  public let processStart: Double

  public init(record: HideRecord, processStart: Double) {
    self.record = record
    self.processStart = processStart
  }
}

/// The cell of one window, saved so the window returns there after a Gridlock or app restart.
public struct RestoreHint: Codable, Sendable, Equatable {
  public let window: WindowID
  public let pid: Int32
  public let processStart: Double
  public let bundleID: String
  public let title: String
  /// The rank of the window ID among the managed windows of the same app, from 0. Window IDs grow,
  /// so this is the creation order.
  public let order: Int
  public let cell: CellRef
  /// The centre of `cell` as a display fraction (`State.relativeCenter`). `nil` in older files.
  public let center: CGPoint?

  public init(
    window: WindowID, pid: Int32, processStart: Double, bundleID: String, title: String, order: Int,
    cell: CellRef, center: CGPoint? = nil
  ) {
    self.window = window
    self.pid = pid
    self.processStart = processStart
    self.bundleID = bundleID
    self.title = title
    self.order = order
    self.cell = cell
    self.center = center
  }
}

/// What Gridlock saves for one display setup (`setupKey`): layout edits, window cells, and the
/// visible workspaces. Workspace names in a setup always map to the same displays.
public struct SetupState: Codable, Sendable, Equatable {
  /// Layout edits by workspace name.
  public var layoutOverrides: [String: StoredLayout] = [:]
  public var hints: [RestoreHint] = []
  /// The visible workspaces, left to right, with the focused one last.
  public var activeWorkspaces: [String] = []
  /// Layout edits of workspaces that the Free edition does not plan. A Pro plan takes them back.
  public var gatedLayoutOverrides: [String: StoredLayout] = [:]

  public init(
    layoutOverrides: [String: StoredLayout] = [:], hints: [RestoreHint] = [], activeWorkspaces: [String] = [],
    gatedLayoutOverrides: [String: StoredLayout] = [:]
  ) {
    self.layoutOverrides = layoutOverrides
    self.hints = hints
    self.activeWorkspaces = activeWorkspaces
    self.gatedLayoutOverrides = gatedLayoutOverrides
  }

  private enum CodingKeys: String, CodingKey {
    case layoutOverrides, hints, activeWorkspaces, gatedLayoutOverrides
  }

  /// Missing keys decode with their defaults, so a file from an older build stays readable.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      layoutOverrides: try container.decodeIfPresent([String: StoredLayout].self, forKey: .layoutOverrides)
        ?? [:],
      hints: try container.decodeIfPresent([RestoreHint].self, forKey: .hints) ?? [],
      activeWorkspaces: try container.decodeIfPresent([String].self, forKey: .activeWorkspaces) ?? [],
      gatedLayoutOverrides: try container.decodeIfPresent(
        [String: StoredLayout].self, forKey: .gatedLayoutOverrides) ?? [:])
  }
}

/// The content of `~/Library/Application Support/Gridlock/state.json`.
public struct StateFile: Codable, Sendable, Equatable {
  /// `kern.boottime`. Window IDs and pids from another boot mean nothing.
  public var session: Double
  public var hidden: [StoredHide] = []
  /// The saved state of each display setup, by `setupKey`.
  public var setups: [String: SetupState] = [:]
  /// The single setup of a file from before per-setup state. Read once, never written.
  public private(set) var legacy: SetupState?

  public init(session: Double) {
    self.session = session
  }

  private enum CodingKeys: String, CodingKey {
    case session, hidden, setups
  }

  /// Keys added after M5 can be missing, so they decode with their defaults. The setup keys at the
  /// top level are the legacy setup.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    session = try container.decode(Double.self, forKey: .session)
    hidden = try container.decodeIfPresent([StoredHide].self, forKey: .hidden) ?? []
    setups = try container.decodeIfPresent([String: SetupState].self, forKey: .setups) ?? [:]
    let legacy = try SetupState(from: decoder)
    self.legacy = legacy == SetupState() ? nil : legacy
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(session, forKey: .session)
    try container.encode(hidden, forKey: .hidden)
    try container.encode(setups, forKey: .setups)
  }

  /// The saved state of `key`. A file from before per-setup state gives its one setup to the first
  /// key asked for.
  public mutating func setup(_ key: String) -> SetupState {
    if setups[key] == nil, let legacy {
      setups[key] = legacy
      self.legacy = nil
    }
    return setups[key] ?? SetupState()
  }
}

/// A live window as hint matching sees it.
public struct WindowIdentity: Sendable, Equatable {
  public let id: WindowID
  public let pid: Int32
  /// `nil` when the start time cannot be read.
  public let processStart: Double?
  public let bundleID: String
  public let title: String
  /// See `RestoreHint.order`.
  public let order: Int

  public init(id: WindowID, pid: Int32, processStart: Double?, bundleID: String, title: String, order: Int) {
    self.id = id
    self.pid = pid
    self.processStart = processStart
    self.bundleID = bundleID
    self.title = title
    self.order = order
  }
}

/// Finds the hint for a window that appears after a Gridlock restart (PLAN.md "Window identity").
///
/// 1. Exact window ID. After a restart the ID is only a hint: it matches only with the same session,
///    the same pid and process start, the same bundle ID, and the same title.
/// 2. Bundle ID and exact title, when exactly one hint matches.
/// 3. Bundle ID and creation order, among the hints with the window's title, or among all hints of
///    the app when none has that title. Exactly one hint must match.
///
/// - Parameters:
///   - window: The new window.
///   - hints: The hints that no window has used yet.
///   - isSameSession: `true` when `state.json` is from this boot.
/// - Returns: The index of the hint in `hints`, or `nil` for rule or focused-cell placement.
public func matchHint(_ window: WindowIdentity, in hints: [RestoreHint], isSameSession: Bool) -> Int? {
  let sameApp = hints.indices.filter { hints[$0].bundleID == window.bundleID }
  let exact = sameApp.first { index in
    let hint = hints[index]
    return isSameSession && hint.window == window.id && hint.pid == window.pid
      && hint.processStart == window.processStart && hint.title == window.title
  }
  if let exact {
    return exact
  }
  let titled = sameApp.filter { hints[$0].title == window.title }
  if titled.count == 1 {
    return titled[0]
  }
  let ordered = (titled.isEmpty ? sameApp : titled).filter { hints[$0].order == window.order }
  return ordered.count == 1 ? ordered[0] : nil
}

/// `kern.boottime` in seconds.
public func bootTime() -> Double {
  var time = timeval()
  var size = MemoryLayout<timeval>.size
  sysctlbyname("kern.boottime", &time, &size, nil, 0)
  return Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000
}

/// The start time of `pid` in seconds, or `nil` when the process is gone.
public func processStartTime(pid: Int32) -> Double? {
  var info = kinfo_proc()
  var size = MemoryLayout<kinfo_proc>.stride
  var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
  guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else {
    return nil
  }
  let start = info.kp_proc.p_un.__p_starttime
  return Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
}
