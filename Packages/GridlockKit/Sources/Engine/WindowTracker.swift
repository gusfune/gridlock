// AI-generated (Claude, Gridlock M2): turns AX notifications and app lifecycle into engine calls.
import AppKit
import GridlockAX
import GridlockCore

/// Observes every regular app and feeds the engine.
///
/// AX attribute reads run on the app executor, so a hung app cannot block the main thread.
/// The tracker applies these M0 findings:
/// - Finding 2: a new window is sampled for onscreen state after `settleDelay`.
/// - Finding 3: a new element with a known window ID means the old window is gone (ID reuse).
/// - Finding 4: after a destroy event, the engine checks which windows of that app still exist.
@MainActor
public final class WindowTracker: NSObject {
  /// The wait before a new window counts as settled. M0 measured onscreen at 300 ms.
  public static let settleDelay = Duration.milliseconds(300)
  /// The wait before a second existence check after a destroy event. See `handle`.
  public static let destroyRecheckDelay = Duration.milliseconds(600)
  /// How often and how long to retry the AX subscription of an app that is still launching.
  public static let subscribeRetryDelay = Duration.milliseconds(500)
  public static let subscribeAttempts = 40

  private let engine: Engine
  private let backend: AXWindowBackend
  private let log: (String) -> Void
  private let isManagedApp: (String) -> Bool
  private var observers: [Int32: AppObserver] = [:]
  private var mouseUpMonitor: Any?

  /// - Parameter isManagedApp: Takes a bundle ID. Apps for which it returns `false` are not observed.
  public init(
    engine: Engine, backend: AXWindowBackend, log: @escaping (String) -> Void,
    isManagedApp: @escaping (String) -> Bool = { _ in true }
  ) {
    self.engine = engine
    self.backend = backend
    self.log = log
    self.isManagedApp = isManagedApp
  }

  /// Starts observing. Call after the Accessibility grant exists.
  public func start() {
    let center = NSWorkspace.shared.notificationCenter
    center.addObserver(
      self, selector: #selector(appLaunched(_:)), name: NSWorkspace.didLaunchApplicationNotification,
      object: nil)
    center.addObserver(
      self, selector: #selector(appTerminated(_:)), name: NSWorkspace.didTerminateApplicationNotification,
      object: nil)
    // The global monitor handler runs on the main thread.
    // A global event has no window, so its location is in screen coordinates. It is the position
    // of the mouse up, which the cursor can leave before the handler runs.
    mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
      let location = event.locationInWindow
      MainActor.assumeIsolated { self?.engine.mouseReleased(at: cursorLocation(location)) }
    }
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
      observe(app)
    }
  }

  /// Stops all observers and the mouse monitor.
  public func stop() {
    NSWorkspace.shared.notificationCenter.removeObserver(self)
    if let mouseUpMonitor {
      NSEvent.removeMonitor(mouseUpMonitor)
    }
    mouseUpMonitor = nil
    for observer in observers.values {
      observer.stop()
    }
    observers = [:]
  }

  // MARK: Apps

  private func observe(_ app: NSRunningApplication, isNearPosition: Bool = false) {
    let pid = app.processIdentifier
    guard observers[pid] == nil, pid != ProcessInfo.processInfo.processIdentifier else {
      return
    }
    let bundleID = app.bundleIdentifier ?? ""
    guard isManagedApp(bundleID) else {
      return
    }
    let observer = AppObserver(pid: pid) { [weak self] event, element in
      self?.handle(event, element: element, pid: pid, bundleID: bundleID)
    }
    guard let observer else {
      log("tracker: cannot observe \(app.localizedName ?? bundleID)")
      return
    }
    observers[pid] = observer
    scan(pid: pid, bundleID: bundleID, isNearPosition: isNearPosition)
    if !observer.isSubscribed {
      retrySubscribe(observer, name: app.localizedName ?? bundleID, bundleID: bundleID)
    }
  }

  /// Retries the subscription of a launching app until AX accepts it, then scans for the windows the
  /// app opened in the meantime. Without this, a new app never reports its windows.
  private func retrySubscribe(_ observer: AppObserver, name: String, bundleID: String) {
    Task { @MainActor [weak self] in
      for _ in 0..<Self.subscribeAttempts {
        try? await Task.sleep(for: Self.subscribeRetryDelay)
        // The app quit or was released, and a new observer may replace this one.
        guard let self, self.observers[observer.pid] === observer else {
          return
        }
        if observer.subscribe() {
          self.log("tracker: observing \(name) after launch")
          self.scan(pid: observer.pid, bundleID: bundleID)
          return
        }
      }
      self?.log("tracker: \(name) refused window notifications")
    }
  }

  /// Finds windows of `app` that Gridlock missed: windows that were not on screen at launch, or all
  /// windows of an app that just became managed. Found windows go to the cell closest to them.
  public func rescan(_ app: NSRunningApplication) {
    guard app.activationPolicy == .regular else {
      return
    }
    if let observer = observers[app.processIdentifier] {
      // An app that refused the subscription at launch (Preview with no window) may accept it now.
      if !observer.isSubscribed, observer.subscribe() {
        log("tracker: observing \(app.localizedName ?? "app") after activation")
      }
      scan(pid: app.processIdentifier, bundleID: app.bundleIdentifier ?? "", isNearPosition: true)
    } else {
      observe(app, isNearPosition: true)
    }
  }

  /// Rescans every app. Windows of a desktop are not on screen until macOS shows that desktop, so
  /// a desktop switch calls this. Cost: one AX window read per app, on the app executors.
  public func rescanAll() {
    for app in NSWorkspace.shared.runningApplications {
      rescan(app)
    }
  }

  /// Stops observing `app` and releases its windows from the grid.
  public func release(_ app: NSRunningApplication) {
    let pid = app.processIdentifier
    observers.removeValue(forKey: pid)?.stop()
    engine.release(pid: pid)
  }

  /// Reports the existing windows of an app, then its focused window.
  private func scan(pid: Int32, bundleID: String, isNearPosition: Bool = false) {
    let app = AXElement.application(pid: pid)
    backend.executor(for: pid).run(
      { (app.windows.compactMap(WindowRead.init), app.focusedWindow.flatMap(WindowRead.init)) },
      then: { [weak self] windows, focused in
        guard let self else {
          return
        }
        // Window IDs grow, so ID order is creation order, which restore hints match on.
        for read in windows.sorted(by: { $0.id < $1.id })
        where !self.isUnmanaged(read, bundleID: bundleID) {
          self.engine.windowAppeared(
            self.snapshot(read, pid: pid, bundleID: bundleID), isNearPosition: isNearPosition)
        }
        if let focused, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
          !self.isUnmanaged(focused, bundleID: bundleID)
        {
          self.engine.windowFocused(self.snapshot(focused, pid: pid, bundleID: bundleID))
        }
      })
  }

  @objc private func appLaunched(_ note: Notification) {
    guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
      app.activationPolicy == .regular
    else {
      return
    }
    observe(app)
  }

  @objc private func appTerminated(_ note: Notification) {
    guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
      return
    }
    let pid = app.processIdentifier
    observers.removeValue(forKey: pid)?.stop()
    engine.appTerminated(pid: pid)
    backend.removeApp(pid: pid)
  }

  // MARK: Window events

  private func handle(_ event: WindowEvent, element: AXElement, pid: Int32, bundleID: String) {
    switch event {
    case .windowCreated:
      observers[pid]?.watchWindow(element)
      read(element, pid: pid) { [weak self] read in
        guard let self else {
          return
        }
        Task { @MainActor in
          try? await Task.sleep(for: Self.settleDelay)
          guard !self.isUnmanaged(read, bundleID: bundleID) else {
            return
          }
          self.engine.windowAppeared(self.snapshot(read, pid: pid, bundleID: bundleID))
        }
      }
    case .elementDestroyed:
      checkGone(pid: pid)
      // The window server keeps a closing window until its close animation ends (259 ms for TextEdit).
      Task { @MainActor [weak self] in
        try? await Task.sleep(for: Self.destroyRecheckDelay)
        self?.checkGone(pid: pid)
      }
    case .titleChanged:
      backend.executor(for: pid).run(
        { element.windowID.map { ($0, element.title ?? "") } },
        then: { [weak self] result in
          guard let (id, title) = result else {
            return
          }
          self?.engine.titleChanged(id, title: title)
        })
    case .focusedWindowChanged:
      read(element, pid: pid) { [weak self] read in
        // Focus places an unknown window, so a picture-in-picture window must stop here too.
        guard let self, !self.isUnmanaged(read, bundleID: bundleID) else {
          return
        }
        self.engine.windowFocused(self.snapshot(read, pid: pid, bundleID: bundleID))
      }
    case .windowMoved, .windowResized:
      backend.executor(for: pid).run(
        { element.windowID.flatMap { id in element.frameReport.map { (id, $0) } } },
        then: { [weak self] result in
          guard let (id, report) = result else {
            return
          }
          let isDragging = NSEvent.pressedMouseButtons & 1 != 0
          self?.engine.windowMoved(id, report: report, cursor: isDragging ? cursorLocation() : nil)
        })
    }
  }

  private func checkGone(pid: Int32) {
    engine.windowsMaybeGone(pid: pid)
    backend.removeMissing(pid: pid)
  }

  /// Reads a window on the app executor. A known ID on a new element means the old window is gone.
  private func read(
    _ element: AXElement, pid: Int32, then: @escaping @MainActor @Sendable (WindowRead) -> Void
  ) {
    backend.executor(for: pid).run(
      { WindowRead(element) },
      then: { [weak self] read in
        guard let self, let read else {
          return
        }
        if let known = self.backend.element(of: read.id), !CFEqual(known.raw, read.element.raw) {
          self.log("tracker: window ID \(read.id) reused by a new element")
          self.engine.windowGone(read.id)
        }
        then(read)
      })
  }

  /// Windows already logged as unmanaged. Each activation rescans the app, so the log names a
  /// window only once.
  private var loggedUnmanagedWindows: Set<WindowID> = []

  /// `true` for a window Gridlock leaves alone, even in a managed app: a system window such as
  /// Finder's copy progress (`isNeverManaged`), or a window above the normal layer. Chrome's
  /// picture-in-picture, for example, stays above every cell, so it cannot share a cell as a tab.
  private func isUnmanaged(_ read: WindowRead, bundleID: String) -> Bool {
    let reason: String
    if isNeverManaged(bundleID: bundleID, identifier: read.identifier) {
      reason = "is a system window (\(read.identifier))"
    } else if isAboveNormalLayer(read.id) {
      reason = "is above the normal layer"
    } else {
      return false
    }
    if loggedUnmanagedWindows.insert(read.id).inserted {
      log("tracker: \(bundleID) window \(read.id) \(reason), not managed")
    }
    return true
  }

  /// Registers the element with the backend and builds the engine input.
  private func snapshot(_ read: WindowRead, pid: Int32, bundleID: String) -> WindowSnapshot {
    backend.register(read.element, id: read.id, pid: pid)
    let info = WindowInfo(
      id: read.id, bundleID: bundleID, title: read.title, role: read.role, subrole: read.subrole,
      hasZoomButton: read.hasZoomButton)
    return WindowSnapshot(info: info, pid: pid, report: read.report, isOnscreen: backend.isOnscreen(read.id))
  }
}

/// App windows that look like standard windows but are transient system UI, by bundle ID and
/// `AXIdentifier`. Gridlock never manages them, even when the user opts the app in.
private let neverManagedWindows: [String: Set<String>] = [
  // The copy, move, and delete progress window. Its title is localized; the identifier is not.
  "com.apple.finder": ["Progress"]
]

/// `true` when the window of `bundleID` with `identifier` is in `neverManagedWindows`.
func isNeverManaged(bundleID: String, identifier: String) -> Bool {
  neverManagedWindows[bundleID]?.contains(identifier) ?? false
}

/// The attributes of one window, read in one pass on the app executor.
private struct WindowRead: Sendable {
  let element: AXElement
  let id: WindowID
  let role: String
  let subrole: String
  let title: String
  let identifier: String
  let hasZoomButton: Bool
  let report: FrameReport

  /// Returns `nil` for elements that are not live windows.
  nonisolated init?(_ element: AXElement) {
    guard let id = element.windowID, let report = element.frameReport else {
      return nil
    }
    self.element = element
    self.id = id
    role = element.role ?? ""
    subrole = element.subrole ?? ""
    title = element.title ?? ""
    identifier = element.identifier ?? ""
    hasZoomButton = element.hasZoomButton
    self.report = report
  }
}

/// Converts a screen location in AppKit coordinates, by default the cursor, to AX coordinates.
@MainActor
public func cursorLocation(_ location: CGPoint = NSEvent.mouseLocation) -> CGPoint {
  CGPoint(x: location.x, y: (NSScreen.screens.first?.frame.height ?? 0) - location.y)
}
