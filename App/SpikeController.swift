// AI-generated (Claude, Gridlock M0 spike): menu-bar controller that runs the M0 probes.
import AppKit
import GridlockAX

/// Owns the status item, the per-app observers, and the probes listed in PLAN.md M0.
/// Each menu item runs one probe and writes the result to `spikeLogURL`.
@MainActor
final class SpikeController: NSObject {
  private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private let permissionItem = NSMenuItem(title: "Accessibility: checking", action: nil, keyEquivalent: "")
  private let header = HeaderPanelProbe()
  private let sentinels = SpaceSentinels()
  private var observers: [pid_t: AppObserver] = [:]

  /// Builds the menu, installs the Space sentinels, and starts observers once permission exists.
  func start() {
    statusItem.button?.image = NSImage(
      systemSymbolName: "square.grid.2x2", accessibilityDescription: "Gridlock")
    statusItem.menu = makeMenu()
    sentinels.install()
    let center = NSWorkspace.shared.notificationCenter
    center.addObserver(
      self, selector: #selector(appLaunched(_:)), name: NSWorkspace.didLaunchApplicationNotification,
      object: nil)
    center.addObserver(
      self, selector: #selector(appTerminated(_:)), name: NSWorkspace.didTerminateApplicationNotification,
      object: nil)
    center.addObserver(
      self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification,
      object: nil)
    center.addObserver(
      self, selector: #selector(spaceChanged(_:)), name: NSWorkspace.activeSpaceDidChangeNotification,
      object: nil)
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(probeRequested(_:)), name: Self.probeNotification, object: nil)
    spikeLog("spike: started, pid \(ProcessInfo.processInfo.processIdentifier)")
    Task { await waitForPermission() }
  }

  // MARK: Permission and observers

  private func waitForPermission() async {
    var isTrusted = isAccessibilityTrusted(prompt: true)
    while !isTrusted {
      permissionItem.title = "Accessibility: missing (grant in System Settings)"
      try? await Task.sleep(for: .seconds(2))
      isTrusted = isAccessibilityTrusted(prompt: false)
    }
    permissionItem.title = "Accessibility: granted"
    spikeLog("permission: granted")
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
      observe(app)
    }
  }

  private func observe(_ app: NSRunningApplication) {
    let pid = app.processIdentifier
    guard observers[pid] == nil, pid != ProcessInfo.processInfo.processIdentifier else {
      return
    }
    let name = app.localizedName ?? "pid \(pid)"
    let observer = AppObserver(pid: pid) { [weak self] event, element in
      self?.handle(event, element: element, appName: name, pid: pid)
    }
    guard let observer else {
      spikeLog("observer: FAIL cannot observe \(name)")
      return
    }
    observers[pid] = observer
  }

  private func handle(_ event: WindowEvent, element: AXElement, appName: String, pid: pid_t) {
    switch event {
    case .windowCreated:
      observers[pid]?.watchDestroyed(element)
      spikeLog("event: windowCreated \(appName) \(describe(element)) onscreen@0ms=\(isOnscreen(element))")
      // A new window may not be composited yet. The second sample shows whether the
      // onscreen heuristic for native tabs needs a delay.
      Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(300))
        spikeLog(
          "event: windowCreated+300ms \(appName) id=\(idText(element)) onscreen=\(isOnscreen(element))")
      }
    case .elementDestroyed:
      spikeLog("event: destroyed \(appName)")
      header.dropIfTargetGone()
    case .focusedWindowChanged:
      spikeLog("event: focusedWindowChanged \(appName) \(describe(element)) onscreen=\(isOnscreen(element))")
      header.windowChanged(element)
    case .windowMoved, .windowResized:
      header.windowChanged(element)
    }
  }

  @objc private func appLaunched(_ note: Notification) {
    guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
      app.activationPolicy == .regular, isAccessibilityTrusted(prompt: false)
    else {
      return
    }
    observe(app)
  }

  @objc private func appTerminated(_ note: Notification) {
    guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
      return
    }
    observers.removeValue(forKey: app.processIdentifier)?.stop()
    header.dropIfTargetGone()
  }

  @objc private func appActivated(_ note: Notification) {
    header.appActivated()
  }

  @objc private func spaceChanged(_ note: Notification) {
    sentinels.report(reason: "activeSpaceDidChange")
  }

  /// Name of the distributed notification that runs a probe from the command line.
  /// The notification object is the probe name. See PLAN.md, "M0 spike".
  static let probeNotification = Notification.Name("dev.gridlock.spike.probe")

  @objc private func probeRequested(_ note: Notification) {
    let request = (note.object as? String) ?? ""
    if request.hasPrefix("new-tab:") {
      newTabProbe(bundleID: String(request.dropFirst("new-tab:".count)))
      return
    }
    switch request {
    case "dump":
      dumpWindows()
    case "new-tab":
      newTabProbe(bundleID: nil)
    case "spaces":
      reportSpaces()
    default:
      spikeLog("probe: unknown \(request)")
    }
  }

  // MARK: Menu

  private func makeMenu() -> NSMenu {
    let menu = NSMenu()
    menu.addItem(permissionItem)
    menu.addItem(.separator())
    menu.addItem(item("Dump windows", #selector(dumpWindows)))
    menu.addItem(item("Tile frontmost window: left half", #selector(tileLeftHalf)))
    menu.addItem(item("Min-size probe: shrink frontmost to 200×150", #selector(minSizeProbe)))
    menu.addItem(item("Attach header to frontmost window", #selector(attachHeader)))
    menu.addItem(item("Native-tab probe: File > New Tab in frontmost app", #selector(newTabFromMenu)))
    menu.addItem(item("Report Space sentinels", #selector(reportSpaces)))
    menu.addItem(.separator())
    menu.addItem(item("Open spike log", #selector(openLog)))
    menu.addItem(item("Quit Gridlock", #selector(quit)))
    return menu
  }

  private func item(_ title: String, _ action: Selector) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    return item
  }

  // MARK: Probes

  /// Lists every window of every regular app, with the data the native-tab heuristic needs.
  @objc private func dumpWindows() {
    let onscreen = onscreenWindowIDs()
    spikeLog("dump: begin")
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
      let element = AXElement.application(pid: app.processIdentifier)
      for window in element.windows {
        let isVisible = window.windowID.map(onscreen.contains) ?? false
        spikeLog("dump: \(app.localizedName ?? "?") \(describe(window)) onscreen=\(isVisible)")
      }
    }
    spikeLog("dump: end")
  }

  /// Moves and resizes the frontmost window, then reads the frame back.
  @objc private func tileLeftHalf() {
    guard let window = frontmostWindow(), let frame = window.frame, let primary = NSScreen.screens.first
    else {
      spikeLog("tile: FAIL no frontmost window")
      return
    }
    let visible = flipVertical(screen(containing: frame).visibleFrame, primaryHeight: primary.frame.height)
    let target = CGRect(
      x: visible.minX, y: visible.minY, width: (visible.width / 2).rounded(), height: visible.height)
    writeAndReadBack(window, target: target, probe: "tile")
  }

  /// Requests a size below most minimums and logs whether the app accepted it (overflow policy input).
  @objc private func minSizeProbe() {
    guard let window = frontmostWindow(), let frame = window.frame else {
      spikeLog("minsize: FAIL no frontmost window")
      return
    }
    writeAndReadBack(
      window, target: CGRect(origin: frame.origin, size: CGSize(width: 200, height: 150)), probe: "minsize")
  }

  @objc private func attachHeader() {
    guard let window = frontmostWindow() else {
      spikeLog("header: FAIL no frontmost window")
      return
    }
    header.attach(to: window)
  }

  /// Opens a native tab through File > New Tab, then dumps windows.
  ///
  /// - Parameter bundleID: The target app. `nil` targets the frontmost app (the menu item).
  private func newTabProbe(bundleID: String?) {
    let target =
      bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
      ?? NSWorkspace.shared.frontmostApplication
    guard let app = target else {
      spikeLog("newtab: FAIL no target app")
      return
    }
    let element = AXElement.application(pid: app.processIdentifier)
    guard let item = element.menuItem(path: ["File", "New Tab"]) else {
      spikeLog("newtab: FAIL \(app.localizedName ?? "?") has no File > New Tab")
      return
    }
    spikeLog("newtab: \(app.localizedName ?? "?") press=\(item.press().rawValue)")
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(500))
      dumpWindows()
    }
  }

  @objc private func newTabFromMenu() {
    newTabProbe(bundleID: nil)
  }

  @objc private func reportSpaces() {
    sentinels.report(reason: "manual")
  }

  @objc private func openLog() {
    NSWorkspace.shared.open(spikeLogURL)
  }

  @objc private func quit() {
    NSApp.terminate(nil)
  }

  // MARK: Helpers

  private func writeAndReadBack(_ window: AXElement, target: CGRect, probe: String) {
    let error = window.setFrame(target)
    let accepted = window.frame ?? .null
    let isExact = accepted.integral == target.integral
    let isOverflow = accepted.width > target.width || accepted.height > target.height
    let verdict = isExact ? "exact" : (isOverflow ? "OVERFLOW (app minimum size)" : "differs")
    spikeLog(
      "\(probe): id=\(idText(window)) error=\(error.rawValue) requested=\(target) accepted=\(accepted) \(verdict)"
    )
  }

  private func frontmostWindow() -> AXElement? {
    guard let app = NSWorkspace.shared.frontmostApplication else {
      return nil
    }
    return AXElement.application(pid: app.processIdentifier).focusedWindow
  }

  /// Returns the screen that holds the center of an AX-space frame, or the main screen.
  private func screen(containing axFrame: CGRect) -> NSScreen {
    guard let primary = NSScreen.screens.first else {
      return NSScreen.main ?? NSScreen()
    }
    let center = flipVertical(axFrame, primaryHeight: primary.frame.height)
    let point = CGPoint(x: center.midX, y: center.midY)
    return NSScreen.screens.first { $0.frame.contains(point) } ?? primary
  }

  private func isOnscreen(_ window: AXElement) -> Bool {
    window.windowID.map(onscreenWindowIDs().contains) ?? false
  }

  private func idText(_ window: AXElement) -> String {
    window.windowID.map(String.init) ?? "nil"
  }

  private func describe(_ window: AXElement) -> String {
    let frame = window.frame.map { "\($0)" } ?? "nil"
    return
      "id=\(idText(window)) role=\(window.role ?? "?")/\(window.subrole ?? "?") title=\"\(window.title ?? "")\" frame=\(frame) minimized=\(window.isMinimized ?? false)"
  }
}
