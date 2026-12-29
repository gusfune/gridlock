// AI-generated (Claude, Gridlock M2): end-to-end checks that drive the real app.
//
// Usage: `make integration`, or `swift run GridlockIntegration <path to Gridlock.app>`.
// The fixture moves the mouse, switches Spaces, and opens TextEdit and Finder windows.
// Do not use the mouse or keyboard while it runs. It needs Accessibility for the process
// that starts it (the terminal), and it refuses to start when TextEdit has open windows.
import AppKit
import GridlockAX
import GridlockCore
import GridlockEngine
import GridlockHotkeys

private enum Outcome {
  case pass
  case fail(String)
  case skip(String)
}

private struct FixtureError: Error, CustomStringConvertible {
  let description: String
}

private let textEdit = "com.apple.TextEdit"
private let finder = "com.apple.finder"
private let layoutSource = "h(0.6, cell:main, cell:side)"
private let settings = FrameSettings(gap: 8, headerHeight: 24)
private let gridlockID = "com.duckrubberduck.gridlock"
/// The width of the close, minimize, and zoom group at the left of a header (M8): three 20-pt
/// buttons, 4 pt of space after them, and the 4-pt header padding.
private let windowControlsWidth: CGFloat = 68
/// The center of a window control in a header, from 0 (close) to 2 (zoom).
private func windowControl(_ index: Int, in header: CGRect) -> CGPoint {
  CGPoint(x: header.minX + 4 + 10 + 20 * CGFloat(index), y: header.midY)
}
private let elsewhere = CGRect(x: 200, y: 200, width: 500, height: 400)
private let logURL = FileManager.default.homeDirectoryForCurrentUser
  .appending(path: "Library/Logs/Gridlock/gridlock.log")
private let stateURL = FileManager.default.homeDirectoryForCurrentUser
  .appending(path: "Library/Application Support/Gridlock/state.json")
private let configURL = FileManager.default.homeDirectoryForCurrentUser
  .appending(path: ".config/gridlock/gridlock.toml")
private let baseConfig = "layout = \"\(layoutSource)\"\n"
private let halfLayout = "h(0.5, cell:main, cell:side)"

/// Writes the fixture `gridlock.toml`. Gridlock polls the file once per second. The checks expect
/// parked workspaces, so every fixture sets that mode.
private func writeConfig(_ text: String) {
  try? FileManager.default.createDirectory(
    at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
  try? Data(("workspaces = \"parked\"\n" + text).utf8).write(to: configURL)
}

/// Puts back a file that the fixture replaced, or removes the fixture file when there was none.
private func restoreFile(_ url: URL, _ data: Data?) {
  if let data {
    try? data.write(to: url)
  } else {
    try? FileManager.default.removeItem(at: url)
  }
}

// MARK: Helpers

/// Polls `condition` every 50 ms until it is true or `timeout` seconds pass.
private func waitFor(timeout: TimeInterval = 3, _ condition: () -> Bool) -> Bool {
  let deadline = Date().addingTimeInterval(timeout)
  while Date() < deadline {
    if condition() {
      return true
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
  }
  return condition()
}

private func pause(_ seconds: TimeInterval) {
  RunLoop.current.run(until: Date().addingTimeInterval(seconds))
}

@discardableResult
private func osascript(_ source: String) -> Int32 {
  let process = Process()
  process.executableURL = URL(filePath: "/usr/bin/osascript")
  process.arguments = ["-e", source]
  process.standardOutput = FileHandle.nullDevice
  try? process.run()
  process.waitUntilExit()
  return process.terminationStatus
}

private func send(_ command: String) {
  DistributedNotificationCenter.default().postNotificationName(
    Notification.Name("com.duckrubberduck.gridlock.command"), object: command, userInfo: nil,
    deliverImmediately: true)
}

private func isClose(_ a: CGRect?, _ b: CGRect) -> Bool {
  guard let a else {
    return false
  }
  return abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1 && abs(a.width - b.width) <= 1
    && abs(a.height - b.height) <= 1
}

private func describe(_ rect: CGRect?) -> String {
  rect.map { "(\(Int($0.minX)), \(Int($0.minY)), \(Int($0.width)), \(Int($0.height)))" } ?? "nil"
}

/// The standard windows of the app, front to back.
private func windows(of bundleID: String) -> [AXElement] {
  guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
    return []
  }
  return AXElement.application(pid: app.processIdentifier).windows.filter {
    $0.subrole == "AXStandardWindow"
  }
}

/// The window IDs of the hide records in `state.json`.
private func storedHides() -> Set<WindowID> {
  guard let data = try? Data(contentsOf: stateURL),
    let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
    let hidden = object["hidden"] as? [[String: Any]]
  else {
    return []
  }
  return Set(hidden.compactMap { ($0["record"] as? [String: Any])?["window"] as? WindowID })
}

private func gridlockApp() -> NSRunningApplication? {
  NSRunningApplication.runningApplications(withBundleIdentifier: gridlockID).first
}

/// The current size of the Gridlock log, to read the lines written after it.
private func logSize() -> Int {
  (try? FileManager.default.attributesOfItem(atPath: logURL.path)[.size] as? Int) ?? 0
}

/// The log lines written after `offset`.
private func logLines(since offset: Int) -> [Substring] {
  guard let data = try? Data(contentsOf: logURL), data.count > offset else {
    return []
  }
  return String(decoding: data[offset...], as: UTF8.self).split(separator: "\n")
}

/// Sends `dump` and returns the log lines it wrote.
private func dumpLines() -> [Substring] {
  let start = logSize()
  send("dump")
  pause(0.5)
  return logLines(since: start).filter { $0.contains("dump: ") }
}

/// Sends `dump` and returns the windows per cell, keyed by `workspace/cell`.
private func dumpState() -> [String: [WindowID]] {
  var cells: [String: [WindowID]] = [:]
  for line in dumpLines() {
    // Format: "<time> dump: 1/main windows [12, 34] active 12"
    guard let range = line.range(of: "dump: "), line.contains(" windows [") else {
      continue
    }
    let rest = line[range.upperBound...]
    let cell = String(rest.prefix { $0 != " " })
    let list = rest.drop { $0 != "[" }.dropFirst().prefix { $0 != "]" }
    cells[cell] = list.split(separator: ",").compactMap { WindowID($0.trimmingCharacters(in: .whitespaces)) }
  }
  return cells
}

/// Returns the active window of `cell` from the dump, such as `1/main`.
private func activeWindow(of cell: String) -> WindowID? {
  dumpLines().first { $0.contains("dump: \(cell) windows") }
    .flatMap { $0.components(separatedBy: " active ").last }
    .flatMap { WindowID($0) }
}

/// Onscreen windows front to back, with owner pid and bounds in AX coordinates.
private func windowStack() -> [(id: WindowID, pid: Int32, bounds: CGRect)] {
  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
  return list.compactMap { info in
    guard let id = info[kCGWindowNumber as String] as? WindowID,
      let pid = info[kCGWindowOwnerPID as String] as? Int32,
      let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({
        CGRect(dictionaryRepresentation: $0 as CFDictionary)
      })
    else {
      return nil
    }
    return (id, pid, bounds)
  }
}

/// Returns the focused cell from the dump, such as `1/main`.
private func focusedCell() -> String? {
  dumpLines().first { $0.contains("dump: focus ") }?.components(separatedBy: "dump: focus ").last
}

/// Presses a chord such as `alt+ctrl+left` like a real keyboard. Carbon hotkeys and the Space
/// switch shortcut only fire with separate modifier key-down events, and arrow keys need the fn
/// and numeric-pad flags that real arrow keys carry.
private func press(_ text: String) {
  guard let chord = try? parseChord(text) else {
    print("bad chord \(text)")
    return
  }
  // Modifier, its flag, and its left-hand key code.
  let modifierKeys: [(Modifiers, CGEventFlags, CGKeyCode)] = [
    (.control, .maskControl, 59), (.option, .maskAlternate, 58), (.shift, .maskShift, 56),
    (.command, .maskCommand, 55),
  ].filter { chord.modifiers.contains($0.0) }
  let held = modifierKeys.reduce(into: CGEventFlags()) { $0.insert($1.1) }
  let arrows: Set<CGKeyCode> = [123, 124, 125, 126]
  let key = CGKeyCode(chord.keyCode)
  let keyFlags = arrows.contains(key) ? held.union([.maskSecondaryFn, .maskNumericPad]) : held
  let source = CGEventSource(stateID: .hidSystemState)
  func post(_ code: CGKeyCode, _ isDown: Bool, _ flags: CGEventFlags) {
    let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown)
    event?.flags = flags
    event?.post(tap: .cghidEventTap)
  }
  var down = CGEventFlags()
  for (_, flag, code) in modifierKeys {
    down.insert(flag)
    post(code, true, down)
  }
  post(key, true, keyFlags)
  post(key, false, keyFlags)
  for (_, flag, code) in modifierKeys.reversed() {
    down.remove(flag)
    post(code, false, down)
  }
  pause(0.2)
}

private func click(at point: CGPoint) {
  mouse(.mouseMoved, at: point)
  pause(0.2)
  mouse(.leftMouseDown, at: point)
  pause(0.05)
  mouse(.leftMouseUp, at: point)
}

/// Drags with the left button from `start` to `end` in 12 steps, then holds for 1 s.
/// `beforeRelease` runs while the button is still down.
private func drag(from start: CGPoint, to end: CGPoint, beforeRelease: () -> Void = {}) {
  mouse(.mouseMoved, at: start)
  pause(0.2)
  mouse(.leftMouseDown, at: start)
  for step in 1...12 {
    let fraction = CGFloat(step) / 12
    mouse(
      .leftMouseDragged,
      at: CGPoint(x: start.x + (end.x - start.x) * fraction, y: start.y + (end.y - start.y) * fraction))
    pause(0.03)
  }
  pause(1)
  beforeRelease()
  mouse(.leftMouseUp, at: end)
}

private func mouse(_ type: CGEventType, at point: CGPoint) {
  CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
    .post(tap: .cghidEventTap)
}

// MARK: Checks

private struct Fixture {
  let appURL: URL
  let main: CGRect
  let side: CGRect
  let zoom: CGRect
  let mainHeader: CGRect
  /// The visible frame of the primary display.
  let display: CGRect

  /// Opens the app and waits until the engine manages every TextEdit window and shows it in a cell.
  /// Gridlock restores the visible workspaces of its last run, so this shows workspace 1.
  private func launch() -> Bool {
    open()
    return waitFor(timeout: 6) {
      send("workspace:1")
      let all = windows(of: textEdit)
      let managed = Set(dumpState().values.joined())
      return isShown(all) && all.allSatisfy { $0.windowID.map(managed.contains) ?? false }
    }
  }

  private func open() {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/open")
    // The workspace checks need Pro, whatever the Debug edition toggle says.
    process.arguments = ["--env", "GRIDLOCK_EDITION=pro", appURL.path]
    try? process.run()
    process.waitUntilExit()
  }

  /// Quits Gridlock in order and waits until it exits.
  private func quit() -> Bool {
    guard let app = gridlockApp() else {
      return false
    }
    app.terminate()
    return waitFor(timeout: 5) { app.isTerminated }
  }

  /// The window frames of every cell of `source` on the primary display.
  private func windowFrames(_ source: String) -> [CGRect] {
    guard let layout = try? parseLayout(source) else {
      return []
    }
    return LayoutFrames(layout: layout, display: display, settings: settings).cells.values.map(\.window)
  }

  /// A saved `gridlock.toml` with a new ratio moves the windows; the old file moves them back.
  func hotReload() -> Outcome {
    let all = windows(of: textEdit)
    let half = windowFrames(halfLayout)
    writeConfig("layout = \"\(halfLayout)\"\n")
    guard waitFor(timeout: 4, { all.allSatisfy { window in half.contains { isClose(window.frame, $0) } } })
    else {
      return .fail("ratio change: \(all.map { describe($0.frame) })")
    }
    writeConfig(baseConfig)
    return waitFor(timeout: 4) { isShown(all) } ? .pass : .fail("revert: \(all.map { describe($0.frame) })")
  }

  /// An invalid file is logged and the last valid config stays.
  func invalidConfig() -> Outcome {
    let all = windows(of: textEdit)
    let start = logSize()
    writeConfig("gap = \"wide\"\n")
    let isRejected = waitFor(timeout: 4) {
      logLines(since: start).contains {
        $0.contains("config: invalid") && $0.contains("\"gap\" must be a number")
      }
    }
    guard isRejected else {
      return .fail("no rejection in the log")
    }
    pause(1.5)
    guard isShown(all) else {
      return .fail("invalid config moved windows: \(all.map { describe($0.frame) })")
    }
    writeConfig(baseConfig)
    return .pass
  }

  /// A split survives a restart and a reload of an unchanged layout, and the window in the new cell
  /// returns there from its restore hint. A changed TOML layout drops the split.
  func layoutEditPersists() -> Outcome {
    if dumpState()["1/main"]?.isEmpty != false {
      send("focus:right")
      send("move:left")
    }
    send("focus:left")
    send("split:v")
    guard waitFor({ dumpState()["1/main-2"]?.count == 1 }), let moved = dumpState()["1/main-2"]?.first else {
      return .fail("split: \(dumpState())")
    }
    guard quit() else {
      return .fail("Gridlock did not quit")
    }
    open()
    guard waitFor(timeout: 6, { dumpState()["1/main-2"] == [moved] }) else {
      return .fail("after restart: \(dumpState())")
    }
    writeConfig(baseConfig + "# unchanged layout\n")
    pause(2)
    guard dumpState()["1/main-2"] == [moved] else {
      return .fail("unchanged reload dropped the split: \(dumpState())")
    }
    let start = logSize()
    writeConfig("layout = \"\(halfLayout)\"\n")
    let isDropped = waitFor(timeout: 4) {
      dumpState()["1/main-2"] == nil
        && logLines(since: start).contains { $0.contains("dropped layout edits of 1") }
    }
    guard isDropped else {
      return .fail("edited TOML kept the split: \(dumpState())")
    }
    writeConfig(baseConfig)
    let all = windows(of: textEdit)
    return waitFor(timeout: 4) { isShown(all) } ? .pass : .fail("revert: \(all.map { describe($0.frame) })")
  }

  /// `true` when every window sits in a cell of the visible workspace.
  private func isShown(_ all: [AXElement]) -> Bool {
    !all.isEmpty && all.allSatisfy { window in [main, side, zoom].contains { isClose(window.frame, $0) } }
  }

  /// `true` when the window is parked at the bottom-right corner, 1 pt inside the display.
  /// macOS lifts the window so its title bar stays on screen, so the top edge is only near the bottom.
  private func isParked(_ window: AXElement) -> Bool {
    window.frame.map { abs($0.minX - (display.maxX - 1)) <= 1 && $0.minY >= display.maxY - 64 } ?? false
  }

  /// Shows workspace 2 and waits until every TextEdit window is parked with a hide record.
  private func parkAll() -> Outcome? {
    send("workspace:2")
    let all = windows(of: textEdit)
    let ids = Set(all.compactMap(\.windowID))
    guard waitFor({ all.allSatisfy(isParked) && storedHides() == ids }) else {
      return .fail("not parked: \(all.map { describe($0.frame) }), records \(storedHides())")
    }
    return nil
  }

  /// Two TextEdit windows open before Gridlock starts. Both go to the focused cell as tabs.
  func placementAtStart() -> Outcome {
    osascript("tell application \"TextEdit\"\nactivate\nmake new document\nmake new document\nend tell")
    guard waitFor({ windows(of: textEdit).count == 2 }) else {
      return .fail("TextEdit did not open two windows")
    }
    let isPlaced = launch() && windows(of: textEdit).allSatisfy { isClose($0.frame, main) }
    return isPlaced ? .pass : .fail("frames \(windows(of: textEdit).map { describe($0.frame) })")
  }

  /// Workspace 2 parks the TextEdit windows at the bottom-right corner with hide records, and
  /// workspace 1 brings them back and clears the records.
  func workspaceSwitch() -> Outcome {
    if let failure = parkAll() {
      return failure
    }
    send("workspace:1")
    let all = windows(of: textEdit)
    let isBack = waitFor { isShown(all) && storedHides().isEmpty }
    return isBack
      ? .pass : .fail("after workspace:1 \(all.map { describe($0.frame) }), records \(storedHides())")
  }

  /// `send:2` parks the focused window only; workspace 2 shows it in its main cell; `send:1` and
  /// workspace 1 bring it back.
  func sendToWorkspace() -> Outcome {
    let all = windows(of: textEdit)
    let state = dumpState()
    guard let window = all.first, let focused = window.windowID,
      let cell = state.first(where: { $0.value.contains(focused) })?.key
    else {
      return .fail("no managed TextEdit window: \(state)")
    }
    let others = all.filter { $0.windowID != focused }
    send(cell == "1/main" ? "focus:left" : "focus:right")
    send("tab:\((state[cell]?.firstIndex(of: focused) ?? 0) + 1)")
    send("send:2")
    guard waitFor({ isParked(window) && dumpState()["2/main"] == [focused] }) else {
      return .fail("send:2: \(describe(window.frame)), state \(dumpState())")
    }
    guard others.allSatisfy({ !isParked($0) }) else {
      return .fail("send:2 parked other windows")
    }
    send("workspace:2")
    guard waitFor({ isClose(window.frame, main) && others.allSatisfy(isParked) }) else {
      return .fail("workspace:2: \(describe(window.frame))")
    }
    send("send:1")
    send("workspace:1")
    let isBack = waitFor { isShown(all) && storedHides().isEmpty }
    return isBack ? .pass : .fail("back: \(all.map { describe($0.frame) }), state \(dumpState())")
  }

  /// `restore` brings the parked windows back and turns management off. Runs last.
  func restoreAll() -> Outcome {
    if let failure = parkAll() {
      return failure
    }
    send("restore")
    let all = windows(of: textEdit)
    guard waitFor({ isShown(all) && storedHides().isEmpty }) else {
      return .fail("after restore \(all.map { describe($0.frame) })")
    }
    guard let window = all.first, let frame = window.frame else {
      return .fail("no TextEdit window")
    }
    // Management is off, so an app move stays.
    window.setFrame(elsewhere)
    pause(1)
    let isLeftAlone = isClose(window.frame, elsewhere)
    window.setFrame(frame)
    guard gridlockApp() != nil else {
      return .fail("Gridlock quit on restore")
    }
    return isLeftAlone ? .pass : .fail("Gridlock still manages windows after restore")
  }

  /// A normal quit puts parked windows back before Gridlock exits.
  func quitRestores() -> Outcome {
    guard let app = gridlockApp() else {
      return .fail("Gridlock is not running")
    }
    app.terminate()
    guard waitFor(timeout: 5, { app.isTerminated }), launch() else {
      return .fail("Gridlock did not quit and relaunch")
    }
    if let failure = parkAll() {
      return failure
    }
    guard let relaunched = gridlockApp() else {
      return .fail("Gridlock is not running")
    }
    relaunched.terminate()
    let all = windows(of: textEdit)
    let isBack = waitFor(timeout: 5) { relaunched.isTerminated && isShown(all) && storedHides().isEmpty }
    return isBack ? .pass : .fail("after quit \(all.map { describe($0.frame) }), records \(storedHides())")
  }

  /// After `kill -9` the windows stay parked; the next launch unparks them from `state.json`.
  func crashRecovery() -> Outcome {
    guard launch(), parkAll() == nil, let app = gridlockApp() else {
      return .fail("Gridlock did not start and park")
    }
    // The engine saves the parked frame that the app accepted shortly after the window moves.
    pause(1)
    // `forceTerminate` sends SIGTERM, which Gridlock handles as an orderly quit.
    kill(app.processIdentifier, SIGKILL)
    let all = windows(of: textEdit)
    guard waitFor({ app.isTerminated }), all.allSatisfy(isParked) else {
      return .fail("after kill: \(all.map { describe($0.frame) })")
    }
    let start = logSize()
    guard launch() else {
      return .fail("not restored after relaunch: \(all.map { describe($0.frame) })")
    }
    let lines = logLines(since: start).filter { $0.contains("recovery: restored") }
    return lines.count == all.count ? .pass : .fail("recovery log: \(lines)")
  }

  /// The main cell header is a Gridlock panel above the active tab, lists both tabs, and a click
  /// on the first tab makes it active.
  func header() -> Outcome {
    guard let gridlock = NSRunningApplication.runningApplications(withBundleIdentifier: gridlockID).first,
      let active = activeWindow(of: "1/main")
    else {
      return .fail("Gridlock is not running or main is empty")
    }
    let stack = windowStack()
    guard
      let panel = stack.firstIndex(where: {
        $0.pid == gridlock.processIdentifier && isClose($0.bounds, mainHeader)
      })
    else {
      return .fail("no header panel at \(describe(mainHeader))")
    }
    let isAbove = waitFor {
      let stack = windowStack()
      let panel = stack.firstIndex { $0.pid == gridlock.processIdentifier && isClose($0.bounds, mainHeader) }
      let window = stack.firstIndex { $0.id == active }
      return panel.flatMap { panel in window.map { panel < $0 } } ?? false
    }
    guard isAbove else {
      let top = windowStack().prefix(8).map { "\($0.id)@\($0.pid) \(describe($0.bounds))" }
      return .fail("header panel is not above the active window \(active); stack \(top)")
    }
    // Scans add windows in creation order, so the active tab depends on which window has focus.
    // The second tab is made active, so a click on the first tab changes it.
    send("focus:left")
    send("tab:2")
    let line =
      waitFor({ dumpLines().contains { $0.contains("dump: header 1/main") && $0.contains("active 1") } })
      ? dumpLines().first { $0.contains("dump: header 1/main") } ?? "" : ""
    guard line.contains("Untitled"), line.contains("active 1") else {
      return .fail("header dump: \(line)")
    }
    let second = activeWindow(of: "1/main")
    click(at: CGPoint(x: mainHeader.minX + windowControlsWidth + 40, y: mainHeader.midY))
    guard waitFor({ activeWindow(of: "1/main") != second }) else {
      return .fail("tab click did not change the active window")
    }
    let isFrontmost = waitFor { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == textEdit }
    let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
    return isFrontmost ? .pass : .fail("\(frontmost) is frontmost after the tab click, not TextEdit")
  }

  /// The header minimize button shows the next tab; the zoom button zooms the cell and back.
  func headerWindowButtons() -> Outcome {
    guard let before = activeWindow(of: "1/main") else {
      return .fail("main is empty")
    }
    click(at: windowControl(1, in: mainHeader))
    guard waitFor({ activeWindow(of: "1/main").map { $0 != before } ?? false }) else {
      return .fail("minimize did not show the next tab")
    }
    guard let window = windows(of: textEdit).first(where: { $0.windowID == activeWindow(of: "1/main") }),
      isClose(window.frame, main)
    else {
      return .fail("the next tab is not at the main frame")
    }
    click(at: windowControl(2, in: mainHeader))
    guard waitFor({ isClose(window.frame, zoom) }) else {
      return .fail("zoom gave \(describe(window.frame)), not \(describe(zoom))")
    }
    send("expand:zoom")
    return waitFor { isClose(window.frame, main) } ? .pass : .fail("zoom did not toggle back")
  }

  /// An app-initiated move snaps back.
  func snapBack() -> Outcome {
    guard let window = windows(of: textEdit).first else {
      return .fail("no TextEdit window")
    }
    window.setFrame(elsewhere)
    return waitFor { isClose(window.frame, main) } ? .pass : .fail("frame \(describe(window.frame))")
  }

  /// A user drag is left alone until mouse up, then it snaps back.
  func dragWaitsForMouseUp() -> Outcome {
    guard let window = windows(of: textEdit).first, let frame = window.frame else {
      return .fail("no TextEdit window")
    }
    let start = CGPoint(x: frame.midX, y: frame.minY + 12)
    let offset = CGPoint(x: 240, y: 160)
    var held: CGRect?
    drag(from: start, to: CGPoint(x: start.x + offset.x, y: start.y + offset.y)) { held = window.frame }
    // The window lags a synthetic drag by about 20 pt, so half the offset proves it followed.
    guard let held, held.minX - frame.minX > offset.x / 2 else {
      return .fail("window did not follow the drag: \(describe(held))")
    }
    return waitFor { isClose(window.frame, main) } ? .pass : .fail("after mouse up \(describe(window.frame))")
  }

  /// M4 drops, from one window per cell: a title-bar drag of the main window onto side shows the
  /// preview and moves the window; its tab dragged back onto main returns it; a header dragged onto
  /// the other header swaps the cells, and a second header drag swaps them back.
  func mouseDrops() -> Outcome {
    let all = windows(of: textEdit)
    guard let gridlock = NSRunningApplication.runningApplications(withBundleIdentifier: gridlockID).first,
      let inMain = dumpState()["1/main"]?.first, let inSide = dumpState()["1/side"]?.first,
      let mainWindow = all.first(where: { $0.windowID == inMain }),
      let sideWindow = all.first(where: { $0.windowID == inSide })
    else {
      return .fail("expected one TextEdit window per cell: \(dumpState())")
    }
    let sideCell = CGRect(
      x: side.minX, y: mainHeader.minY, width: side.width, height: side.maxY - mainHeader.minY)
    let sideHeader = CGRect(x: side.minX, y: mainHeader.minY, width: side.width, height: mainHeader.height)

    var hasPreview = false
    drag(from: CGPoint(x: main.midX, y: main.minY + 12), to: CGPoint(x: side.midX, y: side.midY)) {
      hasPreview = windowStack().contains {
        $0.pid == gridlock.processIdentifier && isClose($0.bounds, sideCell)
      }
    }
    guard hasPreview else {
      return .fail("no drop preview at \(describe(sideCell))")
    }
    guard waitFor({ isClose(mainWindow.frame, side) && dumpState()["1/side"] == [inSide, inMain] }) else {
      return .fail("window drop gave \(describe(mainWindow.frame)) \(dumpState())")
    }

    // The second tab of the side header holds the dropped window. Tabs are at most 220 pt wide.
    let tabs = dumpLines().first { $0.contains("dump: header 1/side") } ?? ""
    guard tabs.contains("active 1") else {
      return .fail("side header after the drop: \(tabs)")
    }
    let secondTab = CGPoint(x: sideHeader.minX + windowControlsWidth + 220 * 1.5, y: sideHeader.midY)
    drag(from: secondTab, to: CGPoint(x: mainHeader.midX, y: mainHeader.midY))
    guard waitFor({ isClose(mainWindow.frame, main) && dumpState()["1/main"] == [inMain] }) else {
      return .fail("tab drop gave \(describe(mainWindow.frame)) \(dumpState())")
    }

    // The header background between the tab and the controls starts a cell drag.
    let mainBackground = CGPoint(x: mainHeader.maxX - 160, y: mainHeader.midY)
    let sideBackground = CGPoint(x: sideHeader.maxX - 160, y: sideHeader.midY)
    drag(from: mainBackground, to: sideBackground)
    guard waitFor({ isClose(mainWindow.frame, side) && isClose(sideWindow.frame, main) }) else {
      return .fail("header swap gave \(all.map { describe($0.frame) })")
    }
    drag(from: sideBackground, to: mainBackground)
    guard waitFor({ isClose(mainWindow.frame, main) && isClose(sideWindow.frame, side) }) else {
      return .fail("second header swap gave \(all.map { describe($0.frame) })")
    }
    send("focus:left")
    return .pass
  }

  /// Drags the gap between the cells to the left and back. The windows follow before mouse up.
  func dividerDrag() -> Outcome {
    let all = windows(of: textEdit)
    guard let inMain = dumpState()["1/main"]?.first, let inSide = dumpState()["1/side"]?.first,
      let mainWindow = all.first(where: { $0.windowID == inMain }),
      let sideWindow = all.first(where: { $0.windowID == inSide })
    else {
      return .fail("expected one TextEdit window per cell: \(dumpState())")
    }
    let distance: CGFloat = 80
    let start = CGPoint(x: (main.maxX + side.minX) / 2, y: main.midY)
    let end = CGPoint(x: start.x - distance, y: start.y)
    let smallMain = CGRect(x: main.minX, y: main.minY, width: main.width - distance, height: main.height)
    let bigSide = CGRect(
      x: side.minX - distance, y: side.minY, width: side.width + distance, height: side.height)
    let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

    var isLive = false
    drag(from: start, to: end) {
      isLive = !isClose(mainWindow.frame, main) && !isClose(sideWindow.frame, side)
    }
    guard isLive else {
      return .fail("the windows did not follow the drag: \(all.map { describe($0.frame) })")
    }
    guard waitFor({ isClose(mainWindow.frame, smallMain) && isClose(sideWindow.frame, bigSide) }) else {
      return .fail("divider drag gave \(all.map { describe($0.frame) })")
    }
    let after = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    guard after == frontmost else {
      return .fail("\(after ?? "none") is frontmost after the drag, not \(frontmost ?? "none")")
    }
    drag(from: end, to: start)
    guard waitFor({ isClose(mainWindow.frame, main) && isClose(sideWindow.frame, side) }) else {
      return .fail("the drag back gave \(all.map { describe($0.frame) })")
    }
    return .pass
  }

  /// `move:right`, then `focus:left` and zoom on and off.
  func commands() -> Outcome {
    let all = windows(of: textEdit)
    guard all.count == 2, let moved = all.first?.windowID else {
      return .fail("expected two TextEdit windows")
    }
    send("move:right")
    guard waitFor({ isClose(all[0].frame, side) && isClose(all[1].frame, main) }) else {
      return .fail("move:right gave \(all.map { describe($0.frame) })")
    }
    send("focus:left")
    send("expand:zoom")
    guard waitFor({ isClose(all[1].frame, zoom) }) else {
      return .fail("expand:zoom gave \(describe(all[1].frame))")
    }
    send("expand:zoom")
    guard waitFor({ isClose(all[1].frame, main) }) else {
      return .fail("second expand:zoom gave \(describe(all[1].frame))")
    }
    return dumpState()["1/side"] == [moved] ? .pass : .fail("state \(dumpState())")
  }

  /// The default hotkeys drive focus, move, tab cycle, jump to tab, zoom, and swap. The check ends
  /// in the state the commands check left: one window per cell, focus on main. A snap-back during
  /// the check means another app (such as Magnet) also acted on a chord, so the check fails.
  func hotkeys() -> Outcome {
    let start = logSize()
    let outcome = hotkeySequence()
    guard case .pass = outcome else {
      return outcome
    }
    let snapBacks = logLines(since: start).filter { $0.contains("snap back") }.count
    return snapBacks == 0
      ? .pass : .fail("\(snapBacks) snap-backs: another app also moved windows on these chords (Magnet?)")
  }

  private func hotkeySequence() -> Outcome {
    let all = windows(of: textEdit)
    guard all.count == 2, let inSide = dumpState()["1/side"]?.first,
      let inMain = dumpState()["1/main"]?.first,
      let sideWindow = all.first(where: { $0.windowID == inSide }),
      let mainWindow = all.first(where: { $0.windowID == inMain })
    else {
      return .fail("expected one TextEdit window per cell: \(dumpState())")
    }
    press("ctrl+alt+shift+right")
    guard waitFor({ focusedCell() == "1/side" }) else {
      return .fail("ctrl+alt+shift+right: focus \(focusedCell() ?? "none")")
    }
    press("ctrl+alt+left")
    guard waitFor({ isClose(sideWindow.frame, main) }), dumpState()["1/main"] == [inMain, inSide] else {
      return .fail("ctrl+alt+left: \(describe(sideWindow.frame)) \(dumpState())")
    }
    press("ctrl+alt+tab")
    guard waitFor({ activeWindow(of: "1/main") == inMain }) else {
      return .fail("ctrl+alt+tab: active \(activeWindow(of: "1/main").map(String.init) ?? "none")")
    }
    press("ctrl+alt+2")
    guard waitFor({ activeWindow(of: "1/main") == inSide }) else {
      return .fail("ctrl+alt+2: active \(activeWindow(of: "1/main").map(String.init) ?? "none")")
    }
    press("ctrl+alt+return")
    guard waitFor({ isClose(sideWindow.frame, zoom) }) else {
      return .fail("ctrl+alt+return: \(describe(sideWindow.frame))")
    }
    press("ctrl+alt+return")
    press("ctrl+alt+right")
    guard waitFor({ isClose(sideWindow.frame, side) && isClose(mainWindow.frame, main) }) else {
      return .fail("ctrl+alt+right: \(describe(sideWindow.frame))")
    }
    press("ctrl+alt+shift+cmd+left")
    guard waitFor({ isClose(sideWindow.frame, main) && isClose(mainWindow.frame, side) }) else {
      return .fail("ctrl+alt+shift+cmd+left: \(describe(sideWindow.frame)) \(describe(mainWindow.frame))")
    }
    press("ctrl+alt+shift+cmd+right")
    press("ctrl+alt+shift+left")
    let isRestored = waitFor {
      isClose(sideWindow.frame, side) && isClose(mainWindow.frame, main) && focusedCell() == "1/main"
    }
    return isRestored ? .pass : .fail("swap back: focus \(focusedCell() ?? "none") \(dumpState())")
  }

  /// A closed window leaves the engine state, after its close animation ends.
  func windowClose() -> Outcome {
    // The header close button (M8) presses the AX close button of the active window.
    let sideHeader = CGRect(x: side.minX, y: mainHeader.minY, width: side.width, height: mainHeader.height)
    let textEditIDs = Set(windows(of: textEdit).compactMap(\.windowID))
    let target = [("1/main", mainHeader), ("1/side", sideHeader)].lazy.compactMap { cell, header in
      activeWindow(of: cell).flatMap { textEditIDs.contains($0) ? ($0, header) : nil }
    }.first
    guard let (id, header) = target else {
      return .fail("no TextEdit window is the active tab of a cell")
    }
    click(at: windowControl(0, in: header))
    let isGone = waitFor(timeout: 3) { !dumpState().values.contains { $0.contains(id) } }
    return isGone ? .pass : .fail("window \(id) still in state \(dumpState())")
  }

  /// Finder "New Tab" gives a new window ID at the same frame; it takes the slot of the old tab.
  func nativeTab() -> Outcome {
    guard osascript("tell application \"Finder\" to if (count Finder windows) > 0 then error 1") == 0 else {
      return .skip("Finder has open windows, and Gridlock would move them")
    }
    osascript("tell application \"Finder\"\nactivate\nmake new Finder window\nend tell")
    defer { osascript("tell application \"Finder\" to close every Finder window") }
    guard waitFor({ windows(of: finder).count == 1 }), let first = windows(of: finder).first?.windowID else {
      return .fail("Finder did not open a window")
    }
    guard waitFor({ dumpState().values.contains { $0.contains(first) } }) else {
      return .fail("Finder window \(first) was not placed")
    }
    let app = NSRunningApplication.runningApplications(withBundleIdentifier: finder).first
    guard let pid = app?.processIdentifier,
      AXElement.application(pid: pid).menuItem(path: ["File", "New Tab"])?.press() == .success
    else {
      return .fail("cannot press File > New Tab")
    }
    let isReplaced = waitFor(timeout: 3) {
      let cells = dumpState().values
      return cells.contains { $0.contains(first) } == false
        && cells.contains { $0.contains { $0 != first && windowExists($0) && isFinder($0) } }
    }
    return isReplaced ? .pass : .fail("state \(dumpState())")
  }

  /// On another Space the engine ignores moves; on return it snaps moved windows back.
  func spaceSwitch() -> Outcome {
    guard let window = windows(of: textEdit).first, let id = window.windowID else {
      return .fail("no TextEdit window")
    }
    let primary = NSScreen.screens[0].frame
    CGWarpMouseCursorPosition(CGPoint(x: primary.midX, y: primary.midY))
    osascript("tell application \"TextEdit\" to activate")
    pause(0.3)
    // Try the Space to the right, then the one to the left.
    let away = [("ctrl+right", "ctrl+left"), ("ctrl+left", "ctrl+right")].first { chords in
      press(chords.0)
      return waitFor(timeout: 2) { !onscreenWindowIDs().contains(id) }
    }
    guard let away else {
      return .skip("no other Space on the primary display, or the Control-Arrow shortcut is off")
    }
    pause(1)
    window.setFrame(elsewhere)
    pause(1)
    let whileAway = window.frame
    press(away.1)
    guard waitFor({ onscreenWindowIDs().contains(id) }) else {
      return .fail("did not return to the managed Space")
    }
    guard isClose(whileAway, elsewhere) else {
      return .fail("engine moved the window while its Space was hidden: \(describe(whileAway))")
    }
    return waitFor { isClose(window.frame, main) } ? .pass : .fail("after return \(describe(window.frame))")
  }
}

private func isFinder(_ id: WindowID) -> Bool {
  windows(of: finder).contains { $0.windowID == id }
}

// MARK: Run

@MainActor
private func run() throws -> Bool {
  guard let path = CommandLine.arguments.dropFirst().first else {
    throw FixtureError(description: "usage: GridlockIntegration <path to Gridlock.app>")
  }
  guard isAccessibilityTrusted(prompt: false) else {
    throw FixtureError(description: "grant Accessibility to this terminal first")
  }
  guard windows(of: textEdit).isEmpty else {
    throw FixtureError(
      description: "close all TextEdit windows first; the fixture closes its windows unsaved")
  }
  let running = NSRunningApplication.runningApplications(withBundleIdentifier: gridlockID)
  for app in running {
    app.terminate()
  }
  guard waitFor(timeout: 5, { running.allSatisfy(\.isTerminated) }) else {
    throw FixtureError(description: "Gridlock did not quit")
  }
  // The fixture runs with its own config and a fresh state.json, and puts the user's files back.
  let savedConfig = try? Data(contentsOf: configURL)
  let savedState = try? Data(contentsOf: stateURL)
  try? FileManager.default.removeItem(at: stateURL)
  writeConfig(baseConfig)
  let defaults = UserDefaults(suiteName: "com.duckrubberduck.gridlock")
  let savedManaged = defaults?.object(forKey: "managedApps")
  // iCloud sync would send the fixture config to the user's other Macs.
  let savedSync = defaults?.object(forKey: "iCloudConfigSync")
  defaults?.set(false, forKey: "iCloudConfigSync")
  // Finder joins only when it has no windows, so the fixture never tiles the user's Finder windows.
  let managed = windows(of: finder).isEmpty ? [textEdit, finder] : [textEdit]
  defaults?.set(managed, forKey: "managedApps")
  // The welcome window would hold the engine back until a click.
  defaults?.set(true, forKey: "hasCompletedOnboarding")
  defer {
    osascript("tell application \"TextEdit\" to close every window saving no")
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: gridlockID)
    for app in running {
      app.terminate()
    }
    _ = waitFor(timeout: 5) { running.allSatisfy(\.isTerminated) }
    defaults?.set(savedManaged, forKey: "managedApps")
    defaults?.set(savedSync, forKey: "iCloudConfigSync")
    restoreFile(configURL, savedConfig)
    restoreFile(stateURL, savedState)
  }

  guard let display = currentDisplays().first else {
    throw FixtureError(description: "no display")
  }
  let frames = LayoutFrames(layout: try parseLayout(layoutSource), display: display.frame, settings: settings)
  guard let main = frames.cells["main"]?.window, let side = frames.cells["side"]?.window,
    let zoom = frames.expanded("main", mode: .zoom)?.window, let mainHeader = frames.cells["main"]?.header
  else {
    throw FixtureError(description: "layout has no main and side cells")
  }
  let fixture = Fixture(
    appURL: URL(filePath: path), main: main, side: side, zoom: zoom, mainHeader: mainHeader,
    display: display.frame)
  let checks: [(String, () -> Outcome)] = [
    ("placement at start", fixture.placementAtStart),
    ("header panel, tabs, and tab click", fixture.header),
    ("header minimize and zoom buttons", fixture.headerWindowButtons),
    ("snap-back after an app move", fixture.snapBack),
    ("drag waits for mouse up", fixture.dragWaitsForMouseUp),
    ("move, focus, zoom commands", fixture.commands),
    ("hotkeys", fixture.hotkeys),
    ("mouse drops: window, tab, header", fixture.mouseDrops),
    ("divider drag", fixture.dividerDrag),
    ("Space switch suspends and reconciles", fixture.spaceSwitch),
    ("window close leaves the state", fixture.windowClose),
    ("native tab takes the slot", fixture.nativeTab),
    ("workspace switch parks and returns", fixture.workspaceSwitch),
    ("send to workspace", fixture.sendToWorkspace),
    ("config hot reload", fixture.hotReload),
    ("invalid config keeps the last valid one", fixture.invalidConfig),
    ("split persists across restart and reload", fixture.layoutEditPersists),
    ("quit restores parked windows", fixture.quitRestores),
    ("kill -9 then startup recovery", fixture.crashRecovery),
    ("restore all windows", fixture.restoreAll),
  ]
  var isPassing = true
  for (name, check) in checks {
    switch check() {
    case .pass:
      print("PASS  \(name)")
    case .skip(let reason):
      print("SKIP  \(name): \(reason)")
    case .fail(let reason):
      print("FAIL  \(name): \(reason)")
      isPassing = false
    }
  }
  return isPassing
}

do {
  exit(try run() ? 0 : 1)
} catch {
  print("error: \(error)")
  exit(2)
}
