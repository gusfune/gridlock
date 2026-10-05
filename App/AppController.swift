// AI-generated (Claude, Gridlock M2): menu-bar controller that runs the engine.
import AppKit
import GridlockAX
import GridlockCore
import GridlockEngine
import GridlockHotkeys

/// Owns the status item, the engine, the window tracker, and the Space sentinels.
///
/// Until M6 adds the TOML config, the layout and rules come from user defaults:
/// `defaults write dev.gridlock.Gridlock layout 'h(0.6, cell:main, cell:side)'` and
/// `defaults write dev.gridlock.Gridlock rules -array 'com.tinyspeck.slackmacgap=side'`.
/// Each display gets one workspace with that layout.
/// `defaults write dev.gridlock.Gridlock managedApps -array com.apple.TextEdit` limits management
/// to the listed apps, for safe manual tests. Without the key, Gridlock manages all regular apps.
/// `defaults write dev.gridlock.Gridlock hotkeys -dict 'ctrl+alt+tab' none 'ctrl+cmd+z' expand:zoom`
/// overrides the default keymap. `none` removes a binding.
@MainActor
final class AppController: NSObject {
  /// Name of the distributed notification that sends a command. The object is the command text.
  /// `scripts/probe.swift` sends it, and the integration tests use it.
  static let commandNotification = Notification.Name("dev.gridlock.command")
  private static let defaultLayout = "h(0.6, cell:main, cell:side)"

  private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private let permissionItem = NSMenuItem(title: "Accessibility: checking", action: nil, keyEquivalent: "")
  private let sentinels = SpaceSentinels()
  private var engine: Engine?
  private var tracker: WindowTracker?
  private var overlay: HeaderOverlay?
  private var hotkeys: HotkeyCenter?

  /// Builds the menu and starts the engine once the Accessibility grant exists.
  func start() {
    statusItem.button?.image = NSImage(
      systemSymbolName: "square.grid.2x2", accessibilityDescription: "Gridlock")
    statusItem.menu = makeMenu()
    sentinels.install()
    let center = NSWorkspace.shared.notificationCenter
    center.addObserver(
      self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil
    )
    center.addObserver(
      self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification,
      object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification,
      object: nil)
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(commandReceived(_:)), name: Self.commandNotification, object: nil)
    gridlockLog("gridlock: started, pid \(ProcessInfo.processInfo.processIdentifier)")
    Task { await waitForPermission() }
  }

  private func waitForPermission() async {
    var isTrusted = isAccessibilityTrusted(prompt: true)
    while !isTrusted {
      permissionItem.title = "Accessibility: missing (grant in System Settings)"
      try? await Task.sleep(for: .seconds(2))
      isTrusted = isAccessibilityTrusted(prompt: false)
    }
    permissionItem.title = "Accessibility: granted"
    startEngine()
  }

  private func startEngine() {
    let state: State
    do {
      state = try makeState()
    } catch {
      gridlockLog("gridlock: invalid layout or rules, engine not started: \(error)")
      permissionItem.title = "Config error: see log"
      return
    }
    let backend = AXWindowBackend()
    let engine = Engine(state: state, backend: backend, log: gridlockLog)
    let managedApps = UserDefaults.standard.stringArray(forKey: "managedApps").map(Set.init)
    let tracker = WindowTracker(engine: engine, backend: backend, log: gridlockLog) { bundleID in
      managedApps?.contains(bundleID) ?? true
    }
    let overlay = HeaderOverlay { [weak engine] event in engine?.send(event) }
    engine.onChange = { [weak engine, weak overlay] in
      engine.map { overlay?.update($0.headers) }
    }
    self.engine = engine
    self.tracker = tracker
    self.overlay = overlay
    engine.start()
    startHotkeys(engine)
    spaceChanged()
    tracker.start()
    gridlockLog("gridlock: engine started on \(state.displays.count) display(s)")
  }

  /// Registers the default keymap with the `hotkeys` overrides. A bad override keeps the defaults.
  private func startHotkeys(_ engine: Engine) {
    let overrides = UserDefaults.standard.dictionary(forKey: "hotkeys") as? [String: String] ?? [:]
    let keymap: [KeyChord: Event]
    do {
      keymap = try parseKeymap(defaultKeymap, overrides: overrides)
    } catch {
      gridlockLog("hotkeys: invalid override, using defaults: \(error)")
      keymap = (try? parseKeymap(defaultKeymap)) ?? [:]
    }
    let center = HotkeyCenter { [weak engine] event in
      gridlockLog("hotkey: \(event)")
      engine?.send(event)
    }
    let failed = center.register(keymap)
    if !failed.isEmpty {
      gridlockLog("hotkeys: taken by another app: \(failed.map(\.description).sorted())")
    }
    gridlockLog("hotkeys: \(keymap.count - failed.count) registered")
    // Carbon does not report a chord that another app holds, so both apps act on it.
    if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.crowdcafe.windowmagnet").isEmpty {
      gridlockLog("hotkeys: Magnet is running and shares the ctrl+alt chords; turn off its shortcuts")
    }
    hotkeys = center
  }

  /// Builds the initial state from user defaults. See the type documentation.
  private func makeState() throws -> State {
    let defaults = UserDefaults.standard
    let layout = try parseLayout(defaults.string(forKey: "layout") ?? Self.defaultLayout)
    let rules = try (defaults.stringArray(forKey: "rules") ?? []).map { entry in
      let parts = entry.split(separator: "=", maxSplits: 1).map(String.init)
      guard parts.count == 2 else {
        throw RuleError.invalidTitlePattern(entry)
      }
      return parts[1] == "float"
        ? try Rule(app: parts[0], target: .float)
        : try Rule(app: parts[0], target: .cell(workspace: nil, cell: parts[1]))
    }
    let displays = currentDisplays()
    let workspaces = displays.enumerated().map { index, display in
      Workspace(name: "\(index + 1)", display: display.id, layout: layout)
    }
    return State(
      settings: FrameSettings(gap: 8, headerHeight: 24), displays: displays, workspaces: workspaces,
      rules: rules)
  }

  // MARK: Notifications

  @objc private func spaceChanged() {
    for (display, isSuspended) in sentinels.suspendedDisplays() {
      engine?.setSuspended(display, isSuspended)
    }
  }

  /// An activated app brings its windows above the header panels.
  @objc private func appActivated() {
    overlay?.scheduleReorder()
  }

  @objc private func screensChanged() {
    // Display remapping comes in M5. Until then the engine keeps the frames from start.
    gridlockLog("gridlock: display configuration changed; restart Gridlock to use the new displays")
  }

  @objc private func commandReceived(_ note: Notification) {
    let text = (note.object as? String) ?? ""
    guard let engine else {
      gridlockLog("command: engine not running, ignored \(text)")
      return
    }
    if text == "dump" {
      dump(engine)
      return
    }
    guard let event = parseCommand(text) else {
      gridlockLog("command: unknown \(text)")
      return
    }
    gridlockLog("command: \(text)")
    engine.send(event)
  }

  // MARK: Menu

  private func makeMenu() -> NSMenu {
    let menu = NSMenu()
    menu.addItem(permissionItem)
    menu.addItem(.separator())
    menu.addItem(item("Dump state to log", #selector(dumpFromMenu)))
    menu.addItem(item("Open log", #selector(openLog)))
    menu.addItem(.separator())
    menu.addItem(item("Quit Gridlock", #selector(quit)))
    return menu
  }

  private func item(_ title: String, _ action: Selector) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    return item
  }

  @objc private func dumpFromMenu() {
    engine.map(dump)
  }

  @objc private func openLog() {
    NSWorkspace.shared.open(logURL)
  }

  @objc private func quit() {
    hotkeys?.unregisterAll()
    tracker?.stop()
    NSApp.terminate(nil)
  }

  private func dump(_ engine: Engine) {
    let state = engine.state
    gridlockLog("dump: focus \(state.focus.map { "\($0.workspace)/\($0.cell)" } ?? "none")")
    for workspace in state.workspaces {
      for id in workspace.layout.cellIDs {
        let contents = workspace.cells[id] ?? CellContents()
        gridlockLog(
          "dump: \(workspace.name)/\(id) windows \(contents.windows) active \(contents.active.map(String.init) ?? "none")"
        )
      }
    }
    for header in engine.headers {
      let frame = header.frame
      gridlockLog(
        "dump: header \(header.cell.workspace)/\(header.cell.cell) at \(Int(frame.minX)),\(Int(frame.minY)),\(Int(frame.width)),\(Int(frame.height)) tabs \(header.tabs.map(\.title)) active \(header.activeIndex)"
      )
    }
  }
}
