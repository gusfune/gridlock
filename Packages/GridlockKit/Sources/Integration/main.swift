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
private let elsewhere = CGRect(x: 200, y: 200, width: 500, height: 400)
private let logURL = FileManager.default.homeDirectoryForCurrentUser
  .appending(path: "Library/Logs/Gridlock/gridlock.log")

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
    Notification.Name("dev.gridlock.command"), object: command, userInfo: nil, deliverImmediately: true)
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

/// Sends `dump` and returns the windows per cell, keyed by `workspace/cell`.
private func dumpState() -> [String: [WindowID]] {
  let start = (try? FileManager.default.attributesOfItem(atPath: logURL.path)[.size] as? Int) ?? 0
  send("dump")
  pause(0.5)
  guard let data = try? Data(contentsOf: logURL), data.count > start else {
    return [:]
  }
  let text = String(decoding: data[start...], as: UTF8.self)
  var cells: [String: [WindowID]] = [:]
  for line in text.split(separator: "\n") {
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

private func mouse(_ type: CGEventType, at point: CGPoint) {
  CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
    .post(tap: .cghidEventTap)
}

/// Switches Spaces like Control-Arrow on a real keyboard. The symbolic hotkey only fires with a
/// separate Control key-down and the fn and numeric-pad flags that arrow keys carry.
private func switchSpace(arrow: CGKeyCode) {
  let source = CGEventSource(stateID: .hidSystemState)
  let control: CGKeyCode = 59
  let arrowFlags: CGEventFlags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
  for (code, isDown, flags) in [
    (control, true, CGEventFlags.maskControl), (arrow, true, arrowFlags), (arrow, false, arrowFlags),
    (control, false, []),
  ] {
    let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown)
    event?.flags = flags
    event?.post(tap: .cghidEventTap)
  }
}

// MARK: Checks

private struct Fixture {
  let appURL: URL
  let main: CGRect
  let side: CGRect
  let zoom: CGRect

  /// Two TextEdit windows open before Gridlock starts. Both go to the focused cell as tabs.
  func placementAtStart() -> Outcome {
    osascript("tell application \"TextEdit\"\nactivate\nmake new document\nmake new document\nend tell")
    guard waitFor({ windows(of: textEdit).count == 2 }) else {
      return .fail("TextEdit did not open two windows")
    }
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/open")
    process.arguments = [appURL.path]
    try? process.run()
    process.waitUntilExit()
    let isPlaced = waitFor(timeout: 6) { windows(of: textEdit).allSatisfy { isClose($0.frame, main) } }
    return isPlaced ? .pass : .fail("frames \(windows(of: textEdit).map { describe($0.frame) })")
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
    mouse(.mouseMoved, at: start)
    pause(0.2)
    mouse(.leftMouseDown, at: start)
    for step in 1...12 {
      let fraction = CGFloat(step) / 12
      mouse(
        .leftMouseDragged, at: CGPoint(x: start.x + offset.x * fraction, y: start.y + offset.y * fraction))
      pause(0.03)
    }
    pause(1)
    let held = window.frame
    mouse(.leftMouseUp, at: CGPoint(x: start.x + offset.x, y: start.y + offset.y))
    // The window lags a synthetic drag by about 20 pt, so half the offset proves it followed.
    guard let held, held.minX - frame.minX > offset.x / 2 else {
      return .fail("window did not follow the drag: \(describe(held))")
    }
    return waitFor { isClose(window.frame, main) } ? .pass : .fail("after mouse up \(describe(window.frame))")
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

  /// A closed window leaves the engine state, after its close animation ends.
  func windowClose() -> Outcome {
    guard let window = windows(of: textEdit).first, let id = window.windowID else {
      return .fail("no TextEdit window")
    }
    osascript("tell application \"TextEdit\" to close front window saving no")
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
    // Try the Space to the right, then the one to the left. Arrow key codes: 124 right, 123 left.
    let away = [(CGKeyCode(124), CGKeyCode(123)), (123, 124)].first { arrows in
      switchSpace(arrow: arrows.0)
      return waitFor(timeout: 2) { !onscreenWindowIDs().contains(id) }
    }
    guard let away else {
      return .skip("no other Space on the primary display, or the Control-Arrow shortcut is off")
    }
    pause(1)
    window.setFrame(elsewhere)
    pause(1)
    let whileAway = window.frame
    switchSpace(arrow: away.1)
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
  for app in NSRunningApplication.runningApplications(withBundleIdentifier: "dev.gridlock.Gridlock") {
    app.terminate()
  }
  let defaults = UserDefaults(suiteName: "dev.gridlock.Gridlock")
  let saved = (defaults?.object(forKey: "layout"), defaults?.object(forKey: "managedApps"))
  defaults?.set(layoutSource, forKey: "layout")
  defaults?.set([textEdit, finder], forKey: "managedApps")
  defer {
    osascript("tell application \"TextEdit\" to close every window saving no")
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: "dev.gridlock.Gridlock") {
      app.terminate()
    }
    defaults?.set(saved.0, forKey: "layout")
    defaults?.set(saved.1, forKey: "managedApps")
  }

  guard let display = currentDisplays().first else {
    throw FixtureError(description: "no display")
  }
  let frames = LayoutFrames(layout: try parseLayout(layoutSource), display: display.frame, settings: settings)
  guard let main = frames.cells["main"]?.window, let side = frames.cells["side"]?.window,
    let zoom = frames.expanded("main", mode: .zoom)?.window
  else {
    throw FixtureError(description: "layout has no main and side cells")
  }
  let fixture = Fixture(appURL: URL(filePath: path), main: main, side: side, zoom: zoom)
  let checks: [(String, () -> Outcome)] = [
    ("placement at start", fixture.placementAtStart),
    ("snap-back after an app move", fixture.snapBack),
    ("drag waits for mouse up", fixture.dragWaitsForMouseUp),
    ("move, focus, zoom commands", fixture.commands),
    ("Space switch suspends and reconciles", fixture.spaceSwitch),
    ("window close leaves the state", fixture.windowClose),
    ("native tab takes the slot", fixture.nativeTab),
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
