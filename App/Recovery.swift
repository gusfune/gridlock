// AI-generated (Claude, Gridlock M5, M6): state.json and startup recovery
// (PLAN.md "State ownership" and "Restore and recovery").
import AppKit
import GridlockAX
import GridlockConfig
import GridlockCore
import GridlockEngine

/// A managed window with its cell, as `StateStore.save` stores it.
struct ManagedWindow {
  let id: WindowID
  let pid: Int32
  let info: WindowInfo
  let cell: CellRef
  /// The centre of `cell` as a display fraction.
  let center: CGPoint?
}

/// Reads and writes `~/Library/Application Support/Gridlock/state.json` (PLAN.md "State ownership").
///
/// Every setter writes the file atomically when its content changed.
@MainActor
final class StateStore {
  /// Unmatched hints from earlier runs stay in the file, up to this count, so a window that opens
  /// later still finds its cell.
  private static let maxPendingHints = 100

  let url = FileManager.default.homeDirectoryForCurrentUser
    .appending(path: "Library/Application Support/Gridlock/state.json")
  /// `true` when the file at launch was written in this boot.
  let isSameSession: Bool
  /// The hide records from the file at launch, for startup recovery. Empty after another boot.
  let launchHides: [StoredHide]
  /// The display setup whose state `save` writes, set by `useSetup`.
  private var setupKey = ""
  /// Minimized windows from before a restart that the user has not restored yet. They stay in the
  /// file next to the engine's records.
  var leftovers: [StoredHide] = [] {
    didSet { write() }
  }
  /// Layout edits of workspaces the Free edition does not plan, in the current setup. Kept apart
  /// from the live edits, so a downgrade, a restart, or a disconnect does not lose them.
  private(set) var gatedOverrides: [String: StoredLayout] = [:] {
    didSet { write() }
  }
  private var file: StateFile
  /// The content on disk, so `write` skips a write that changes nothing.
  private var written: StateFile?
  private var current: [StoredHide] = []
  private var pendingHints: [RestoreHint] = []
  private var liveHints: [RestoreHint] = []
  private var processStarts: [Int32: Double] = [:]

  init() {
    let session = bootTime()
    var loaded = StateFile(session: session)
    if let data = try? Data(contentsOf: url) {
      do {
        loaded = try JSONDecoder().decode(StateFile.self, from: data)
      } catch {
        gridlockLog("state: unreadable \(url.path), ignored: \(error)")
      }
    }
    isSameSession = loaded.session == session
    if !isSameSession, !loaded.hidden.isEmpty {
      gridlockLog("state: \(loaded.hidden.count) hide record(s) from an earlier boot, ignored")
    }
    launchHides = isSameSession ? loaded.hidden : []
    file = loaded
    file.session = session
  }

  /// Adds edits to the archive. An entry already there wins: a crash during a release can leave a
  /// collapsed layout in the live edits, and it must not replace the original edit.
  func archive(_ overrides: [String: StoredLayout]) {
    let next = overrides.merging(gatedOverrides) { _, archived in archived }
    if next != gatedOverrides {
      gatedOverrides = next
    }
  }

  /// Removes the archived edits that a Pro plan used or rejected.
  func consumeArchived(_ names: Set<String>) {
    if !names.isDisjoint(with: gatedOverrides.keys) {
      gatedOverrides = gatedOverrides.filter { !names.contains($0.key) }
    }
  }

  /// Saves the engine's hide records. The engine calls this before every hide (write-ahead).
  func saveHides(_ records: [HideRecord]) {
    current = records.compactMap { record in
      processStart(of: record.pid).map { StoredHide(record: record, processStart: $0) }
    }
    write()
  }

  /// Makes `key` the current display setup and returns its saved state. Its hints become the
  /// pending hints, so windows go back to the cells they had in this setup.
  func useSetup(_ key: String) -> SetupState {
    setupKey = key
    let setup = file.setup(key)
    pendingHints = setup.hints
    liveHints = []
    gatedOverrides = setup.gatedLayoutOverrides
    return setup
  }

  /// Saves the layout edits, the cells of the managed windows, and the visible workspaces of the
  /// current setup.
  ///
  /// The hint of a window that left because its app quit moves to the pending hints, so the window
  /// returns to its cell when the app opens it again.
  func save(overrides: [String: StoredLayout], windows: [ManagedWindow], active: [String]) {
    file.setups[setupKey, default: SetupState()].layoutOverrides = overrides
    file.setups[setupKey, default: SetupState()].activeWorkspaces = active
    let next = windows.compactMap { window -> RestoreHint? in
      guard let start = processStart(of: window.pid) else {
        return nil
      }
      let order = windows.filter { $0.pid == window.pid && $0.id < window.id }.count
      return RestoreHint(
        window: window.id, pid: window.pid, processStart: start, bundleID: window.info.bundleID,
        title: window.info.title, order: order, cell: window.cell, center: window.center)
    }
    let liveIDs = Set(next.map(\.window))
    let quit = liveHints.filter {
      !liveIDs.contains($0.window) && processStartTime(pid: $0.pid) != $0.processStart
    }
    pendingHints = quit + pendingHints
    liveHints = next
    write()
  }

  func keepCell(_ target: RestoreTarget, for bundleID: String) {
    file.setups[setupKey, default: SetupState()].keptCells[bundleID] = target
    write()
  }

  func keptCell(for bundleID: String) -> RestoreTarget? {
    file.setups[setupKey]?.keptCells[bundleID]
  }

  /// Counts one window that `bundleID` opened in `cell`. `cellIDs` are the cells of its workspace now.
  func recordUse(bundleID: String, cell: CellRef, cellIDs: [CellID]) {
    updateUse(of: cell.workspace) { $0.record(bundleID, in: cell.cell, cellIDs: cellIDs) }
  }

  /// Changes and saves the app use of `workspace` in the current setup.
  func updateUse(of workspace: String, _ change: (inout AppUse) -> Void) {
    change(&file.setups[setupKey, default: SetupState()].appUse[workspace, default: AppUse()])
    write()
  }

  func appUse(of workspace: String) -> AppUse {
    file.setups[setupKey]?.appUse[workspace] ?? AppUse()
  }

  /// The "Recently seen here" apps of `cell` in the current setup.
  func recentApps(in cell: CellRef, excluding: Set<String>) -> [String] {
    recentlySeen(
      in: cell, use: appUse(of: cell.workspace), hints: liveHints + pendingHints, excluding: excluding)
  }

  /// The cell for a window that appears, from the hints of earlier runs. A matched hint is used up.
  func takeHint(for snapshot: WindowSnapshot, order: Int) -> RestoreTarget? {
    takeHint(id: snapshot.info.id, pid: snapshot.pid, info: snapshot.info, order: order)
  }

  /// The cell for a managed window, from the hints of the current setup. A matched hint is used up.
  func takeHint(id: WindowID, pid: Int32, info: WindowInfo, order: Int) -> RestoreTarget? {
    let identity = WindowIdentity(
      id: id, pid: pid, processStart: processStart(of: pid), bundleID: info.bundleID, title: info.title,
      order: order)
    guard let index = matchHint(identity, in: pendingHints, isSameSession: isSameSession) else {
      return nil
    }
    let hint = pendingHints.remove(at: index)
    gridlockLog(
      "state: restore hint puts \(hint.bundleID) window \(id) in \(hint.cell.workspace)/\(hint.cell.cell)"
    )
    return RestoreTarget(cell: hint.cell, center: hint.center)
  }

  private func processStart(of pid: Int32) -> Double? {
    if let start = processStarts[pid] {
      return start
    }
    let start = processStartTime(pid: pid)
    processStarts[pid] = start
    return start
  }

  private func write() {
    var next = file
    next.hidden = leftovers + current
    // Hide records come before the engine starts, when no setup is current yet.
    if !setupKey.isEmpty {
      next.setups[setupKey, default: SetupState()].hints =
        liveHints + pendingHints.suffix(Self.maxPendingHints)
      next.setups[setupKey, default: SetupState()].gatedLayoutOverrides = gatedOverrides
    }
    file = next
    guard next != written else {
      return
    }
    written = next
    do {
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(next).write(to: url, options: .atomic)
    } catch {
      gridlockLog("state: cannot write \(url.path): \(error)")
    }
  }
}

/// How far recovery goes.
enum RecoveryMode {
  /// Startup: unpark only. Minimized windows stay minimized, because minimized state alone does not
  /// prove that Gridlock minimized them (PLAN.md "Unminimize").
  case unparkOnly
  /// `Restore all windows`, `--restore`, or a click in the "Hidden by Gridlock" menu.
  case everything
}

/// Brings back the windows of `hidden` whose identity still matches: same pid and process start,
/// same bundle ID, same window ID and title, and for parked windows the frame at the parking corner.
///
/// - Parameter completion: Receives the minimized records that matched and were left as they are.
@MainActor
func recover(
  _ hidden: [StoredHide], mode: RecoveryMode, completion: @escaping @MainActor ([StoredHide]) -> Void
) {
  let candidates = hidden.filter { stored in
    let app = NSRunningApplication(processIdentifier: stored.record.pid)
    return app?.bundleIdentifier == stored.record.bundleID
      && processStartTime(pid: stored.record.pid) == stored.processStart
  }
  gridlockLog("recovery: \(candidates.count) of \(hidden.count) record(s) match a live process")
  var pending = candidates.count
  var left: [StoredHide] = []
  guard pending > 0 else {
    completion([])
    return
  }
  for stored in candidates {
    let record = stored.record
    AppExecutor(pid: record.pid).run(
      { () -> Bool? in
        let window = AXElement.application(pid: record.pid).windows.first { $0.windowID == record.window }
        guard let window, window.title == record.title else {
          return nil
        }
        switch (record.method, mode) {
        case (.parked, _):
          guard let frame = window.frame, let parked = record.parkedFrame, isClose(frame, parked) else {
            return nil
          }
        case (.minimized, .unparkOnly):
          return window.isMinimized == true ? false : nil
        case (.minimized, .everything):
          window.setMinimized(false)
        }
        window.setFrame(record.restore)
        return true
      },
      then: { result in
        switch result {
        case true?:
          gridlockLog("recovery: restored \(record.bundleID) window \(record.window)")
        case false?:
          left.append(stored)
        case nil:
          gridlockLog("recovery: \(record.bundleID) window \(record.window) changed, left alone")
        }
        pending -= 1
        if pending == 0 {
          completion(left)
        }
      })
  }
}

private func isClose(_ a: CGRect, _ b: CGRect) -> Bool {
  abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1 && abs(a.width - b.width) <= 1
    && abs(a.height - b.height) <= 1
}
