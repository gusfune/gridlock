// AI-generated (Claude, Gridlock native Spaces): macOS Spaces through read-only SkyLight calls and
// simulated input (PLAN.md "Native Spaces"). The Amethyst method moves a window to another Space:
// hold its title bar with a synthetic mouse press, then switch the Space.
import AppKit
import GridlockAX
import GridlockCore
import GridlockEngine

/// Implements `SpaceDriver` for the engine. It only reads Space state from the window server. Every
/// change goes through the Mission Control shortcuts, so it works with SIP on.
@MainActor
final class SpaceControl: SpaceDriver {
  private typealias MainConnection = @convention(c) () -> Int32
  private typealias CopyDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
  private typealias CopySpacesForWindows = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

  /// The Space types in `CGSCopyManagedDisplaySpaces`. Type 0 is a user Space; 4 is full screen.
  private static let userSpaceType = 0
  /// All Space kinds for `CGSCopySpacesForWindows`.
  private static let allSpacesMask: Int32 = 7
  /// How long one Space step may take before the switch gives up.
  private static let stepTimeout = Duration.seconds(2)

  private let connection: Int32
  private let copyDisplaySpaces: CopyDisplaySpaces
  private let copySpacesForWindows: CopySpacesForWindows
  private let log: (String) -> Void

  /// Every Space of each display in Mission Control order, full-screen Spaces included. Navigation
  /// steps through this order, and the workspace mapping uses only the user Spaces.
  private var nativeOrder: [DisplayID: [SpaceID]] = [:]
  /// Space switches that wait for the running one, at most one per display. A new request for a
  /// display replaces its queued one, so rapid commands end on the last target.
  private var queue: [(display: DisplayID, index: Int, completion: @MainActor () -> Void)] = []
  private var isSwitching = false
  /// Releases the mouse of the running carry and puts the cursor back. Runs once.
  private var releaseCarry: (() -> Void)?

  /// Loads the SkyLight symbols. Returns `nil` when one is missing, so the app falls back to parked
  /// mode.
  static func make(log: @escaping (String) -> Void) -> SpaceControl? {
    let handle = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
    guard let main = dlsym(handle, "CGSMainConnectionID"),
      let displays = dlsym(handle, "CGSCopyManagedDisplaySpaces"),
      let windows = dlsym(handle, "CGSCopySpacesForWindows")
    else {
      log("spaces: SkyLight symbols missing")
      return nil
    }
    return SpaceControl(
      connection: unsafeBitCast(main, to: MainConnection.self)(),
      copyDisplaySpaces: unsafeBitCast(displays, to: CopyDisplaySpaces.self),
      copySpacesForWindows: unsafeBitCast(windows, to: CopySpacesForWindows.self), log: log)
  }

  private init(
    connection: Int32, copyDisplaySpaces: @escaping CopyDisplaySpaces,
    copySpacesForWindows: @escaping CopySpacesForWindows, log: @escaping (String) -> Void
  ) {
    self.connection = connection
    self.copyDisplaySpaces = copyDisplaySpaces
    self.copySpacesForWindows = copySpacesForWindows
    self.log = log
  }

  // MARK: Reads

  func layout() -> SpaceLayout {
    let entries = copyDisplaySpaces(connection)?.takeRetainedValue() as? [[String: Any]] ?? []
    let connected = NSScreen.screens.map(displayID(of:))
    var order: [DisplayID: [SpaceID]] = [:]
    var displays: [DisplayID: SpaceLayout.Spaces] = [:]
    for entry in entries {
      let spaces = entry["Spaces"] as? [[String: Any]] ?? []
      let all = spaces.compactMap(Self.spaceID)
      let user = spaces.filter { ($0["type"] as? Int) == Self.userSpaceType }.compactMap(Self.spaceID)
      guard let current = (entry["Current Space"] as? [String: Any]).flatMap(Self.spaceID) else {
        continue
      }
      // With shared Spaces, the one entry is named "Main" and covers every display.
      let identifier = entry["Display Identifier"] as? String ?? ""
      let ids = connected.contains(identifier) ? [identifier] : connected
      for id in ids where displays[id] == nil || ids.count == 1 {
        displays[id] = SpaceLayout.Spaces(user: user, current: current)
        order[id] = all
      }
    }
    nativeOrder = order
    return SpaceLayout(displays: displays)
  }

  /// One call per window: the call returns the union of the Spaces of all windows it gets.
  func spaces(of windows: [WindowID]) -> [WindowID: SpaceID] {
    let shown = Set(layout().displays.values.map(\.current))
    return windows.reduce(into: [:]) { result, window in
      let ids = [NSNumber(value: window)] as CFArray
      let spaces =
        (copySpacesForWindows(connection, Self.allSpacesMask, ids)?.takeRetainedValue() as? [NSNumber] ?? [])
        .map(\.uint64Value)
      // A window on every Space (sticky) reports the shown one.
      if let space = spaces.first(where: shown.contains) ?? spaces.first {
        result[window] = space
      }
    }
  }

  private static func spaceID(_ entry: [String: Any]) -> SpaceID? {
    (entry["ManagedSpaceID"] as? NSNumber)?.uint64Value ?? (entry["id64"] as? NSNumber)?.uint64Value
  }

  // MARK: Switching

  func show(display: DisplayID, index: Int) {
    show(display: display, index: index) {}
  }

  /// Queues a switch of `display` to its user Space `index`. `completion` runs when the switch
  /// ends, reached or not.
  private func show(display: DisplayID, index: Int, completion: @escaping @MainActor () -> Void) {
    if let queued = queue.firstIndex(where: { $0.display == display }) {
      let replaced = queue.remove(at: queued)
      replaced.completion()
    }
    queue.append((display, index, completion))
    guard !isSwitching else {
      return
    }
    isSwitching = true
    Task { @MainActor [weak self] in
      while let self, !self.queue.isEmpty {
        let request = self.queue.removeFirst()
        await self.step(display: request.display, to: request.index)
        request.completion()
      }
      self?.isSwitching = false
    }
  }

  /// Steps `display` one Space at a time with the Mission Control shortcuts until it shows user
  /// Space `index`. Each step waits until the current Space changes, so a step through a
  /// full-screen Space also counts.
  private func step(display: DisplayID, to index: Int) async {
    guard let target = layout().displays[display]?.user[safe: index] else {
      log("spaces: display \(display) has no Space \(index + 1)")
      return
    }
    let shortcuts = MissionControlShortcuts.read()
    for _ in 0..<32 {
      guard let current = layout().displays[display]?.current, current != target else {
        return
      }
      let order = nativeOrder[display] ?? []
      guard let from = order.firstIndex(of: current), let to = order.firstIndex(of: target) else {
        log("spaces: Space \(target) is not in the order of display \(display)")
        return
      }
      guard let chord = to > from ? shortcuts.right : shortcuts.left else {
        log("spaces: the Mission Control \"Move \(to > from ? "right" : "left") a space\" shortcut is off")
        return
      }
      withCursor(on: display) { post(chord) }
      guard await waitForChange(of: display, from: current) else {
        log("spaces: display \(display) did not leave Space \(current)")
        return
      }
    }
  }

  /// Polls until `display` shows a Space other than `space`, up to `stepTimeout`.
  private func waitForChange(of display: DisplayID, from space: SpaceID) async -> Bool {
    let deadline = ContinuousClock.now + Self.stepTimeout
    while ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(50))
      if layout().displays[display]?.current != space {
        return true
      }
    }
    return false
  }

  /// Runs `body` with the cursor on `display`, because the shortcut switches the Space of the
  /// display under the cursor. A cursor already there stays.
  private func withCursor(on display: DisplayID, _ body: () -> Void) {
    guard let screen = NSScreen.screens.first(where: { displayID(of: $0) == display }),
      let cursor = CGEvent(source: nil)?.location
    else {
      body()
      return
    }
    let frame = flipVertical(screen.frame, primaryHeight: NSScreen.screens.first?.frame.height ?? 0)
    guard !frame.contains(cursor), releaseCarry == nil else {
      body()
      return
    }
    CGWarpMouseCursorPosition(CGPoint(x: frame.midX, y: frame.midY))
    body()
    CGWarpMouseCursorPosition(cursor)
  }

  // MARK: Carry

  func carry(
    _ window: WindowID, grab: CGPoint, display: DisplayID, index: Int,
    completion: @escaping @MainActor @Sendable () -> Void
  ) {
    cancelCarry()
    let cursor = CGEvent(source: nil)?.location
    let source = CGEventSource(stateID: .hidSystemState)
    func mouse(_ type: CGEventType, at point: CGPoint) {
      CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
        .post(tap: .cghidEventTap)
    }
    mouse(.leftMouseDown, at: grab)
    mouse(.leftMouseDragged, at: CGPoint(x: grab.x + 1, y: grab.y))
    var isReleased = false
    releaseCarry = {
      guard !isReleased else {
        return
      }
      isReleased = true
      mouse(.leftMouseUp, at: CGPoint(x: grab.x + 1, y: grab.y))
      if let cursor {
        CGWarpMouseCursorPosition(cursor)
      }
    }
    log("spaces: carry window \(window) to Space \(index + 1) of display \(display)")
    show(display: display, index: index) { [weak self] in
      // The window server needs a moment to put the held window on the new Space.
      Task { @MainActor [weak self] in
        try? await Task.sleep(for: .milliseconds(100))
        self?.cancelCarry()
        completion()
      }
    }
  }

  func cancelCarry() {
    releaseCarry?()
    releaseCarry = nil
  }
}

/// The Mission Control "Move left/right a space" chords from `com.apple.symbolichotkeys`.
private struct MissionControlShortcuts {
  struct Chord {
    let keyCode: CGKeyCode
    let flags: CGEventFlags
  }

  /// IDs 79 and 81. IDs 80 and 82 are the same moves with Shift added.
  let left: Chord?
  let right: Chord?

  static func read() -> MissionControlShortcuts {
    let keys =
      UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys") ?? [:]
    func chord(_ id: Int, fallback: CGKeyCode) -> Chord? {
      guard let entry = keys["\(id)"] as? [String: Any] else {
        // A missing entry means the macOS default: Control plus an arrow, on.
        return Chord(keyCode: fallback, flags: [.maskControl, .maskSecondaryFn, .maskNumericPad])
      }
      guard (entry["enabled"] as? Bool) ?? false,
        let parameters = (entry["value"] as? [String: Any])?["parameters"] as? [Int], parameters.count == 3
      else {
        return nil
      }
      return Chord(keyCode: CGKeyCode(parameters[1]), flags: CGEventFlags(rawValue: UInt64(parameters[2])))
    }
    return MissionControlShortcuts(left: chord(79, fallback: 123), right: chord(81, fallback: 124))
  }
}

/// Presses `chord` like a real keyboard. The Space shortcuts fire only with separate modifier
/// key-down events (copied from `press` in Integration/main.swift).
private func post(_ chord: MissionControlShortcuts.Chord) {
  let modifierKeys: [(CGEventFlags, CGKeyCode)] = [
    (.maskControl, 59), (.maskAlternate, 58), (.maskShift, 56), (.maskCommand, 55),
  ].filter { chord.flags.contains($0.0) }
  let source = CGEventSource(stateID: .hidSystemState)
  func key(_ code: CGKeyCode, _ isDown: Bool, _ flags: CGEventFlags) {
    let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown)
    event?.flags = flags
    event?.post(tap: .cghidEventTap)
  }
  var held = CGEventFlags()
  for (flag, code) in modifierKeys {
    held.insert(flag)
    key(code, true, held)
  }
  key(chord.keyCode, true, chord.flags)
  key(chord.keyCode, false, chord.flags)
  for (flag, code) in modifierKeys.reversed() {
    held.remove(flag)
    key(code, false, held)
  }
}

extension Array {
  fileprivate subscript(safe index: Int) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}
