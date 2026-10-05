// AI-generated (Claude, Gridlock M2, M6): menu-bar controller that runs the engine.
import AppKit
import GridlockAX
import GridlockConfig
import GridlockCore
import GridlockEngine
import GridlockHotkeys

/// Owns the status item, the engine, the window tracker, and the Space sentinels.
///
/// The config comes from `~/.config/gridlock/gridlock.toml` (`ConfigLoader`), and Gridlock reloads
/// it on save. `Gridlock --restore` brings back every window that Gridlock hid, then exits.
/// `defaults write dev.gridlock.Gridlock managedApps -array com.apple.TextEdit` limits management
/// to the listed apps for safe manual tests. It wins over `managed-apps` in the config.
@MainActor
final class AppController: NSObject {
  /// Name of the distributed notification that sends a command. The object is the command text.
  /// `scripts/probe.swift` sends it, and the integration tests use it.
  static let commandNotification = Notification.Name("dev.gridlock.command")
  /// The longest wait for apps to take back their windows when Gridlock quits.
  private static let quitTimeout = Duration.seconds(3)

  private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private let sentinels = SpaceSentinels()
  private let store = StateStore()
  private let loader = ConfigLoader()
  /// The one-line state at the top of the menu.
  private var status = "Accessibility: checking"
  /// A message about the last reload, such as dropped layout edits.
  private var configNotice: String?
  /// The config the engine runs with. It differs from `loader.config` only before the engine starts.
  private var applied = Config.defaults
  private var terminationSignal: DispatchSourceSignal?
  private var isTerminationReplied = false
  private var engine: Engine?
  private var tracker: WindowTracker?
  private var overlay: HeaderOverlay?
  private var hotkeys: HotkeyCenter?

  /// Builds the menu and starts the engine once the Accessibility grant exists.
  func start() {
    statusItem.button?.image = NSImage(
      systemSymbolName: "square.grid.2x2", accessibilityDescription: "Gridlock")
    let menu = NSMenu()
    menu.delegate = self
    statusItem.menu = menu
    loader.load()
    loader.onChange = { [weak self] isChanged in self?.configChanged(isChanged) }
    loader.watch()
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
    recover(store.launchHides, mode: .everything) { [store] left in
      store.leftovers = left
      gridlockLog("gridlock: --restore done")
      exit(0)
    }
  }

  private func waitForPermission() async {
    var isTrusted = isAccessibilityTrusted(prompt: true)
    while !isTrusted {
      status = "Accessibility: missing (grant in System Settings)"
      try? await Task.sleep(for: .seconds(2))
      isTrusted = isAccessibilityTrusted(prompt: false)
    }
    status = "Starting"
    for check in runSetupChecks(displays: currentDisplays()) where !check.isPassing {
      gridlockLog("setup: \(check.title) fails: \(check.advice)")
    }
    recover(store.launchHides, mode: .unparkOnly) { [weak self] left in
      self?.store.leftovers = left
      self?.startEngine()
    }
  }

  private func startEngine() {
    let config = loader.config
    applied = config
    let displays = currentDisplays()
    let plan = planWorkspaces(config, displays: displays, overrides: store.launch.layoutOverrides)
    logDropped(plan)
    var state = State(
      settings: config.settings, displays: displays, workspaces: plan.workspaces, rules: config.rules)
    // The saved list ends with the focused workspace, so focus lands there.
    for name in store.launch.activeWorkspaces {
      state = reduce(state, .activateWorkspace(name)).0
    }
    let backend = AXWindowBackend()
    let engine = Engine(state: state, backend: backend, log: gridlockLog)
    let managedApps = (UserDefaults.standard.stringArray(forKey: "managedApps") ?? config.managedApps).map(
      Set.init)
    let tracker = WindowTracker(engine: engine, backend: backend, log: gridlockLog) { bundleID in
      managedApps?.contains(bundleID) ?? true
    }
    let overlay = HeaderOverlay(engine: engine)
    engine.onChange = { [weak self, weak overlay] in
      overlay?.update()
      self?.saveState()
    }
    engine.onHide = { [store] in store.saveHides($0) }
    engine.restoreHint = { [store] in store.takeHint(for: $0, order: $1) }
    self.engine = engine
    self.tracker = tracker
    self.overlay = overlay
    engine.start()
    startHotkeys(config.keymap, engine: engine)
    spaceChanged()
    tracker.start()
    status = "Managing \(managedApps.map { "\($0.count) app(s)" } ?? "all apps")"
    gridlockLog("gridlock: engine started on \(state.displays.count) display(s)")
  }

  /// Registers `keymap`, replacing any earlier registration.
  private func startHotkeys(_ keymap: [KeyChord: Command], engine: Engine) {
    hotkeys?.unregisterAll()
    let center = HotkeyCenter { [weak self, weak engine] command in
      gridlockLog("hotkey: \(command)")
      switch command {
      case .event(let event):
        engine?.send(event)
      case .reload:
        self?.reloadConfig()
      }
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

  // MARK: Config and state

  /// Applies the loaded config to the running engine (PLAN.md "Reload precedence").
  ///
  /// A layout edit stays while its workspace's TOML layout is unchanged; otherwise the TOML layout
  /// wins and the menu says so. Windows in removed cells move to a cell that remains.
  private func configChanged(_ isChanged: Bool) {
    if case .invalid(let message) = loader.status {
      configNotice = nil
      gridlockLog("config: reload rejected: \(message)")
      return
    }
    guard isChanged, let engine, engine.isManaging else {
      return
    }
    let config = loader.config
    let overrides = layoutOverrides(of: engine.state, config: applied)
    let plan = planWorkspaces(config, displays: currentDisplays(), overrides: overrides)
    logDropped(plan)
    if config.managedApps != applied.managedApps {
      gridlockLog("config: managed-apps changes apply after a restart")
    }
    applied = config
    engine.send(.reconfigure(config.settings, workspaces: plan.workspaces, rules: config.rules))
    startHotkeys(config.keymap, engine: engine)
    gridlockLog("config: applied, \(plan.workspaces.count) workspace(s), \(config.rules.count) rule(s)")
  }

  private func reloadConfig() {
    gridlockLog("config: reload requested")
    configChanged(loader.reload())
  }

  private func logDropped(_ plan: WorkspacePlan) {
    guard !plan.droppedOverrides.isEmpty else {
      configNotice = nil
      return
    }
    let names = plan.droppedOverrides.joined(separator: ", ")
    configNotice = "Layout edits reset in \(names): the TOML layout changed"
    gridlockLog("config: dropped layout edits of \(names), the TOML layout changed")
  }

  /// Writes the layout edits, the window cells, and the visible workspaces to `state.json`.
  private func saveState() {
    guard let engine else {
      return
    }
    let state = engine.state
    let windows = state.workspaces.flatMap { workspace in
      workspace.cells.flatMap { cell, contents in
        contents.windows.compactMap { id in
          engine.managedWindow(id).map {
            ManagedWindow(
              id: id, pid: $0.pid, info: $0.info, cell: CellRef(workspace: workspace.name, cell: cell))
          }
        }
      }
    }
    var active = state.orderedDisplays.compactMap { state.activeWorkspaces[$0.id] }
    if let focused = state.focus?.workspace, let index = active.firstIndex(of: focused) {
      active.append(active.remove(at: index))
    }
    store.save(overrides: layoutOverrides(of: state, config: applied), windows: windows, active: active)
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
    guard let engine, engine.isManaging else {
      return
    }
    let displays = currentDisplays()
    let homes = Set(engine.state.workspaces.map(\.home))
    let next = (engine.state.workspaces.compactMap { Int($0.name) }.max() ?? 0) + 1
    let added = addedWorkspaces(
      applied, displays: displays.filter { !homes.contains($0.id) }, startingAt: next)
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
    gridlockLog("command: \(text)")
    switch parseCommand(text) {
    case .event(let event)?:
      engine.send(event)
    case .reload?:
      reloadConfig()
    case nil:
      gridlockLog("command: unknown \(text)")
    }
  }

  // MARK: Menu

  private func item(_ title: String, _ action: Selector) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    return item
  }

  private func label(_ title: String) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    item.isEnabled = false
    return item
  }

  /// "Workspaces": every workspace, with a check on the visible ones.
  private func workspacesItem(_ engine: Engine) -> NSMenuItem {
    let state = engine.state
    let visible = Set(state.activeWorkspaces.values)
    let submenu = NSMenu()
    for workspace in state.workspaces {
      let entry = item(workspace.name, #selector(activateWorkspace(_:)))
      entry.representedObject = workspace.name
      entry.state = visible.contains(workspace.name) ? .on : .off
      submenu.addItem(entry)
    }
    let parent = NSMenuItem(title: "Workspaces", action: nil, keyEquivalent: "")
    parent.submenu = submenu
    return parent
  }

  /// "Setup": the onboarding checks. A failing check opens its System Settings pane.
  private func setupItem() -> NSMenuItem {
    let checks = runSetupChecks(displays: currentDisplays())
    let failing = checks.filter { !$0.isPassing }.count
    let submenu = NSMenu()
    for check in checks {
      let entry = item(
        check.isPassing ? check.title : "\(check.title): \(check.advice)", #selector(openSettings(_:)))
      entry.state = check.isPassing ? .on : .off
      entry.image =
        check.isPassing
        ? nil : NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Failing")
      entry.representedObject = check.settingsURL
      submenu.addItem(entry)
    }
    let parent = NSMenuItem(
      title: failing == 0 ? "Setup: all checks pass" : "Setup: \(failing) check(s) fail", action: nil,
      keyEquivalent: "")
    parent.submenu = submenu
    return parent
  }

  @objc private func activateWorkspace(_ sender: NSMenuItem) {
    guard let name = sender.representedObject as? String else {
      return
    }
    engine?.send(.activateWorkspace(name))
  }

  @objc private func openSettings(_ sender: NSMenuItem) {
    guard let url = sender.representedObject as? URL else {
      return
    }
    NSWorkspace.shared.open(url)
  }

  @objc private func reloadFromMenu() {
    reloadConfig()
  }

  @objc private func openConfig() {
    loader.createTemplateIfMissing()
    NSWorkspace.shared.open(ConfigLoader.url)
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
    }
    status = "Management off: all windows restored. Relaunch to manage."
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
  private func hiddenItem() -> NSMenuItem? {
    let leftovers = store.leftovers
    guard !leftovers.isEmpty else {
      return nil
    }
    let submenu = NSMenu()
    for (index, stored) in leftovers.enumerated() {
      let title = stored.record.title.isEmpty ? "Untitled" : stored.record.title
      let entry = item("\(stored.record.bundleID): \(title)", #selector(restoreLeftover(_:)))
      entry.tag = index
      submenu.addItem(entry)
    }
    let parent = NSMenuItem(
      title: "Hidden by Gridlock before restart (\(leftovers.count))", action: nil, keyEquivalent: "")
    parent.submenu = submenu
    return parent
  }

  @objc private func restoreLeftover(_ sender: NSMenuItem) {
    var leftovers = store.leftovers
    guard leftovers.indices.contains(sender.tag) else {
      return
    }
    let stored = leftovers.remove(at: sender.tag)
    store.leftovers = leftovers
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

extension AppController: NSMenuDelegate {
  /// Rebuilds the menu each time it opens, so it shows the current state.
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    menu.addItem(label(status))
    switch loader.status {
    case .defaults:
      menu.addItem(label("Config: defaults (no gridlock.toml)"))
    case .loaded:
      menu.addItem(label("Config: gridlock.toml"))
    case .invalid(let message):
      menu.addItem(label("Config error, last valid config in use:"))
      menu.addItem(label("  \(message)"))
    }
    if let configNotice {
      menu.addItem(label(configNotice))
    }
    if let engine, engine.isManaging {
      menu.addItem(workspacesItem(engine))
    }
    menu.addItem(setupItem())
    menu.addItem(.separator())
    menu.addItem(item("Reload config", #selector(reloadFromMenu)))
    menu.addItem(item("Open config", #selector(openConfig)))
    menu.addItem(.separator())
    menu.addItem(item("Restore all windows", #selector(restoreAllWindows)))
    if let hidden = hiddenItem() {
      menu.addItem(hidden)
    }
    menu.addItem(.separator())
    menu.addItem(item("Dump state to log", #selector(dumpFromMenu)))
    menu.addItem(item("Open log", #selector(openLog)))
    menu.addItem(.separator())
    menu.addItem(item("Quit Gridlock", #selector(quit)))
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
