// AI-generated (Claude, Gridlock M5): hide records in state.json and startup recovery
// (PLAN.md "Restore and recovery").
import AppKit
import GridlockAX
import GridlockCore
import GridlockEngine

/// A hide record with the identity checks that make its window ID safe to trust later.
struct StoredHide: Codable, Equatable {
  let record: HideRecord
  /// Start time of the owner process. A different value means the pid was reused.
  let processStart: Double
}

/// The `state.json` content that M5 owns. M6 adds layouts and restore hints.
private struct StoredState: Codable {
  /// `kern.boottime`. Window IDs from another boot mean nothing.
  var session: Double
  var hidden: [StoredHide]
}

/// Reads and writes the hide records in `~/Library/Application Support/Gridlock/state.json`.
@MainActor
final class HideStore {
  let url = FileManager.default.homeDirectoryForCurrentUser
    .appending(path: "Library/Application Support/Gridlock/state.json")
  /// Minimized windows from before a restart that the user has not restored yet. They stay in the
  /// file next to the engine's records.
  var leftovers: [StoredHide] = [] {
    didSet { write() }
  }
  private var current: [StoredHide] = []

  /// Writes the engine's records atomically. The engine calls this before every hide (write-ahead).
  func save(_ records: [HideRecord]) {
    current = records.compactMap { record in
      processStartTime(pid: record.pid).map { StoredHide(record: record, processStart: $0) }
    }
    write()
  }

  private func write() {
    let state = StoredState(session: bootTime(), hidden: leftovers + current)
    do {
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(state).write(to: url, options: .atomic)
    } catch {
      gridlockLog("recovery: cannot write \(url.path): \(error)")
    }
  }

  /// The records from this boot. Records from an earlier boot are dropped, because their window
  /// IDs and pids can belong to other windows now.
  func load() -> [StoredHide] {
    guard let data = try? Data(contentsOf: url) else {
      return []
    }
    guard let state = try? JSONDecoder().decode(StoredState.self, from: data) else {
      gridlockLog("recovery: unreadable \(url.path), ignored")
      return []
    }
    guard state.session == bootTime() else {
      gridlockLog("recovery: \(state.hidden.count) record(s) from an earlier boot, ignored")
      return []
    }
    return state.hidden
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

/// `kern.boottime` in seconds.
private func bootTime() -> Double {
  var time = timeval()
  var size = MemoryLayout<timeval>.size
  sysctlbyname("kern.boottime", &time, &size, nil, 0)
  return Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000
}

/// The start time of `pid` in seconds, or `nil` when the process is gone.
private func processStartTime(pid: Int32) -> Double? {
  var info = kinfo_proc()
  var size = MemoryLayout<kinfo_proc>.stride
  var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
  guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else {
    return nil
  }
  let start = info.kp_proc.p_un.__p_starttime
  return Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
}
