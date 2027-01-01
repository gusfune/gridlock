// AI-generated (Claude, Gridlock M2, M6): menu-bar controller that runs the engine.
import AppKit
import GridlockAX
import GridlockConfig
import GridlockCore
import GridlockEngine
import GridlockHotkeys
import GridlockIPC
import ServiceManagement

/// Owns the status item, the engine, the window tracker, and the Space sentinels or the Space control.
///
/// The config comes from `~/.config/gridlock/gridlock.toml` (`ConfigLoader`), and Gridlock reloads
/// it on save. `Gridlock --restore` brings back every window that Gridlock hid, then exits.
/// `defaults write com.duckrubberduck.gridlock managedApps -array com.apple.TextEdit` limits management
/// to the listed apps for safe manual tests. It wins over `managed-apps` in the config.
@MainActor
final class AppController: NSObject {
  /// Name of the distributed notification that sends a command. The object is the command text.
  /// `scripts/probe.swift` sends it, and the integration tests use it.
  static let commandNotification = Notification.Name("com.duckrubberduck.gridlock.command")
  /// The longest wait for apps to take back their windows when Gridlock quits.
  private static let quitTimeout = Duration.seconds(3)
  private static let emptyCellDelay = Duration.seconds(8)
  /// The wait after the last display change before Gridlock loads the layouts of the new setup.
  /// macOS sends several changes in a row when a display comes or goes, and moves the windows of a
  /// removed display a moment after the notification, with no move event.
  private static let displaySettleDelay = Duration.seconds(2)

  private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private let sentinels = SpaceSentinels()
  private let store = StateStore()
  private let loader = ConfigLoader()
  private let cloudSync = CloudConfigSync()
  /// The one-line state at the top of the menu.
  private var status = "Accessibility: checking"
  /// A message about the last reload, such as dropped layout edits.
  private var configNotice: String?
  /// The config the engine runs with. It differs from `loader.config` only before the engine starts.
  private var applied = Config.defaults
  private var terminationSignal: DispatchSourceSignal?
  private var isTerminationReplied = false
  private var engine: Engine?
  /// Set in spaces mode: macOS Spaces show the workspaces. `nil` in parked mode and after a
  /// fallback, where the sentinels pause the displays that show another Space.
  private var spaceControl: SpaceControl?
  private var tracker: WindowTracker?
  private var overlay: HeaderOverlay?
  private var hotkeys: HotkeyCenter?
  private var welcome: WelcomeWindowController?
  private var settings: SettingsWindowController?
  private var blueprintWindow: BlueprintWindowController?
  /// The control socket while it is on (`controlSocketKey`).
  private var socket: SocketServer?
  /// `nil` in builds from source.
  private var updater: Updater?
  /// `true` while a settings recorder listens. No hotkeys are registered meanwhile.
  private var isRecordingKeys = false
  /// Chords that another app held at the last registration.
  private var takenChords: Set<KeyChord> = []
  /// The open alert of the Hotkeys tab. It lives here, so a settings refresh keeps it.
  private var keysAlert: KeysAlert?
  /// `true` from the start of `waitForPermission` on, so a second finish of the welcome window does
  /// not start a second engine.
  private var isStarting = false
  /// The product edition. Licensing is not wired yet, so Release builds run Pro. Debug builds read
  /// `GRIDLOCK_EDITION`, then the menu toggle.
  private var edition = AppController.launchEdition()
  /// `true` while a release of unlicensed windows runs. Edition, config, and display changes wait.
  private var isTransitioning = false
  /// A change arrived during a release. `reconcile` runs once when the release is done.
  private var needsReconcile = false
  /// The onboarding blueprint, kept until the engine runs and the startup cleanup is done.
  private var pendingBlueprint: Blueprint?
  /// `true` from engine start until the startup cleanup of empty cells.
  private var isAwaitingEmptyCells = false
  /// The pending setup switch after a display change. Nothing is saved while it waits, so a short
  /// display flicker does not overwrite the saved layouts.
  private var displaySettleTask: Task<Void, Never>?

  /// Builds the menu and starts the engine once onboarding is done and the Accessibility grant exists.
  func start() {
    // `--restore` never comes here, so a second process cannot touch the running one's reports.
    startTelemetry()
    updater = Updater.makeIfOfficial()
    NotificationCenter.default.addObserver(
      self, selector: #selector(telemetryChanged), name: .telemetryChanged, object: nil)
    statusItem.button?.image = menuBarIcon()
    let menu = NSMenu()
    menu.delegate = self
    statusItem.menu = menu
    // First, so the loader reads a local file that already has the iCloud changes.
    cloudSync.start()
    loader.load()
    setControlSocket(UserDefaults.standard.bool(forKey: Self.controlSocketKey))
    loader.onChange = { [weak self] isChanged in self?.configChanged(isChanged) }
    loader.watch()
    sentinels.install()
    let center = NSWorkspace.shared.notificationCenter
    center.addObserver(
      self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil
    )
    center.addObserver(
      self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification,
      object: nil)
    for (name, selector) in [
      (NSWorkspace.didHideApplicationNotification, #selector(appHidden(_:))),
      (NSWorkspace.didUnhideApplicationNotification, #selector(appUnhidden(_:))),
    ] {
      center.addObserver(self, selector: selector, name: name, object: nil)
    }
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
    logPreviousCrashes()
    guard WelcomeWindowController.hasCompleted, isAccessibilityTrusted(prompt: false) else {
      // A returning user who lost the grant skips the tour.
      showWelcome(step: WelcomeWindowController.hasCompleted ? .permissions : .welcome)
      return
    }
    Task { await waitForPermission() }
  }

  /// Shows the onboarding window. Its last button starts the engine when the engine is not running.
  private func showWelcome(step: WelcomeStep) {
    if welcome == nil {
      status = "Setup: finish the Welcome window"
      welcome = WelcomeWindowController(step: step, blueprints: loader.config.blueprints) { [weak self] in
        guard let self else {
          return
        }
        welcome = nil
        if let blueprint = $0 {
          applyOnboardingBlueprint(blueprint)
        }
        if !isStarting {
          Task { await self.waitForPermission() }
        }
      }
    }
    welcome?.show()
  }

  /// Applies the onboarding choice to the visible workspace of the main display. Before the engine
  /// runs, it waits until the startup cleanup of empty cells, so the cleanup keeps the new cells.
  private func applyOnboardingBlueprint(_ blueprint: Blueprint) {
    guard let engine, !isAwaitingEmptyCells else {
      pendingBlueprint = blueprint
      return
    }
    // `currentDisplays` lists the main display first.
    guard let main = currentDisplays().first, let workspace = engine.state.activeWorkspaces[main.id] else {
      return
    }
    engine.applyBlueprint(blueprint, to: workspace)
  }

  @objc private func checkForUpdates() {
    // A menu-bar app is not active, so the update window would open behind other windows.
    NSApp.activate()
    updater?.checkForUpdates()
  }

  @objc private func showWelcomeFromMenu() {
    showWelcome(step: .welcome)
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
    isStarting = true
    // The welcome window asks for the grant, so this loop only waits for a grant revoked meanwhile.
    var isTrusted = isAccessibilityTrusted(prompt: false)
    while !isTrusted {
      status = "Accessibility: missing (grant in System Settings)"
      try? await Task.sleep(for: .seconds(2))
      isTrusted = isAccessibilityTrusted(prompt: false)
    }
    status = "Starting"
    if loader.config.workspacesMode == .spaces {
      spaceControl = SpaceControl.make(log: gridlockLog)
      if spaceControl == nil {
        gridlockLog("spaces: falling back to parked workspaces")
      }
    }
    for check in runSetupChecks(
      displays: currentDisplays(), cornerFill: applied.cornerFill, spaces: spacesCheck())
    where !check.isPassing {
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
    let setup = store.useSetup(setupKey(displays))
    let plan = plan(config, displays: displays, overrides: setup.layoutOverrides)
    logDropped(plan)
    var state = State(
      settings: config.settings, displays: displays, workspaces: plan.workspaces, rules: config.rules)
    // The saved list ends with the focused workspace, so focus lands there. In spaces mode the
    // native Spaces decide instead, in `Engine.start`.
    for name in setup.activeWorkspaces where spaceControl == nil {
      state = reduce(state, .activateWorkspace(name)).0
    }
    let backend = AXWindowBackend()
    let engine = Engine(state: state, backend: backend, log: gridlockLog)
    let tracker = WindowTracker(engine: engine, backend: backend, log: gridlockLog) { [weak self] in
      self?.isManaged($0) ?? false
    }
    let overlay = HeaderOverlay(engine: engine)
    engine.onChange = { [weak self, weak overlay, weak engine] in
      overlay?.update()
      // Each mouse step of a divider drag comes here. `resizeEnded` saves once.
      guard engine?.isResizing != true else {
        return
      }
      self?.saveState()
      self?.broadcastState()
    }
    engine.onHide = { [store] in store.saveHides($0) }
    engine.onReleaseFailed = { [store] record in
      // Saved at once, so the window shows under "Hidden by Gridlock" and startup recovery retries it.
      if let start = processStartTime(pid: record.pid) {
        store.leftovers.append(StoredHide(record: record, processStart: start))
      }
    }
    engine.setLicensedDisplays(licensedDisplays(displays)) {}
    engine.restoreHint = { [store] in store.takeHint(for: $0, order: $1) }
    engine.keptCell = { [store] in store.keptCell(for: $0) }
    engine.onMoveKept = { [store] in store.keepCell($1, for: $0) }
    engine.onWindowOpened = { [store, weak engine] bundleID, cell in
      let workspace = engine?.state.workspaces.first { $0.name == cell.workspace }
      store.recordUse(bundleID: bundleID, cell: cell, cellIDs: workspace?.layout.cellIDs ?? [])
    }
    overlay.cellApps = { [weak self, weak engine] cell in
      guard let self else {
        return CellApps()
      }
      let slots = engine?.state.workspaces.first { $0.name == cell.workspace }?.slots[cell.cell] ?? []
      let use = self.store.appUse(of: cell.workspace)
      return CellApps(
        pinned: use.pinned[cell.cell] ?? [],
        recent: self.store.recentApps(in: cell, excluding: Set(slots)).filter(self.isManaged),
        hasHidden: use.hidden[cell.cell] != nil)
    }
    overlay.onAppAction = { [store] action, cell in
      store.updateUse(of: cell.workspace) { use in
        switch action {
        case .pin(let bundleID): use.pin(bundleID, in: cell.cell)
        case .unpin(let bundleID): use.unpin(bundleID, in: cell.cell)
        case .hide(let bundleID): use.hide(bundleID, in: cell.cell)
        case .resetHidden: use.resetHidden(in: cell.cell)
        }
      }
    }
    engine.spaceDriver = spaceControl
    logSpaceScopedRules(config)
    // AX lists only the windows of the shown Spaces, so a Space's windows join on its first visit.
    engine.onSpacesShown = { [weak self] in self?.rescanManagedApps() }
    engine.onSpaceCountsChanged = { [weak self] _ in
      guard let self else {
        return
      }
      self.applyConfig(self.applied)
    }
    self.engine = engine
    self.tracker = tracker
    self.overlay = overlay
    overlay.isRounded = config.roundedCorners
    overlay.fillsCorners = config.cornerFill
    engine.splitsBrowserTabs = config.splitBrowserTabs
    engine.snapsToCursor = config.snapsToCursor
    overlay.showsWindowIDs = UserDefaults.standard.bool(forKey: Self.debugKey)
    overlay.showsFocusBorder = UserDefaults.standard.bool(forKey: Self.focusBorderKey)
    overlay.showsTabPreviews = Self.showsTabPreviews
    engine.start()
    startAudits()
    startHotkeys(config.keymap, engine: engine)
    spaceChanged()
    tracker.start()
    status = managedStatus()
    gridlockLog("gridlock: engine started on \(state.displays.count) display(s)")
    // The restore hints place the last session's windows within the first seconds. Cells that stay
    // empty after that (their windows closed while Gridlock was off) go away.
    isAwaitingEmptyCells = true
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: Self.emptyCellDelay)
      guard let self else {
        return
      }
      if let engine = self.engine, engine.spaceDriver != nil {
        // A workspace whose Space has not shown yet keeps its cells: its windows are not found yet.
        engine.send(.pruneEmptyCells(engine.scannedWorkspaces))
      } else {
        self.engine?.send(.removeEmptyCells)
      }
      self.isAwaitingEmptyCells = false
      if let blueprint = self.pendingBlueprint {
        self.pendingBlueprint = nil
        self.applyOnboardingBlueprint(blueprint)
      }
    }
  }

  /// Calls `Engine.audit` every `Engine.auditInterval`, so a window that left its cell with no
  /// move event goes back. The audit does nothing after `restoreAll`.
  private func startAudits() {
    Task { @MainActor [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: Engine.auditInterval)
        guard let engine = self?.engine else {
          return
        }
        engine.audit()
      }
    }
  }

  /// `true` when Gridlock manages `bundleID`. The `managedApps` default (integration tests) wins over
  /// the config.
  private func isManaged(_ bundleID: String) -> Bool {
    UserDefaults.standard.stringArray(forKey: "managedApps").map { $0.contains(bundleID) }
      ?? applied.manages(bundleID)
  }

  private func managedStatus() -> String {
    let ignored = applied.ignoredApps.isEmpty ? "" : ", \(applied.ignoredApps.count) ignored"
    return "Managing \(applied.managedApps.map { "\($0.count) app(s)" } ?? "all apps")\(ignored)"
  }

  /// Registers `keymap`, replacing any earlier registration.
  private func startHotkeys(_ keymap: [KeyChord: Command], engine: Engine) {
    hotkeys?.unregisterAll()
    // A recorder needs the keys. `recordsKeys(false)` registers again.
    guard !isRecordingKeys else {
      return
    }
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
    overlay?.keymap = center.registered
    takenChords = Set(failed)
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
    // A local edit goes to iCloud. A write by the sync itself changes nothing there.
    cloudSync.sync()
    // The Hotkeys tab reads `loader.config`, so it follows the file also while nothing is managed.
    refreshSettings()
    if case .invalid(let message) = loader.status {
      configNotice = nil
      gridlockLog("config: reload rejected: \(message)")
      return
    }
    guard isChanged else {
      return
    }
    if loader.config.workspacesMode != applied.workspacesMode {
      gridlockLog("config: restart Gridlock to change workspaces mode")
    }
    applyConfig(loader.config)
  }

  /// Plans the workspaces of `config` for the edition and the connected displays, and applies them.
  private func applyConfig(_ config: Config) {
    guard let engine, engine.isManaging else {
      return
    }
    guard !isTransitioning else {
      needsReconcile = true
      return
    }
    let overrides = rebasedOverrides(
      layoutOverrides(of: engine.state, config: applied), from: applied.layout, to: config.layout)
    let plan = plan(config, displays: currentDisplays(), overrides: overrides)
    logDropped(plan)
    let wasManaged = runningApps().filter { isManaged($0.bundleIdentifier ?? "") }
    applied = config
    applyManagedApps(wasManaged: wasManaged)
    overlay?.isRounded = config.roundedCorners
    overlay?.fillsCorners = config.cornerFill
    engine.splitsBrowserTabs = config.splitBrowserTabs
    engine.snapsToCursor = config.snapsToCursor
    logSpaceScopedRules(config)
    engine.send(.reconfigure(config.settings, workspaces: plan.workspaces, rules: config.rules))
    startHotkeys(config.keymap, engine: engine)
    refreshSettings()
    gridlockLog("config: applied, \(plan.workspaces.count) workspace(s), \(config.rules.count) rule(s)")
  }

  private func runningApps() -> [NSRunningApplication] {
    NSWorkspace.shared.runningApplications.filter {
      $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
    }
  }

  /// Releases apps that are no longer managed and takes in apps that now are. A newly managed app's
  /// windows go to the cells closest to where they are.
  private func applyManagedApps(wasManaged: [NSRunningApplication]) {
    let before = Set(wasManaged.map(\.processIdentifier))
    for app in runningApps() {
      let isNow = isManaged(app.bundleIdentifier ?? "")
      if before.contains(app.processIdentifier), !isNow {
        gridlockLog("gridlock: released \(app.bundleIdentifier ?? "?")")
        tracker?.release(app)
      } else if !before.contains(app.processIdentifier), isNow {
        gridlockLog("gridlock: managing \(app.bundleIdentifier ?? "?")")
        tracker?.rescan(app)
      }
    }
    status = managedStatus()
  }

  /// Plans the workspaces for the edition. Free archives the edits of the workspaces it does not
  /// plan. Pro takes archived edits back, and the archive drops each one the plan used or rejected.
  private func plan(_ config: Config, displays: [Display], overrides: [String: StoredLayout]) -> WorkspacePlan
  {
    guard edition == .pro else {
      let (live, archived) = partitionOverrides(overrides, keeping: freeNames(config, displays: displays))
      store.archive(archived)
      return planWorkspaces(config, displays: displays, overrides: live, edition: .free)
    }
    let merged = store.gatedOverrides.merging(overrides) { _, live in live }
    let plan = planWorkspaces(
      config, displays: displays, overrides: merged, edition: .pro, spaceCounts: spaceControl?.layout().counts
    )
    store.consumeArchived(plan.consumedOverrides)
    return plan
  }

  /// The names of the workspaces the Free edition plans.
  private func freeNames(_ config: Config, displays: [Display]) -> Set<String> {
    Set(planWorkspaces(config, displays: displays, overrides: [:], edition: .free).workspaces.map(\.name))
  }

  /// The displays the edition covers: the main display in Free, `nil` (every display) in Pro.
  private func licensedDisplays(_ displays: [Display]) -> Set<DisplayID>? {
    edition == .pro ? nil : Set(displays.prefix(1).map(\.id))
  }

  /// Brings the engine to the current edition, config, and displays.
  ///
  /// Free first archives the edits of the workspaces it drops, then releases the windows of the other
  /// displays, and plans one workspace only after every restore has answered. Pro licenses every
  /// display, plans every workspace, and adopts the windows Gridlock left alone.
  private func reconcile() {
    guard let engine, engine.isManaging else {
      return
    }
    guard !isTransitioning else {
      needsReconcile = true
      return
    }
    let displays = currentDisplays()
    engine.send(.displaysChanged(displays, added: []))
    guard edition == .pro else {
      if engine.licensedDisplays != nil {
        // Already Free: workspace 1 moves to the current main display first, so a new main display
        // does not release its windows. A downgrade releases first, so nothing merges into it.
        applyConfig(loader.config)
      }
      let live = layoutOverrides(of: engine.state, config: applied)
      store.archive(partitionOverrides(live, keeping: freeNames(applied, displays: displays)).archived)
      isTransitioning = true
      engine.setLicensedDisplays(licensedDisplays(displays)) { [weak self] in
        guard let self else {
          return
        }
        isTransitioning = false
        applyConfig(loader.config)
        if needsReconcile {
          needsReconcile = false
          reconcile()
        }
      }
      return
    }
    let wasLimited = engine.licensedDisplays != nil
    engine.setLicensedDisplays(nil) {}
    applyConfig(loader.config)
    if wasLimited {
      for app in runningApps() where isManaged(app.bundleIdentifier ?? "") {
        tracker?.rescan(app)
      }
    }
  }

  /// The user defaults key of the Debug edition toggle.
  private static let editionKey = "debugEdition"

  private static func launchEdition() -> Edition {
    #if DEBUG
      let environment = ProcessInfo.processInfo.environment["GRIDLOCK_EDITION"]
      let stored = UserDefaults.standard.string(forKey: editionKey)
      return environment.flatMap(Edition.init(rawValue:)) ?? stored.flatMap(Edition.init(rawValue:)) ?? .pro
    #else
      return .pro
    #endif
  }

  #if DEBUG
    /// Debug builds only: flips between Free and Pro, and keeps the choice for the next launch.
    @objc private func toggleEdition() {
      let next: Edition = edition == .pro ? .free : .pro
      UserDefaults.standard.set(next.rawValue, forKey: Self.editionKey)
      edition = next
      gridlockLog("gridlock: edition \(next.rawValue) (debug toggle)")
      reconcile()
    }
  #endif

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
    guard let engine, displaySettleTask == nil else {
      return
    }
    let state = engine.state
    let windows = state.workspaces.flatMap { workspace in
      workspace.cells.flatMap { cell, contents in
        contents.windows.compactMap { id in
          engine.managedWindow(id).map {
            ManagedWindow(
              id: id, pid: $0.pid, info: $0.info, cell: CellRef(workspace: workspace.name, cell: cell),
              center: state.relativeCenter(of: CellRef(workspace: workspace.name, cell: cell)))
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
    guard spaceControl == nil else {
      engine?.spacesChanged()
      return
    }
    for (display, isSuspended) in sentinels.suspendedDisplays() {
      engine?.setSuspended(display, isSuspended)
    }
  }

  @objc private func appHidden(_ note: Notification) {
    if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
      engine?.appHidden(pid: app.processIdentifier)
    }
  }

  @objc private func appUnhidden(_ note: Notification) {
    if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
      engine?.appUnhidden(pid: app.processIdentifier)
      // An app that launched hidden has windows Gridlock never saw. They join the grid now.
      tracker?.rescan(app)
    }
  }

  /// An activated app brings its windows above the header panels. Its windows that Gridlock missed
  /// (not on screen at launch) join the grid now.
  @objc private func appActivated(_ note: Notification) {
    overlay?.scheduleReorder()
    if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
      tracker?.rescan(app)
    }
  }

  /// Remaps workspaces at once: a new display gets new workspaces, and the workspaces of a removed
  /// display move to the primary display. When the changes stop, `switchSetup` loads the layouts
  /// of the new setup and every window goes to its cell or parking frame again.
  @objc private func screensChanged() {
    guard let engine, engine.isManaging else {
      return
    }
    // First: the events below save the state, and the store still writes to the old setup.
    scheduleSetupSwitch()
    defer {
      sentinels.install()
      spaceChanged()
    }
    guard !isTransitioning else {
      needsReconcile = true
      return
    }
    let displays = currentDisplays()
    guard edition == .pro else {
      // Workspace 1 follows the main display, and the other displays stay unmanaged.
      gridlockLog("gridlock: \(displays.count) display(s), free edition")
      reconcile()
      return
    }
    let homes = Set(engine.state.workspaces.map(\.home))
    let next = (engine.state.workspaces.compactMap { Int($0.name) }.max() ?? 0) + 1
    let added = addedWorkspaces(
      applied, displays: displays.filter { !homes.contains($0.id) }, startingAt: next,
      overrides: store.gatedOverrides, edition: .pro, spaceCounts: spaceControl?.layout().counts)
    store.consumeArchived(added.consumedOverrides)
    gridlockLog("gridlock: \(displays.count) display(s), \(added.workspaces.count) new workspace(s)")
    engine.send(.displaysChanged(displays, added: added.workspaces))
  }

  /// Runs `switchSetup` once the display changes stop for `displaySettleDelay`.
  private func scheduleSetupSwitch() {
    displaySettleTask?.cancel()
    displaySettleTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: Self.displaySettleDelay)
      guard let self, !Task.isCancelled else {
        return
      }
      self.displaySettleTask = nil
      self.switchSetup()
    }
  }

  /// Loads the layouts of the connected display setup, and moves each window to the cell it had
  /// the last time this setup was connected. Other windows go to the closest cell. Then every
  /// window is written again, because macOS moves the windows of a removed display with no move
  /// event. During an edition transition, the switch waits for the next settle period.
  private func switchSetup() {
    guard let engine, engine.isManaging else {
      return
    }
    guard !isTransitioning else {
      scheduleSetupSwitch()
      return
    }
    let displays = currentDisplays()
    let key = setupKey(displays)
    let setup = store.useSetup(key)
    let plan = plan(applied, displays: displays, overrides: setup.layoutOverrides)
    logDropped(plan)
    let placements = savedPlacements(engine)
    gridlockLog("gridlock: display setup \(key), \(placements.count) window(s) back in their saved cells")
    engine.send(
      .reconfigure(
        applied.settings, workspaces: plan.workspaces, rules: applied.rules, placements: placements))
    replaceAllWindows()
  }

  /// The saved cells of the managed windows in the current setup. Cost: O(n²) in the window count,
  /// for the per-app creation order.
  private func savedPlacements(_ engine: Engine) -> [WindowID: CellRef] {
    let windows = engine.state.workspaces.flatMap { $0.cells.values.flatMap(\.windows) }.compactMap { id in
      engine.managedWindow(id).map { (id: id, pid: $0.pid, info: $0.info) }
    }
    return windows.reduce(into: [:]) { placements, window in
      let order = windows.filter { $0.pid == window.pid && $0.id < window.id }.count
      if let target = store.takeHint(id: window.id, pid: window.pid, info: window.info, order: order) {
        placements[window.id] = target.cell
      }
    }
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
    run(command: text, engine: engine)
  }

  /// Runs a command text from the notification or the control socket.
  ///
  /// - Returns: `false` when the text is not a command.
  @discardableResult
  private func run(command text: String, engine: Engine) -> Bool {
    gridlockLog("command: \(text)")
    switch parseCommand(text) {
    case .event(let event)?:
      engine.send(event)
    case .reload?:
      reloadConfig()
    case nil:
      gridlockLog("command: unknown \(text)")
      return false
    }
    return true
  }

  // MARK: Control socket

  /// The user defaults key of the control socket switch. Off by default.
  private static let controlSocketKey = "controlSocketEnabled"
  /// `~/Library/Application Support/Gridlock/gridlock.sock`. See docs/ipc.md.
  static let socketURL = URL.homeDirectory.appending(
    path: "Library/Application Support/Gridlock/gridlock.sock")

  /// Starts or stops the control socket. A start failure leaves the switch off and logs the reason.
  private func setControlSocket(_ isOn: Bool) {
    socket?.stop()
    socket = nil
    UserDefaults.standard.set(isOn, forKey: Self.controlSocketKey)
    guard isOn else {
      return
    }
    let server = SocketServer(path: Self.socketURL.path(percentEncoded: false)) { [weak self] in
      self?.answer($0) ?? .failure(IPCFailure("Gridlock is quitting"))
    }
    do {
      try FileManager.default.createDirectory(
        at: Self.socketURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      try server.start()
      socket = server
      gridlockLog("ipc: listening on \(server.path)")
    } catch {
      UserDefaults.standard.set(false, forKey: Self.controlSocketKey)
      gridlockLog("ipc: socket not started: \(error)")
    }
  }

  private func answer(_ request: IPCRequest) -> IPCResponse {
    guard let engine, engine.isManaging else {
      return .failure(IPCFailure("Gridlock does not manage windows now"))
    }
    switch request {
    case .command(let text):
      return run(command: text, engine: engine)
        ? .success : .failure(IPCFailure("unknown command \"\(text)\""))
    case .state:
      return .state(snapshot(engine))
    case .subscribe:
      // The server answers subscriptions itself.
      return .success
    }
  }

  private func snapshot(_ engine: Engine) -> StateSnapshot {
    StateSnapshot(engine.state) { engine.managedWindow($0)?.info }
  }

  private func broadcastState() {
    if let socket, let engine, socket.clientCount > 0 {
      socket.broadcast(snapshot(engine))
    }
  }

  // MARK: Menu

  /// Shows the standard About panel: icon, name, version, and build from Info.plist.
  @objc private func showAbout() {
    // A menu-bar app is not active, so the panel would open behind other windows.
    NSApp.activate()
    var options: [NSApplication.AboutPanelOptionKey: Any] = [:]
    // The asset has a light and a dark variant, so the panel follows the system appearance.
    if let icon = NSImage(named: "AboutIcon") {
      options[.applicationIcon] = icon
    }
    // CFBundleShortVersionString must be numbers only, so a pre-release label comes from its own key.
    let info = Bundle.main.infoDictionary ?? [:]
    if let version = info["CFBundleShortVersionString"] as? String,
      let label = info["GridlockVersionLabel"] as? String, !label.isEmpty
    {
      options[.applicationVersion] = "\(version) \(label)"
    }
    NSApp.orderFrontStandardAboutPanel(
      options: options.merging([
        .credits: NSAttributedString(
          string: "A tiling window manager for macOS with fixed cells, tabs, and workspaces.",
          attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
      ]) { $1 })
  }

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

  /// One section per display, left to right: a title, the workspaces of the display with the apps
  /// in them, and the split ratio of the visible workspace. A display that shows another macOS Space
  /// is paused, and its section says so.
  private func displaySections(_ engine: Engine) -> [NSMenuItem] {
    let state = engine.state
    let screens = Dictionary(
      NSScreen.screens.map { (displayID(of: $0), $0.localizedName) }, uniquingKeysWith: { first, _ in first })
    let displays = state.orderedDisplays
    return displays.enumerated().flatMap { position, display -> [NSMenuItem] in
      let place = displays.count == 2 ? (position == 0 ? "Left" : "Right") : "Display \(position + 1)"
      var items: [NSMenuItem] = [
        .separator(), withSymbol(label("\(place): \(screens[display.id] ?? "display")"), "display"),
      ]
      if let licensed = engine.licensedDisplays, !licensed.contains(display.id) {
        return items + [label("  Pro: Gridlock Free manages the main display only")]
      }
      let isPaused = engine.suspendedDisplays.contains(display.id)
      if isPaused {
        items.append(
          label(
            spaceControl == nil
              ? "  Paused: another macOS Space is showing here" : "  Paused: this Space has no workspace"))
      }
      let spaceCount = engine.spaceLayout?.displays[display.id]?.user.count
      let visible = state.activeWorkspaces[display.id]
      for (position, workspace) in state.workspaces.filter({ $0.display == display.id }).enumerated() {
        let apps = appNames(in: workspace, engine: engine)
        let space =
          spaceCount.map { position < $0 ? " · Space \(position + 1)" : " · Add a Space in Mission Control" }
          ?? ""
        let entry = item(
          "Workspace \(workspace.name)\(space)\(apps.isEmpty ? " (empty)" : ": \(apps)")",
          #selector(activateWorkspace(_:)))
        entry.representedObject = workspace.name
        _ = withSymbol(entry, workspace.name == visible ? "square.grid.2x2.fill" : "square.grid.2x2")
        entry.state = workspace.name == visible ? .on : .off
        entry.indentationLevel = 1
        entry.isEnabled = !isPaused
        items.append(entry)
      }
      if let workspace = state.workspaces.first(where: { $0.name == visible }) {
        if let ratio = ratioItem(workspace) {
          ratio.indentationLevel = 1
          items.append(ratio)
        }
        let fixed = withSymbol(item("Fixed grid", #selector(toggleFixedLayout(_:))), "lock.rectangle")
        fixed.representedObject = workspace.name
        fixed.state = workspace.isFixedLayout ? .on : .off
        fixed.toolTip = "Keeps the cells of this workspace. New windows join the focused cell as tabs."
        fixed.indentationLevel = 1
        fixed.isEnabled = !isPaused
        items.append(fixed)
      }
      if visible != nil, !isPaused {
        let blueprints = withSymbol(
          item("Apply blueprint…", #selector(showBlueprints(_:))), "square.grid.3x3.square")
        blueprints.representedObject = BlueprintTarget(
          display: display.id, name: "\(place): \(screens[display.id] ?? "display")")
        blueprints.indentationLevel = 1
        items.append(blueprints)
      }
      return items
    }
  }

  /// Up to three app names of the windows in `workspace`, then a count of the rest.
  private func appNames(in workspace: Workspace, engine: Engine) -> String {
    let pids = workspace.cells.values.flatMap(\.windows).compactMap { engine.managedWindow($0)?.pid }
    var names: [String] = []
    for pid in pids {
      if let name = NSRunningApplication(processIdentifier: pid)?.localizedName, !names.contains(name) {
        names.append(name)
      }
    }
    let shown = names.prefix(3).joined(separator: ", ")
    return names.count > 3 ? "\(shown) +\(names.count - 3)" : shown
  }

  /// The switch tiles of the menu. They write through `apply`, the same path as the settings window.
  /// The last tile turns management of the frontmost app on or off. With `managed-apps` set, it
  /// edits that list; otherwise it edits `ignored-apps`.
  private func menuTiles() -> [MenuTile] {
    let values = settingsValues()
    let tiles: [(String, String, String, Bool, (Bool) -> SettingsCommand)] = [
      (
        "Focus Border", "square.dashed",
        "Outlines the focused cell, its header and its window, in the accent colour.",
        values.showsFocusBorder, SettingsCommand.focusBorder
      ),
      (
        "Tab Previews", "photo.on.rectangle",
        "Shows a small picture of the window when the pointer rests on a background tab. Needs Screen Recording.",
        values.showsTabPreviews, SettingsCommand.tabPreviews
      ),
      (
        "Fade Tints", "circle.lefthalf.filled", "Draws the header tints of unfocused cells faint.",
        values.fadesUnfocusedTints, SettingsCommand.fadeTints
      ),
      (
        "Random Tints", "paintpalette",
        "Gives each new cell a random header colour that its workspace does not use yet.",
        values.hasRandomTints, SettingsCommand.randomTints
      ),
      (
        "Rounded Corners", "square.on.square",
        "Draws headers and tabs with rounded corners. Saved to gridlock.toml.",
        values.isRounded, SettingsCommand.rounded
      ),
      (
        "Fill Corners", "square.fill.on.square",
        "Puts the window colour behind its rounded corners. Needs Screen Recording.",
        values.fillsCorners, SettingsCommand.fillsCorners
      ),
      (
        "Browser Tabs", "safari",
        "A split moves only the active browser tab. Off: a split moves the whole window.",
        values.splitsBrowserTabs, SettingsCommand.splitsBrowserTabs
      ),
      (
        "Snap Mode", "cursorarrow.rays",
        "A new window opens in the cell under the mouse. Rules and blueprint slots come first.",
        values.snapsToCursor, SettingsCommand.snapsToCursor
      ),
      (
        "Control Socket", "point.3.connected.trianglepath.dotted",
        "Lets scripts and the Raycast Find Window command read the layout and run commands.",
        values.isControlSocketOn, SettingsCommand.controlSocket
      ),
    ]
    let settings = tiles.map { title, symbol, summary, isOn, command in
      MenuTile(id: title, symbol: symbol, summary: summary, isOn: isOn) { [weak self] in
        self?.apply(command($0))
      }
    }
    guard let app = NSWorkspace.shared.frontmostApplication, let bundleID = app.bundleIdentifier,
      app.processIdentifier != ProcessInfo.processInfo.processIdentifier, app.activationPolicy == .regular
    else {
      return settings
    }
    let name = app.localizedName ?? bundleID
    return settings + [
      MenuTile(
        id: "Manage \(name)", symbol: "macwindow.badge.plus",
        summary: "Puts the windows of \(name) in the grid. Off: Gridlock leaves \(name) alone.",
        isOn: isManaged(bundleID)
      ) { [weak self] in self?.apply(.manages(bundleID: bundleID, isOn: $0)) }
    ]
  }

  /// The version for the menu header, such as `v1.2 beta`.
  private var versionText: String {
    let info = Bundle.main.infoDictionary ?? [:]
    let version = info["CFBundleShortVersionString"] as? String ?? "?"
    let label = info["GridlockVersionLabel"] as? String ?? ""
    return label.isEmpty ? "v\(version)" : "v\(version) \(label)"
  }

  /// "Scratchpad": shows or hides the scratchpad, with its window count. `nil` while it is empty.
  private func scratchpadItem(_ engine: Engine) -> NSMenuItem? {
    let count = engine.state.scratchpad.count
    guard count > 0 else {
      return nil
    }
    let verb = engine.state.scratchpadDisplay == nil ? "Show" : "Hide"
    let entry = item("\(verb) scratchpad (\(count))", #selector(toggleScratchpad))
    return withSymbol(entry, "rectangle.inset.filled.on.rectangle")
  }

  @objc private func toggleScratchpad() {
    engine?.send(.toggleScratchpad)
  }

  /// With `managed-apps` set, edits that list; otherwise edits `ignored-apps`.
  private func setManaged(_ bundleID: String, isOn: Bool) {
    if let managed = applied.managedApps {
      let next = isOn ? managed.filter { $0 != bundleID } + [bundleID] : managed.filter { $0 != bundleID }
      loader.set("managed-apps", to: tomlStringArray(next))
    } else {
      let ignored = applied.ignoredApps
      let next = isOn ? ignored.filter { $0 != bundleID } : ignored.filter { $0 != bundleID } + [bundleID]
      loader.set("ignored-apps", to: tomlStringArray(next))
    }
    reloadConfig()
  }

  /// "Split ratio" of one workspace: the ratio of its two top-level parts. `nil` when the top split
  /// does not have two parts. The choice is saved with the workspace's layout edits.
  private func ratioItem(_ workspace: Workspace) -> NSMenuItem? {
    guard case .split(_, let ratios, let children) = workspace.layout, children.count == 2 else {
      return nil
    }
    // Each wide-first ratio also comes reversed, so either part can be the bigger one.
    let wide: [(Int, Int)] = [(3, 2), (2, 1), (3, 1)]
    let parts = wide.reversed().map { ($0.1, $0.0) } + [(1, 1)] + wide
    let choices = parts.map { ("\($0.0):\($0.1)", Double($0.0) / Double($0.0 + $0.1)) }
    let submenu = NSMenu()
    for (title, ratio) in choices {
      let entry = item(title, #selector(setRatio(_:)))
      entry.representedObject = RatioChoice(workspace: workspace.name, ratio: ratio)
      entry.state = abs(ratios[0] - ratio) < 0.01 ? .on : .off
      submenu.addItem(entry)
    }
    let current = choices.first { abs(ratios[0] - $0.1) < 0.01 }?.0 ?? String(format: "%.2f", ratios[0])
    let parent = NSMenuItem(title: "Split ratio: \(current)", action: nil, keyEquivalent: "")
    parent.submenu = submenu
    return withSymbol(parent, "rectangle.split.2x1")
  }

  /// "Fixed grid": turns the fixed grid of the workspace in `representedObject` on or off.
  @objc private func toggleFixedLayout(_ sender: NSMenuItem) {
    guard let workspace = sender.representedObject as? String else {
      return
    }
    engine?.send(.setFixedLayout(workspace: workspace, isOn: sender.state != .on))
  }

  @objc private func setRatio(_ sender: NSMenuItem) {
    guard let choice = sender.representedObject as? RatioChoice else {
      return
    }
    engine?.send(.setRatios(workspace: choice.workspace, ratios: [choice.ratio, 1 - choice.ratio]))
  }

  /// Opens the blueprint window on the display of the menu section. The choice applies to the
  /// workspace that is visible on that display when the user clicks Apply.
  @objc private func showBlueprints(_ sender: NSMenuItem) {
    guard let target = sender.representedObject as? BlueprintTarget else {
      return
    }
    let display = target.display
    let visibleWorkspace = { [weak self] in self?.engine?.state.activeWorkspaces[display] }
    blueprintWindow = BlueprintWindowController(
      blueprints: applied.blueprints, displayName: target.name,
      screen: NSScreen.screens.first { displayID(of: $0) == display },
      onApply: { [weak self] blueprint in
        if let workspace = visibleWorkspace() {
          self?.engine?.applyBlueprint(blueprint, to: workspace)
        }
      },
      onReset: { [weak self] in
        guard let self, let workspace = visibleWorkspace() else {
          return
        }
        engine?.send(
          .applyLayout(
            workspace: workspace, layout: applied.baseLayout(of: workspace), slots: [:], placements: [:]))
      })
    blueprintWindow?.show()
  }

  /// The user defaults key of debug mode. A debug aid, so it stays out of the TOML file.
  private static let debugKey = "showsWindowIDs"
  /// The user defaults key of the focus border. A display preference, so it stays out of the TOML.
  private static let focusBorderKey = "showsFocusBorder"
  /// The user defaults key of the tab previews. On by default; previews still need Screen Recording.
  private static let tabPreviewsKey = "showsTabPreviews"
  private static var showsTabPreviews: Bool {
    UserDefaults.standard.object(forKey: tabPreviewsKey) as? Bool ?? true
  }

  // MARK: Settings window

  @objc private func showSettings() {
    if settings == nil {
      settings = SettingsWindowController(
        model: SettingsModel(values: settingsValues()) { [weak self] in self?.apply($0) })
    }
    refreshSettings()
    settings?.show()
  }

  private func settingsValues() -> SettingsValues {
    SettingsValues(
      gap: Int(applied.settings.gap), headerHeight: Int(applied.settings.headerHeight),
      isRounded: applied.roundedCorners, fillsCorners: applied.cornerFill,
      hasRandomTints: overlay?.hasRandomTints ?? false,
      fadesUnfocusedTints: overlay?.fadesUnfocusedTints ?? false,
      splitsBrowserTabs: applied.splitBrowserTabs, snapsToCursor: applied.snapsToCursor,
      showsWindowIDs: UserDefaults.standard.bool(forKey: Self.debugKey),
      showsFocusBorder: UserDefaults.standard.bool(forKey: Self.focusBorderKey),
      showsTabPreviews: Self.showsTabPreviews,
      opensAtLogin: SMAppService.mainApp.status == .enabled,
      isControlSocketOn: socket != nil, socketPath: Self.socketURL.path(percentEncoded: false),
      isTelemetryOn: isTelemetryEnabled, syncsWithICloud: cloudSync.isEnabled,
      isICloudAvailable: CloudConfigSync.isAvailable, checksForUpdates: updater?.automaticallyChecks ?? false,
      managedApps: applied.managedApps, ignoredApps: applied.ignoredApps,
      keyOverrides: loader.config.keyOverrides, takenChords: takenChords, keysAlert: keysAlert)
  }

  private func refreshSettings() {
    settings?.model.values = settingsValues()
  }

  /// A change on the Welcome page shows in an open Settings window.
  @objc private func telemetryChanged() {
    refreshSettings()
  }

  /// Writes a setting where it lives. TOML keys go through the loader, so the file stays the one
  /// source of those settings.
  private func apply(_ command: SettingsCommand) {
    switch command {
    case .gap(let gap):
      setConfigKey("gap", to: "\(gap)")
    case .headerHeight(let height):
      setConfigKey("header-height", to: "\(height)")
    case .rounded(let isOn):
      setConfigKey("rounded-corners", to: "\(isOn)")
    case .fillsCorners(let isOn):
      // Turning the fill on asks for Screen Recording when Gridlock does not have it yet.
      if isOn, !hasScreenRecordingAccess() {
        CGRequestScreenCaptureAccess()
      }
      setConfigKey("corner-fill", to: "\(isOn)")
    case .splitsBrowserTabs(let isOn):
      setConfigKey("split-browser-tabs", to: "\(isOn)")
    case .snapsToCursor(let isOn):
      setConfigKey("snap-to-cursor", to: "\(isOn)")
    case .manages(let bundleID, let isOn):
      setManaged(bundleID, isOn: isOn)
    case .randomTints(let isOn):
      overlay?.hasRandomTints = isOn
      gridlockLog("gridlock: random tints \(isOn ? "on" : "off")")
    case .fadeTints(let isOn):
      overlay?.fadesUnfocusedTints = isOn
      gridlockLog("gridlock: fade unfocused tints \(isOn ? "on" : "off")")
    case .focusBorder(let isOn):
      UserDefaults.standard.set(isOn, forKey: Self.focusBorderKey)
      overlay?.showsFocusBorder = isOn
      gridlockLog("gridlock: focus border \(isOn ? "on" : "off")")
    case .tabPreviews(let isOn):
      UserDefaults.standard.set(isOn, forKey: Self.tabPreviewsKey)
      overlay?.showsTabPreviews = isOn
      if isOn && !hasScreenRecordingAccess() {
        CGRequestScreenCaptureAccess()
      }
    case .opensAtLogin(let isOn):
      setOpensAtLogin(isOn)
    case .controlSocket(let isOn):
      setControlSocket(isOn)
    case .telemetry(let isOn):
      setTelemetry(isOn)
    case .checksForUpdates(let isOn):
      updater?.automaticallyChecks = isOn
    case .showsWindowIDs(let isOn):
      UserDefaults.standard.set(isOn, forKey: Self.debugKey)
      overlay?.showsWindowIDs = isOn
      gridlockLog("gridlock: debug window IDs \(isOn ? "on" : "off")")
    case .bindKey(let command, let chord, let replacing):
      editKeys(for: command) { try rebinding(command, to: chord, overrides: $0, replacing: replacing) }
    case .resetKeys:
      editKeys(for: nil) { _ in [:] }
    case .recordsKeys(let isOn):
      isRecordingKeys = isOn
      if isOn {
        hotkeys?.unregisterAll()
        overlay?.keymap = [:]
      } else if let engine, engine.isManaging {
        startHotkeys(applied.keymap, engine: engine)
      }
      gridlockLog("hotkeys: recorder \(isOn ? "listens, hotkeys off" : "done")")
    case .dismissKeysAlert:
      keysAlert = nil
    case .iCloudSync(let isOn):
      cloudSync.setEnabled(isOn)
      reloadConfig()
    case .openConfig:
      loader.createTemplateIfMissing()
      NSWorkspace.shared.open(ConfigLoader.url)
    case .reloadConfig:
      reloadConfig()
    case .openLog:
      NSWorkspace.shared.open(logURL)
    case .dumpState:
      engine.map(dump)
    }
    refreshSettings()
  }

  /// Adds Gridlock to the login items, or removes it. When the user turned Gridlock off in System
  /// Settings, `register` asks for approval there, so that pane opens.
  private func setOpensAtLogin(_ isOn: Bool) {
    let service = SMAppService.mainApp
    do {
      if isOn {
        try service.register()
      } else {
        try service.unregister()
      }
      gridlockLog("gridlock: open at login \(isOn ? "on" : "off")")
    } catch {
      gridlockLog("gridlock: open at login not changed: \(error)")
    }
    if service.status == .requiresApproval {
      SMAppService.openSystemSettingsLoginItems()
    }
  }

  /// Writes the `[keys]` table and reloads. A conflict or a failed write opens the tab's alert.
  ///
  /// - Parameters:
  ///   - command: The command that the edit binds, for the conflict alert.
  ///   - transform: Gets the `[keys]` table on disk and returns the new one.
  private func editKeys(for command: String?, _ transform: ([String: String]) throws -> [String: String]) {
    do {
      try loader.editKeys(transform)
      keysAlert = nil
      reloadConfig()
    } catch KeymapError.chordInUse(let chord, let owner) where command != nil {
      keysAlert = .conflict(command: command ?? "", chord: chord, owner: owner)
    } catch {
      gridlockLog("config: hotkey not saved: \(error)")
      keysAlert = .failed("\(error)")
    }
  }

  private func setConfigKey(_ key: String, to value: String) {
    loader.set(key, to: value)
    reloadConfig()
  }

  /// "Setup": the onboarding checks. A failing check opens its System Settings pane.
  private func setupItem() -> NSMenuItem {
    let checks = runSetupChecks(
      displays: currentDisplays(), cornerFill: applied.cornerFill, spaces: spacesCheck())
    let failing = checks.filter { !$0.isPassing }.count
    let submenu = NSMenu()
    for check in checks {
      let entry = item(
        check.isPassing ? check.title : "\(check.title): \(check.advice)", #selector(openSettings(_:)))
      entry.state = check.isPassing ? .on : .off
      if !check.isPassing {
        _ = withSymbol(entry, "exclamationmark.triangle")
      }
      entry.representedObject = check.settingsURL
      submenu.addItem(entry)
    }
    let parent = NSMenuItem(
      title: failing == 0 ? "Setup: all checks pass" : "Setup: \(failing) check(s) fail", action: nil,
      keyEquivalent: "")
    parent.submenu = submenu
    return withSymbol(parent, failing == 0 ? "checkmark.shield" : "exclamationmark.shield")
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

  @objc private func quit() {
    NSApp.terminate(nil)
  }

  /// Finds managed windows that the engine lost, then writes every managed window to its cell again.
  @objc private func replaceAllWindows() {
    gridlockLog("gridlock: re-place all windows")
    rescanManagedApps()
    engine?.replaceAll()
  }

  /// Spaces mode ignores a rule's `workspace`: a move to another workspace would switch the user's
  /// Space when the window opens. One log line per rule.
  private func logSpaceScopedRules(_ config: Config) {
    guard spaceControl != nil else {
      return
    }
    for rule in config.rules {
      if case .cell(let workspace?, _) = rule.target {
        gridlockLog("config: rule for \(rule.app) ignores workspace \(workspace) in spaces mode")
      }
    }
  }

  /// Finds the windows of the managed apps that the engine does not know yet.
  private func rescanManagedApps() {
    for app in runningApps() where isManaged(app.bundleIdentifier ?? "") {
      tracker?.rescan(app)
    }
  }

  /// The inputs of the spaces-mode setup checks, or `nil` in parked mode.
  private func spacesCheck() -> SpacesCheck? {
    guard let spaceControl else {
      return nil
    }
    let layout = spaceControl.layout()
    let missing = engine.map { engine in
      engine.state.orderedDisplays.flatMap { display in
        engine.state.workspaces.filter { $0.display == display.id }.dropFirst(
          layout.displays[display.id]?.user.count ?? 0
        ).map(\.name)
      }
    }
    return SpacesCheck(hasShortcuts: hasSpaceShortcuts(), workspacesWithoutSpace: missing ?? [])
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
    overlay?.keymap = [:]
    takenChords = []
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
    return withSymbol(parent, "eye.slash")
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
    menu.addItem(
      hostedMenuItem(
        MenuHeaderView(isManaging: engine?.isManaging == true, status: status, version: versionText)))
    switch loader.status {
    case .defaults:
      menu.addItem(withSymbol(label("Config: defaults (no gridlock.toml)"), "doc.text"))
    case .loaded:
      menu.addItem(withSymbol(label("Config: gridlock.toml"), "doc.text"))
    case .invalid(let message):
      menu.addItem(withSymbol(label("Config error, last valid config in use:"), "exclamationmark.triangle"))
      menu.addItem(label("  \(message)"))
    }
    if let configNotice {
      menu.addItem(label(configNotice))
    }
    switch cloudSync.status {
    case .off:
      break
    case .synced:
      menu.addItem(withSymbol(label("iCloud: in sync"), "icloud"))
    case .downloading:
      menu.addItem(withSymbol(label("iCloud: downloading gridlock.toml"), "icloud.and.arrow.down"))
    case .unavailable:
      menu.addItem(withSymbol(label("iCloud: turn on iCloud Drive to sync"), "icloud.slash"))
    case .failed(let message):
      menu.addItem(withSymbol(label("iCloud sync failed:"), "exclamationmark.icloud"))
      menu.addItem(label("  \(message)"))
    }
    menu.addItem(setupItem())
    menu.addItem(.separator())
    menu.addItem(hostedMenuItem(MenuTilesView(model: MenuTilesModel(tiles: menuTiles()))))
    if let engine, engine.isManaging {
      for entry in displaySections(engine) {
        menu.addItem(entry)
      }
    }
    menu.addItem(.separator())
    if let engine, engine.isManaging, let scratchpad = scratchpadItem(engine) {
      menu.addItem(scratchpad)
    }
    let settingsItem = withSymbol(item("Settings…", #selector(showSettings)), "gearshape")
    settingsItem.keyEquivalent = ","
    menu.addItem(settingsItem)
    menu.addItem(.separator())
    if engine?.isManaging == true {
      let replace = withSymbol(
        item("Re-place all windows", #selector(replaceAllWindows)), "arrow.triangle.2.circlepath")
      replace.toolTip = "Finds windows Gridlock lost and puts every managed window back in its cell"
      menu.addItem(replace)
    }
    menu.addItem(
      withSymbol(item("Restore all windows", #selector(restoreAllWindows)), "arrow.uturn.backward"))
    if let hidden = hiddenItem() {
      menu.addItem(hidden)
    }
    menu.addItem(.separator())
    #if DEBUG
      let editionItem = withSymbol(item("Debug: Pro edition", #selector(toggleEdition)), "ladybug")
      editionItem.state = edition == .pro ? .on : .off
      menu.addItem(editionItem)
    #endif
    menu.addItem(withSymbol(item("Welcome to Gridlock…", #selector(showWelcomeFromMenu)), "hand.wave"))
    if let updater {
      menu.addItem(
        updater.isUpdateWaiting
          ? withSymbol(item("Update available…", #selector(checkForUpdates)), "arrow.down.circle.fill")
          : withSymbol(item("Check for Updates…", #selector(checkForUpdates)), "arrow.down.circle"))
    }
    menu.addItem(withSymbol(item("About Gridlock", #selector(showAbout)), "info.circle"))
    menu.addItem(withSymbol(item("Quit Gridlock", #selector(quit)), "power"))
  }
}

extension AppController: NSApplicationDelegate {
  /// Answers the pending quit once: after the restore, or after `quitTimeout`.
  private func replyToTermination() {
    guard !isTerminationReplied else {
      return
    }
    isTerminationReplied = true
    socket?.stop()
    gridlockLog("gridlock: quit")
    NSApp.reply(toApplicationShouldTerminate: true)
  }

  func applicationWillTerminate(_ notification: Notification) {
    markCleanQuit()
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

/// The display of an "Apply blueprint…" menu item, with its menu name.
private final class BlueprintTarget: NSObject {
  let display: DisplayID
  let name: String

  init(display: DisplayID, name: String) {
    self.display = display
    self.name = name
  }
}

/// A split ratio menu choice for one workspace.

private final class RatioChoice: NSObject {
  let workspace: String
  let ratio: Double

  init(workspace: String, ratio: Double) {
    self.workspace = workspace
    self.ratio = ratio
  }
}
