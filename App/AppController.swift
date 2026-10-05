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
/// Each display gets `workspacesPerDisplay` workspaces (default 3) with that layout, numbered from
/// 1 across the displays: `defaults write dev.gridlock.Gridlock workspacesPerDisplay -int 2`.
/// `Gridlock --restore` brings back every window that Gridlock hid, then exits.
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
  /// The longest wait for apps to take back their windows when Gridlock quits.
  private static let quitTimeout = Duration.seconds(3)

  private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private let permissionItem = NSMenuItem(title: "Accessibility: checking", action: nil, keyEquivalent: "")
  private let hiddenItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
  private let sentinels = SpaceSentinels()
  private let store = HideStore()
  private var terminationSignal: DispatchSourceSignal?
  private var isTerminationReplied = false
  private var layout: Layout?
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
    // `kill` (SIGTERM) quits in order too, so parked windows come back.
    signal(SIGTERM, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    // `terminate` waits for the restore in a nested run loop. Inside this main-queue block, that loop
    // could not run the main-queue completions, so the call goes through the run loop instead.
    source.setEventHandler { RunLoop.main.perform { NSApp.terminate(nil) } }
    source.resume()
    terminationSignal = source
    gridlockLog("gridlock: started, pid \(ProcessInfo.processInfo.processIdentifier)")
    Task { await waitForPermission() }
  }

  /// `--restore`: a running Gridlock restores its windows. Without one, the records in `state.json`
  /// are restored here. Then this process exits.
  func restoreFromCommandLine() {
    let others = NSRunningApplication.runningApplications(
      withBundleIdentifier: Bundle.main.bundleIdentifier ?? ""
    )
    .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    guard others.isEmpty else {
      DistributedNotificationCenter.default().postNotificationName(
        Self.commandNotification, object: "restore", deliverImmediately: true)
      exit(0)
    }
    guard isAccessibilityTrusted(prompt: false) else {
      print("gridlock: Accessibility permission is missing")
      exit(1)
    }
    recover(store.load(), mode: .everything) { [store] left in
      store.leftovers = left
      gridlockLog("gridlock: --restore done")
      exit(0)
    }
  }

  private func waitForPermission() async {
    var isTrusted = isAccessibilityTrusted(prompt: true)
    while !isTrusted {
      permissionItem.title = "Accessibility: missing (grant in System Settings)"
      try? await Task.sleep(for: .seconds(2))
      isTrusted = isAccessibilityTrusted(prompt: false)
    }
    permissionItem.title = "Accessibility: granted"
    recover(store.load(), mode: .unparkOnly) { [weak self] left in
      self?.store.leftovers = left
      self?.updateHiddenMenu()
      self?.startEngine()
    }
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
    let overlay = HeaderOverlay(engine: engine)
    engine.onChange = { [weak overlay] in overlay?.update() }
    engine.onHide = { [store] in store.save($0) }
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
    self.layout = layout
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
    let workspaces = makeWorkspaces(for: displays, startingAt: 1, layout: layout)
    return State(
      settings: FrameSettings(gap: 8, headerHeight: 24), displays: displays, workspaces: workspaces,
      rules: rules)
  }

  /// `workspacesPerDisplay` workspaces per display, numbered from `first`. The first one of each
  /// display is active at start.
  private func makeWorkspaces(for displays: [Display], startingAt first: Int, layout: Layout) -> [Workspace] {
    let count = max(1, UserDefaults.standard.integer(forKey: "workspacesPerDisplay").nonZero ?? 3)
    return displays.enumerated().flatMap { index, display in
      (0..<count).map { offset in
        Workspace(name: "\(first + index * count + offset)", display: display.id, layout: layout)
      }
    }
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

  /// Remaps workspaces: a new display gets new workspaces, the workspaces of a removed display
  /// move to the primary display, and they go back when it returns.
  @objc private func screensChanged() {
    guard let engine, engine.isManaging, let layout else {
      return
    }
    let displays = currentDisplays()
    let homes = Set(engine.state.workspaces.map(\.home))
    let next = (engine.state.workspaces.compactMap { Int($0.name) }.max() ?? 0) + 1
    let added = makeWorkspaces(
      for: displays.filter { !homes.contains($0.id) }, startingAt: next, layout: layout)
    gridlockLog("gridlock: \(displays.count) display(s), \(added.count) new workspace(s)")
    engine.send(.displaysChanged(displays, added: added))
    sentinels.install()
    spaceChanged()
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
    if text == "restore" {
      restoreAllWindows()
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
    menu.addItem(item("Restore all windows", #selector(restoreAllWindows)))
    menu.addItem(hiddenItem)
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
    NSApp.terminate(nil)
  }

  /// Brings back every hidden window and turns management off until the next launch.
  @objc private func restoreAllWindows() {
    gridlockLog("gridlock: restore all windows")
    stopManaging {}
    let leftovers = store.leftovers
    recover(leftovers, mode: .everything) { [weak self] _ in
      self?.store.leftovers = []
      self?.updateHiddenMenu()
    }
    permissionItem.title = "Management off: all windows restored. Relaunch to manage."
  }

  /// Stops input, then unhides every hidden window.
  private func stopManaging(completion: @escaping @MainActor () -> Void) {
    hotkeys?.unregisterAll()
    tracker?.stop()
    guard let engine else {
      completion()
      return
    }
    engine.restoreAll(completion: completion)
  }

  /// "Hidden by Gridlock before restart (N)": one item per minimized window from before a restart.
  private func updateHiddenMenu() {
    let leftovers = store.leftovers
    hiddenItem.isHidden = leftovers.isEmpty
    hiddenItem.title = "Hidden by Gridlock before restart (\(leftovers.count))"
    let submenu = NSMenu()
    for (index, stored) in leftovers.enumerated() {
      let title = stored.record.title.isEmpty ? "Untitled" : stored.record.title
      let entry = item("\(stored.record.bundleID): \(title)", #selector(restoreLeftover(_:)))
      entry.tag = index
      submenu.addItem(entry)
    }
    hiddenItem.submenu = submenu
  }

  @objc private func restoreLeftover(_ sender: NSMenuItem) {
    var leftovers = store.leftovers
    guard leftovers.indices.contains(sender.tag) else {
      return
    }
    let stored = leftovers.remove(at: sender.tag)
    store.leftovers = leftovers
    updateHiddenMenu()
    recover([stored], mode: .everything) { _ in }
  }

  private func dump(_ engine: Engine) {
    let state = engine.state
    gridlockLog("dump: focus \(state.focus.map { "\($0.workspace)/\($0.cell)" } ?? "none")")
    gridlockLog("dump: active \(state.orderedDisplays.compactMap { state.activeWorkspaces[$0.id] })")
    gridlockLog("dump: hidden \(engine.hideRecords.keys.sorted())")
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

extension AppController: NSApplicationDelegate {
  /// Answers the pending quit once: after the restore, or after `quitTimeout`.
  private func replyToTermination() {
    guard !isTerminationReplied else {
      return
    }
    isTerminationReplied = true
    gridlockLog("gridlock: quit")
    NSApp.reply(toApplicationShouldTerminate: true)
  }

  /// Every orderly quit (menu, Apple event, logout, SIGTERM) brings hidden windows back first.
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard engine?.isManaging == true else {
      return .terminateNow
    }
    stopManaging { [weak self] in self?.replyToTermination() }
    Task { [weak self] in
      try? await Task.sleep(for: Self.quitTimeout)
      self?.replyToTermination()
    }
    return .terminateLater
  }
}

extension Int {
  /// `nil` for 0, the value of a missing user default.
  fileprivate var nonZero: Int? {
    self == 0 ? nil : self
  }
}
