import CoreGraphics
import GridlockAX
import Testing

@testable import GridlockCore
@testable import GridlockEngine

/// A backend that queues completions until `flush()`, like the async AX executors.
/// It applies a per-window minimum size, so tests can produce overflow.
@MainActor
private final class FakeBackend: WindowBackend {
  var frames: [WindowID: CGRect] = [:]
  var minimumSizes: [WindowID: CGSize] = [:]
  var offscreen: Set<WindowID> = []
  var gone: Set<WindowID> = []
  var writes: [WindowWrite] = []
  var raises: [WindowID] = []
  var focused: [WindowID] = []
  var minimized: Set<WindowID> = []
  /// The title-bar buttons relative to the window origin. A window not in the map has none.
  var buttons: [WindowID: CGRect] = [:]
  private var pending: [@MainActor () -> Void] = []
  /// Tab moves the engine asked for. A test answers them with `answerDetach`.
  private(set) var detaches: [(window: WindowID, completion: @MainActor @Sendable (TabDetach) -> Void)] = []

  func setFrame(
    _ frame: CGRect, of window: WindowID, completion: @escaping @MainActor @Sendable (CGRect?) -> Void
  ) {
    writes.append(WindowWrite(id: window, frame: frame))
    pending.append { [self] in
      guard !gone.contains(window) else {
        completion(nil)
        return
      }
      let minimum = minimumSizes[window] ?? .zero
      let accepted = CGRect(
        origin: frame.origin,
        size: CGSize(width: max(frame.width, minimum.width), height: max(frame.height, minimum.height)))
      frames[window] = accepted
      completion(accepted)
    }
  }

  /// Windows whose restore fails: the write leaves them where they are.
  var failsRestore: Set<WindowID> = []

  func restore(_ record: HideRecord, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
    writes.append(WindowWrite(id: record.window, frame: record.restore))
    pending.append { [self] in
      guard !gone.contains(record.window), !failsRestore.contains(record.window) else {
        completion(false)
        return
      }
      minimized.remove(record.window)
      frames[record.window] = record.restore
      completion(true)
    }
  }

  func readFrame(of window: WindowID, completion: @escaping @MainActor @Sendable (FrameReport?) -> Void) {
    pending.append { [self] in
      completion(frames[window].map { FrameReport(frame: $0, isFullScreen: false) })
    }
  }

  func setMinimized(_ isMinimized: Bool, of window: WindowID) {
    if isMinimized {
      minimized.insert(window)
    } else {
      minimized.remove(window)
    }
  }

  func raise(_ window: WindowID) {
    raises.append(window)
  }

  func focus(_ window: WindowID) {
    focused.append(window)
  }

  func exists(_ window: WindowID) -> Bool {
    !gone.contains(window)
  }

  func isOnscreen(_ window: WindowID) -> Bool {
    !offscreen.contains(window)
  }

  var frontToBack: [WindowID] = []

  func windowOrder() -> [WindowID] {
    frontToBack
  }

  func readTitleBarButtons(of window: WindowID, completion: @escaping @MainActor @Sendable (CGRect?) -> Void)
  {
    pending.append { [self] in
      completion(buttons[window])
    }
  }

  func detachTab(
    of window: WindowID, bundleID: String, completion: @escaping @MainActor @Sendable (TabDetach) -> Void
  ) {
    detaches.append((window, completion))
  }

  /// Answers the oldest open tab move.
  func answerDetach(_ result: TabDetach) {
    detaches.removeFirst().completion(result)
  }

  var pendingCount: Int { pending.count }

  func flushOne() {
    pending.removeFirst()()
  }

  /// Runs queued completions, including those queued by earlier completions.
  func flush() {
    while !pending.isEmpty {
      pending.removeFirst()()
    }
  }
}

private struct WindowWrite: Equatable {
  let id: WindowID
  let frame: CGRect
}

/// Display 1000×600, gap 8, header 24, layout `code | chat`.
private let codeWindow = CGRect(x: 8, y: 32, width: 488, height: 560)
private let chatWindow = CGRect(x: 504, y: 32, width: 488, height: 560)
private let elsewhere = CGRect(x: 100, y: 100, width: 400, height: 300)
private let code = CellRef(workspace: "dev", cell: "code")
private let chat = CellRef(workspace: "dev", cell: "chat")
private let inCode = CGPoint(x: 100, y: 100)
private let inChat = CGPoint(x: 700, y: 100)

@MainActor
private func makeEngine(rules extra: [Rule] = []) throws -> (Engine, FakeBackend) {
  let state = State(
    settings: FrameSettings(gap: 8, headerHeight: 24),
    displays: [Display(id: "main", frame: CGRect(x: 0, y: 0, width: 1000, height: 600))],
    workspaces: [
      Workspace(
        name: "dev", display: "main", layout: try parseLayout("h(cell:code, cell:chat)"),
        tabbedCells: ["code"]),
      Workspace(name: "mail", display: "main", layout: try parseLayout("cell:inbox")),
    ],
    rules: [try Rule(app: "com.tinyspeck.slackmacgap", target: .cell(workspace: nil, cell: "chat"))] + extra)
  let backend = FakeBackend()
  return (Engine(state: state, backend: backend), backend)
}

private func snapshot(
  _ id: WindowID, pid: Int32 = 100, app: String = "dev.zed.Zed", frame: CGRect = elsewhere,
  isOnscreen: Bool = true, isFullScreen: Bool = false
) -> WindowSnapshot {
  WindowSnapshot(
    info: WindowInfo(
      id: id, bundleID: app, title: "w\(id)", role: "AXWindow", subrole: "AXStandardWindow",
      hasZoomButton: true),
    pid: pid, report: FrameReport(frame: frame, isFullScreen: isFullScreen), isOnscreen: isOnscreen)
}

private func moved(_ frame: CGRect) -> FrameReport {
  FrameReport(frame: frame, isFullScreen: false)
}

@MainActor
@Suite("Engine")
struct EngineTests {
  @Test("places a new window in its cell and raises it")
  func placement() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    engine.windowAppeared(snapshot(2, app: "com.tinyspeck.slackmacgap"))
    backend.flush()
    #expect(backend.writes == [WindowWrite(id: 1, frame: codeWindow), WindowWrite(id: 2, frame: chatWindow)])
    #expect(backend.raises == [1, 2])
    #expect(backend.frames[1] == codeWindow)
  }

  @Test("does not place offscreen, full-screen, or known windows (M0 finding 7)")
  func notPlaced() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1, isOnscreen: false))
    engine.windowAppeared(snapshot(2, isFullScreen: true))
    engine.windowAppeared(snapshot(3))
    backend.flush()
    engine.windowAppeared(snapshot(3, app: "com.tinyspeck.slackmacgap"))
    #expect(backend.writes == [WindowWrite(id: 3, frame: codeWindow)])
    #expect(engine.state.cell(of: 1) == nil && engine.state.cell(of: 2) == nil)
  }

  @Test("ignores the echo of its own write and moves while a write is in flight")
  func echo() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    engine.windowMoved(1, report: moved(elsewhere), cursor: nil)
    backend.flush()
    engine.windowMoved(1, report: moved(codeWindow.offsetBy(dx: 0.5, dy: 0)), cursor: nil)
    #expect(backend.writes.count == 1)
  }

  @Test("snaps back an unexpected move, then gives up on an app that keeps moving")
  func snapBack() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    backend.flush()
    for _ in 0..<Engine.maxSnapBacks {
      engine.windowMoved(1, report: moved(elsewhere), cursor: nil)
      backend.flush()
    }
    #expect(backend.writes.count == 1 + Engine.maxSnapBacks)
    #expect(backend.writes.last == WindowWrite(id: 1, frame: codeWindow))

    engine.windowMoved(1, report: moved(elsewhere), cursor: nil)
    engine.windowMoved(1, report: moved(elsewhere), cursor: nil)
    #expect(backend.writes.count == 1 + Engine.maxSnapBacks)
  }

  @Test("waits for mouse up before it snaps back a window resized with the mouse")
  func drag() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    backend.flush()
    backend.frames[1] = elsewhere
    engine.windowMoved(1, report: moved(elsewhere), cursor: inChat)
    #expect(backend.writes.count == 1)
    #expect(engine.dropTarget == nil)
    engine.mouseReleased(at: inChat)
    backend.flush()
    #expect(backend.writes.count == 2)
    #expect(backend.frames[1] == codeWindow)
    #expect(engine.state.cell(of: 1) == code)
  }

  @Test("a window dragged over another cell shows the drop target and moves there on mouse up")
  func dragToAssign() throws {
    let (engine, backend) = try makeEngine()
    var changes = 0
    engine.onChange = { changes += 1 }
    engine.windowAppeared(snapshot(1))
    backend.flush()
    let dragged = codeWindow.offsetBy(dx: 300, dy: 20)
    backend.frames[1] = dragged
    engine.windowMoved(1, report: moved(codeWindow.offsetBy(dx: 10, dy: 0)), cursor: inCode)
    #expect(engine.dropTarget == nil)
    engine.windowMoved(1, report: moved(dragged), cursor: inChat)
    #expect(engine.dropTarget == chat)
    #expect(engine.dropFrame == CGRect(x: 504, y: 8, width: 488, height: 584))
    let before = changes
    engine.mouseReleased(at: inChat)
    backend.flush()
    #expect(engine.dropTarget == nil && changes > before)
    #expect(engine.state.cell(of: 1) == chat)
    // The emptied code cell goes away, so chat takes the whole display.
    #expect(backend.frames[1] == CGRect(x: 8, y: 32, width: 984, height: 560))
    #expect(backend.focused == [1])
  }

  @Test("a window dropped back on its own cell snaps back")
  func dragToSameCell() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    backend.flush()
    backend.frames[1] = codeWindow.offsetBy(dx: 40, dy: 40)
    engine.windowMoved(1, report: moved(codeWindow.offsetBy(dx: 40, dy: 40)), cursor: inCode)
    engine.mouseReleased(at: inCode)
    backend.flush()
    #expect(engine.state.cell(of: 1) == code)
    #expect(backend.frames[1] == codeWindow)
  }

  @Test("a header tab drop assigns its window; a header drop swaps the cells; own-cell drops do nothing")
  func headerDrops() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    engine.windowAppeared(snapshot(2))
    engine.windowAppeared(snapshot(3, app: "com.tinyspeck.slackmacgap"))
    backend.flush()
    engine.dragMoved(.window(1), to: inChat)
    #expect(engine.dropTarget == chat)
    engine.dragMoved(.window(1), to: inCode)
    #expect(engine.dropTarget == nil)
    #expect(!engine.dragEnded(.window(1), at: inCode))
    #expect(engine.dragEnded(.window(1), at: inChat))
    #expect(engine.state.contents(of: chat)?.windows == [3, 1])
    #expect(!engine.dragEnded(.cell(code), at: CGPoint(x: 2000, y: 100)))
    #expect(engine.dragEnded(.cell(code), at: inChat))
    #expect(engine.state.contents(of: code)?.windows == [3, 1])
    #expect(engine.state.contents(of: chat)?.windows == [2])
    #expect(engine.dropTarget == nil)
  }

  @Test("cells on a suspended display are not drop targets")
  func dropSuspended() throws {
    let (engine, _) = try makeEngine()
    engine.setSuspended("main", true)
    #expect(engine.cell(at: inChat) == nil)
  }

  @Test("overflow: retries once, anchors at the cell top-left, and does not loop")
  func overflow() throws {
    let (engine, backend) = try makeEngine()
    let minimum = CGSize(width: 668, height: 400)
    let anchored = CGRect(origin: codeWindow.origin, size: CGSize(width: 668, height: 560))
    backend.minimumSizes[1] = minimum
    engine.windowAppeared(snapshot(1))
    backend.flush()
    #expect(
      backend.writes == [
        WindowWrite(id: 1, frame: codeWindow), WindowWrite(id: 1, frame: codeWindow),
        WindowWrite(id: 1, frame: anchored),
      ])

    engine.windowMoved(1, report: moved(anchored), cursor: nil)
    #expect(backend.writes.count == 3)

    engine.windowMoved(1, report: moved(elsewhere), cursor: nil)
    backend.flush()
    #expect(backend.writes.last == WindowWrite(id: 1, frame: anchored))
    #expect(backend.writes.count == 4)
  }

  @Test("removes windows that no longer exist after a destroy event or app quit")
  func gone() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    engine.windowAppeared(snapshot(2))
    engine.windowAppeared(snapshot(3, pid: 200))
    backend.gone = [2]
    engine.windowsMaybeGone(pid: 100)
    #expect(engine.state.contents(of: code)?.windows == [1, 3])
    engine.appTerminated(pid: 100)
    #expect(engine.state.contents(of: code)?.windows == [3])
  }

  @Test("a native tab at the same frame takes the slot of the window that went offscreen (M0 finding 8)")
  func nativeTab() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    engine.windowAppeared(snapshot(2))
    backend.flush()
    backend.offscreen = [1]
    engine.windowAppeared(snapshot(3, frame: codeWindow))
    #expect(engine.state.contents(of: code)?.windows == [3, 2])

    engine.windowAppeared(snapshot(4, pid: 200, frame: codeWindow))
    #expect(engine.state.contents(of: code)?.windows == [3, 2, 4])
  }

  @Test("focus makes a window the active tab, and an unknown focused window is placed")
  func focus() throws {
    let (engine, _) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    engine.windowAppeared(snapshot(2))
    engine.windowFocused(snapshot(1))
    #expect(engine.state.contents(of: code)?.active == 1)
    engine.windowFocused(snapshot(3))
    #expect(engine.state.contents(of: code)?.active == 3)
  }

  @Test("a suspended display ignores new windows and moves, and reconciles on resume")
  func suspend() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    backend.flush()
    engine.setSuspended("main", true)
    engine.windowAppeared(snapshot(2))
    backend.frames[1] = elsewhere
    engine.windowMoved(1, report: moved(elsewhere), cursor: nil)
    #expect(backend.writes.count == 1)
    #expect(engine.state.cell(of: 2) == nil)

    engine.setSuspended("main", false)
    backend.flush()
    #expect(backend.writes.count == 2)
    #expect(backend.frames[1] == codeWindow)
  }

  @Test("headers show the cell tabs, the focus, and live titles; a suspended display hides them")
  func headers() throws {
    let (engine, backend) = try makeEngine()
    var changes = 0
    engine.onChange = { changes += 1 }
    engine.start()
    #expect(engine.headers.map(\.cell.cell) == ["chat", "code"])
    engine.windowAppeared(snapshot(1))
    engine.windowAppeared(snapshot(2))
    backend.flush()
    engine.titleChanged(1, title: "main.swift")
    let header = try #require(engine.headers.first { $0.cell == code })
    #expect(header.tabs.map(\.title) == ["main.swift", "w2"])
    #expect(header.activeWindow == 2 && header.isFocused && !header.isOverflowing)
    #expect(header.frame == CGRect(x: 8, y: 8, width: 488, height: 24))
    // Start, two new windows, two settled frames, and the title.
    #expect(changes == 6)
    engine.setSuspended("main", true)
    #expect(engine.headers.isEmpty)
  }

  @Test("an empty cell reports its body frame and slot apps; a cell with tabs has no body frame")
  func emptyCellBody() throws {
    let (engine, backend) = try makeEngine()
    engine.start()
    engine.windowAppeared(snapshot(1))
    backend.flush()
    #expect(engine.headers.first { $0.cell == code }?.bodyFrame == nil)
    #expect(engine.headers.first { $0.cell == chat }?.bodyFrame == chatWindow)
    #expect(engine.headers.first { $0.cell == chat }?.slotApps == [])
  }

  @Test("a header shows the fixed setting of its workspace")
  func fixedHeader() throws {
    let (engine, _) = try makeEngine()
    engine.start()
    #expect(engine.headers.allSatisfy { !$0.isFixedLayout })
    engine.send(.setFixedLayout(workspace: "dev", isOn: true))
    #expect(engine.headers.count == 2 && engine.headers.allSatisfy(\.isFixedLayout))
  }

  @Test("applyBlueprint moves windows into the cells of their apps")
  func applyBlueprint() throws {
    let (engine, backend) = try makeEngine()
    engine.start()
    engine.windowAppeared(snapshot(1, app: "com.apple.Safari"))
    engine.windowAppeared(snapshot(2, pid: 200, app: "dev.zed.Zed"))
    backend.flush()
    let blueprint = try #require(builtInBlueprints.first { $0.name == "Code" })
    engine.applyBlueprint(blueprint, to: "dev")
    backend.flush()
    let editor = CellRef(workspace: "dev", cell: "editor")
    let terminal = CellRef(workspace: "dev", cell: "terminal")
    #expect(engine.state.cell(of: 1) == CellRef(workspace: "dev", cell: "browser"))
    #expect(engine.state.cell(of: 2) == editor)
    let empty = try #require(engine.headers.first { $0.cell == terminal })
    #expect(empty.bodyFrame != nil)
    #expect(empty.slotApps == appGroups["terminal"])
  }

  @Test("replaceAll writes every placed window to its cell again")
  func replaceAll() throws {
    let (engine, backend) = try makeEngine()
    engine.start()
    engine.windowAppeared(snapshot(1))
    backend.flush()
    backend.frames[1] = elsewhere
    let before = backend.writes.count
    engine.replaceAll()
    backend.flush()
    #expect(backend.writes.count == before + 1)
    #expect(backend.frames[1] == codeWindow)
  }

  @Test("a command gives keyboard focus to the active window of the focused cell; OS events do not")
  func commandFocus() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    engine.windowAppeared(snapshot(2, app: "com.tinyspeck.slackmacgap"))
    #expect(backend.focused.isEmpty)
    engine.send(.focusCell(.right))
    engine.send(.selectTab(code, index: 0))
    #expect(backend.focused == [2, 1])
  }

  @Test("the header of an overflowing window shows the badge")
  func overflowBadge() throws {
    let (engine, backend) = try makeEngine()
    backend.minimumSizes[1] = CGSize(width: 668, height: 400)
    engine.start()
    engine.windowAppeared(snapshot(1))
    backend.flush()
    #expect(engine.headers.first { $0.cell == code }?.isOverflowing == true)
  }

  @Test("fit grows the cell to the size the window accepts and clears the badge")
  func fitOverflow() throws {
    let (engine, backend) = try makeEngine()
    backend.minimumSizes[1] = CGSize(width: 668, height: 400)
    engine.start()
    engine.windowAppeared(snapshot(1))
    backend.flush()
    engine.fitOverflow(in: code)
    backend.flush()
    #expect(engine.headers.first { $0.cell == code }?.isOverflowing == false)
    #expect((backend.writes.last?.frame.width ?? 0) >= 668)
  }

  @Test("a hide record is saved before the park write and removed after the unhide write")
  func hideRecords() throws {
    let (engine, backend) = try makeEngine()
    var saved: [[HideRecord]] = []
    engine.onHide = { saved.append($0) }
    engine.windowAppeared(snapshot(1))
    backend.flush()
    let writes = backend.writes.count
    engine.send(.activateWorkspace("mail"))
    let parked = CGRect(x: 999, y: 599, width: 488, height: 560)
    #expect(backend.writes.count == writes + 1 && backend.writes.last?.frame == parked)
    #expect(saved.first?.first?.method == .parked && saved.first?.first?.restore == codeWindow)
    backend.flush()
    #expect(engine.hideRecords[1]?.parkedFrame == parked)
    engine.send(.activateWorkspace("dev"))
    #expect(engine.hideRecords[1] != nil)
    backend.flush()
    #expect(engine.hideRecords.isEmpty && saved.last == [])
    #expect(backend.frames[1] == codeWindow)
  }

  @Test("restore all brings parked windows back and stops management")
  func restoreAll() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    engine.send(.activateWorkspace("mail"))
    backend.flush()
    var isDone = false
    engine.restoreAll { isDone = true }
    #expect(!isDone)
    backend.flush()
    #expect(isDone && engine.hideRecords.isEmpty && backend.frames[1] == codeWindow)
    #expect(!engine.isManaging && engine.headers.isEmpty)
    engine.windowAppeared(snapshot(2))
    #expect(engine.state.cell(of: 2) == nil)
  }

  @Test("a window that its app closed but keeps offscreen leaves; a window of a hidden app stays")
  func closedButKept() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    engine.windowAppeared(snapshot(2))
    engine.windowAppeared(snapshot(3, pid: 200))
    backend.offscreen = [2, 3]
    engine.appHidden(pid: 200)
    engine.windowsMaybeGone(pid: 100)
    engine.windowsMaybeGone(pid: 200)
    #expect(engine.state.cell(of: 1) != nil)
    #expect(engine.state.cell(of: 2) == nil)
    #expect(engine.state.cell(of: 3) != nil)
  }

  @Test("a closed hidden window drops its hide record")
  func hiddenGone() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    engine.send(.activateWorkspace("mail"))
    backend.gone.insert(1)
    engine.windowsMaybeGone(pid: 100)
    #expect(engine.hideRecords.isEmpty)
  }

  @Test("a restore hint gets the creation order and places the window before rules")
  func restoreHint() throws {
    let (engine, backend) = try makeEngine()
    var orders: [Int] = []
    engine.restoreHint = { snapshot, order in
      orders.append(order)
      return snapshot.info.id == 7 ? RestoreTarget(cell: chat) : nil
    }
    engine.windowAppeared(snapshot(5))
    engine.windowAppeared(snapshot(7))
    engine.windowAppeared(snapshot(3))
    backend.flush()
    #expect(orders == [0, 1, 0])
    #expect(engine.state.cell(of: 7) == chat)
    #expect(engine.state.cell(of: 5) == code)
    #expect(engine.managedWindow(7)?.pid == 100)
  }

  @Test("a header reports its window frame, except while the window moves or is parked")
  func settledWindowFrame() throws {
    let (engine, backend) = try makeEngine()
    engine.start()
    engine.windowAppeared(snapshot(1))
    engine.windowAppeared(snapshot(2, app: "com.tinyspeck.slackmacgap"))
    backend.flush()
    let frame = { (ref: CellRef) in engine.headers.first { $0.cell == ref }?.windowFrame }
    #expect(frame(chat) == chatWindow)
    engine.send(.swapCells(code, to: chat))
    #expect(frame(chat) == nil)
    var reported: CGRect?
    engine.onChange = { reported = frame(chat) }
    backend.flush()
    #expect(reported == chatWindow)
    engine.send(.activateWorkspace("mail"))
    backend.flush()
    #expect(engine.headers.allSatisfy { $0.windowFrame == nil })
  }

  @Test("a floated window is not snapped back, and comes back when toggled again")
  func floating() throws {
    let (engine, backend) = try makeEngine()
    engine.windowFocused(snapshot(1))
    backend.flush()
    engine.send(.toggleFloat)
    backend.flush()
    let writes = backend.writes.count
    engine.windowMoved(1, report: moved(elsewhere), cursor: nil)
    backend.flush()
    #expect(backend.writes.count == writes)
    engine.send(.toggleFloat)
    backend.flush()
    #expect(backend.frames[1] == codeWindow)
  }

  @Test("a hidden app's tab is not active; the nearest visible tab takes its place")
  func hiddenApp() throws {
    let (engine, backend) = try makeEngine()
    engine.start()
    engine.windowAppeared(snapshot(1))
    engine.windowAppeared(snapshot(2, pid: 200, app: chrome))
    backend.flush()
    #expect(engine.state.contents(of: code)?.windows == [1, 2])
    #expect(engine.state.contents(of: code)?.active == 2)

    engine.appHidden(pid: 200)
    #expect(engine.state.contents(of: code)?.active == 1)
    #expect(backend.raises.last == 1)
    var header = try #require(engine.headers.first { $0.cell == code })
    #expect(header.tabs.map(\.isHidden) == [false, true])
    #expect(header.activeWindow == 1)

    // With every tab hidden, the cell shows no active tab.
    engine.appHidden(pid: 100)
    header = try #require(engine.headers.first { $0.cell == code })
    #expect(header.activeWindow == nil && header.windowFrame == nil)
    // The overlay fills the body, so the hidden cell keeps a background.
    #expect(header.bodyFrame != nil && !header.isRemovable)

    engine.appUnhidden(pid: 100)
    header = try #require(engine.headers.first { $0.cell == code })
    #expect(header.activeWindow == 1 && header.bodyFrame == nil)
  }

  @Test("the audit puts back a window that moved with no event, but not a hidden one")
  func audit() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    backend.flush()
    backend.frames[1] = elsewhere
    engine.audit()
    backend.flush()
    #expect(backend.frames[1] == codeWindow)

    engine.appHidden(pid: 100)
    backend.frames[1] = elsewhere
    engine.audit()
    backend.flush()
    #expect(backend.frames[1] == elsewhere)
    // Shown again, the app's windows are checked at once.
    engine.appUnhidden(pid: 100)
    backend.flush()
    #expect(backend.frames[1] == codeWindow)
  }

  @Test("the audit puts a window the engine gave up on back in its cell after the retry delay")
  func auditRetry() throws {
    let (engine, backend) = try makeEngine()
    engine.auditRetryDelay = .zero
    engine.windowAppeared(snapshot(1))
    backend.flush()
    for _ in 0...Engine.maxSnapBacks {
      engine.windowMoved(1, report: moved(elsewhere), cursor: nil)
      backend.flush()
    }
    backend.frames[1] = elsewhere
    let writes = backend.writes.count
    engine.audit()
    backend.flush()
    #expect(backend.writes.count == writes + 1)
    #expect(backend.frames[1] == codeWindow)
  }

  // MARK: Browser tab split

  @Test("a split of a browser window moves the new tab window to the new cell")
  func tabSplit() throws {
    let (engine, backend) = try makeEngine(rules: [try Rule(app: chrome, title: "^w9$", target: .float)])
    engine.windowAppeared(snapshot(1, pid: 200, app: chrome))
    backend.flush()
    engine.send(.split(.horizontal))
    #expect(backend.detaches.map(\.window) == [1])
    #expect(engine.state.workspaces[0].layout.cellIDs == ["code", "chat"])
    // The new window appears before the browser reports, and waits despite the float rule.
    engine.windowAppeared(snapshot(9, pid: 200, app: chrome))
    #expect(engine.state.cell(of: 9) == nil && !engine.state.floating.contains(9))
    backend.answerDetach(.moved(9))
    #expect(engine.state.cell(of: 1) == code)
    #expect(engine.state.cell(of: 9) == CellRef(workspace: "dev", cell: "code-2"))
    #expect(engine.state.focus == CellRef(workspace: "dev", cell: "code-2"))
  }

  @Test("a new tab window that appears after the report goes to the new cell")
  func tabSplitLateWindow() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1, pid: 200, app: chrome))
    engine.send(.split(.vertical))
    backend.answerDetach(.moved(9))
    #expect(engine.state.cell(of: 9) == nil)
    engine.windowAppeared(snapshot(8, pid: 200, app: chrome))
    #expect(engine.state.cell(of: 8) == nil)
    engine.windowAppeared(snapshot(9, pid: 200, app: chrome))
    #expect(engine.state.cell(of: 9) == CellRef(workspace: "dev", cell: "code-2"))
    // The unrelated window waited, then got normal placement.
    #expect(engine.state.cell(of: 8) != nil && engine.state.cell(of: 8) != engine.state.cell(of: 9))
  }

  @Test("a browser window with one tab splits like any window")
  func tabSplitNotMoved() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1, pid: 200, app: chrome))
    engine.send(.split(.horizontal))
    backend.answerDetach(.notMoved)
    #expect(engine.state.cell(of: 1) == CellRef(workspace: "dev", cell: "code-2"))
  }

  @Test("an unconfirmed tab move does not split, and held windows get normal placement")
  func tabSplitUnconfirmed() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1, pid: 200, app: chrome))
    engine.send(.split(.horizontal))
    engine.windowAppeared(snapshot(9, pid: 200, app: chrome))
    backend.answerDetach(.unconfirmed)
    #expect(engine.state.cell(of: 9) != nil)
    #expect(engine.state.cell(of: 1) == code)
  }

  @Test("other apps, the off switch, and a second split during a tab move split at once")
  func tabSplitPlain() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    engine.send(.split(.horizontal))
    #expect(backend.detaches.isEmpty)
    #expect(engine.state.cell(of: 1) == CellRef(workspace: "dev", cell: "code-2"))

    let (off, offBackend) = try makeEngine()
    off.splitsBrowserTabs = false
    off.windowAppeared(snapshot(1, pid: 200, app: chrome))
    off.send(.split(.horizontal))
    #expect(offBackend.detaches.isEmpty)
    #expect(off.state.cell(of: 1) == CellRef(workspace: "dev", cell: "code-2"))
  }

  @Test("a held window that closes is not placed, and a quit browser cancels the split")
  func tabSplitLifecycle() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1, pid: 200, app: chrome))
    engine.send(.split(.horizontal))
    engine.windowAppeared(snapshot(8, pid: 200, app: chrome))
    backend.gone.insert(8)
    engine.windowGone(8, reason: "test")
    engine.appTerminated(pid: 200)
    backend.answerDetach(.moved(9))
    #expect(engine.state.cell(of: 8) == nil)
    #expect(!engine.state.workspaces[0].layout.cellIDs.contains("code-2"))
  }

  @Test("the split ends when the new tab window does not appear in time")
  func tabSplitTimeout() async throws {
    let (engine, backend) = try makeEngine()
    engine.tabWindowTimeout = .milliseconds(10)
    engine.windowAppeared(snapshot(1, pid: 200, app: chrome))
    engine.send(.split(.horizontal))
    backend.answerDetach(.moved(9))
    let target = CellRef(workspace: "dev", cell: "code-2")
    #expect(engine.state.focus == target && engine.state.contents(of: target)?.windows.isEmpty != false)
    try await Task.sleep(for: .milliseconds(100))
    // No split holds windows now, so a late browser window gets normal placement at once.
    engine.windowAppeared(snapshot(7, pid: 200, app: chrome))
    #expect(engine.state.cell(of: 7) != nil)
    #expect(engine.state.cell(of: 1) == code)
  }
}

/// Two displays side by side: `dev` and `mail` on main, `side` and `side2` on the right display.
@MainActor
private func makeTwoDisplayEngine() throws -> (Engine, FakeBackend) {
  let state = State(
    settings: FrameSettings(gap: 8, headerHeight: 24),
    displays: [
      Display(id: "main", frame: CGRect(x: 0, y: 0, width: 1000, height: 600)),
      Display(id: "right", frame: CGRect(x: 1000, y: 0, width: 1000, height: 600)),
    ],
    workspaces: [
      Workspace(name: "dev", display: "main", layout: try parseLayout("h(cell:code, cell:chat)")),
      Workspace(name: "side", display: "right", layout: try parseLayout("cell:a")),
      Workspace(name: "side2", display: "right", layout: try parseLayout("cell:b")),
    ],
    rules: [
      try Rule(app: "com.side", target: .cell(workspace: "side", cell: "a")),
      try Rule(app: "com.side2", target: .cell(workspace: "side2", cell: "b")),
    ])
  let backend = FakeBackend()
  return (Engine(state: state, backend: backend), backend)
}

private let onRight = CGRect(x: 1100, y: 100, width: 400, height: 300)

@MainActor
@Suite("Licensed displays")
struct LicensedDisplayTests {
  @Test("a release frees the windows of unlicensed displays and restores hidden ones")
  func release() throws {
    let (engine, backend) = try makeTwoDisplayEngine()
    engine.windowAppeared(snapshot(1))
    engine.windowAppeared(snapshot(2, pid: 200, app: "com.side", frame: onRight))
    engine.windowAppeared(snapshot(3, pid: 300, app: "com.side2", frame: onRight))
    backend.flush()
    let hidden = try #require(engine.hideRecords[3])
    var completions = 0
    engine.setLicensedDisplays(["main"]) { completions += 1 }
    #expect(completions == 0)
    let writes = backend.writes.count
    backend.flush()
    #expect(completions == 1)
    #expect(engine.state.cell(of: 1) != nil)
    #expect(engine.state.cell(of: 2) == nil && engine.state.cell(of: 3) == nil)
    #expect(engine.managedWindow(2) == nil && engine.managedWindow(3) == nil)
    #expect(engine.hideRecords.isEmpty)
    #expect(backend.frames[3] == hidden.restore)
    #expect(backend.writes.count == writes, "no write for a released window after the restore")
  }

  @Test("an unlicensed display adopts nothing")
  func noAdoption() throws {
    let (engine, backend) = try makeTwoDisplayEngine()
    engine.setLicensedDisplays(["main"]) {}
    engine.windowAppeared(snapshot(2, pid: 200, app: "com.side", frame: onRight))
    backend.flush()
    #expect(engine.managedWindow(2) == nil)
    engine.setLicensedDisplays(nil) {}
    engine.windowAppeared(snapshot(2, pid: 200, app: "com.side", frame: onRight))
    #expect(engine.state.cell(of: 2) == CellRef(workspace: "side", cell: "a"))
  }

  @Test("a failed restore goes to onReleaseFailed before the engine forgets the window")
  func failedRestore() throws {
    let (engine, backend) = try makeTwoDisplayEngine()
    engine.windowAppeared(snapshot(3, pid: 300, app: "com.side2", frame: onRight))
    backend.flush()
    backend.failsRestore.insert(3)
    var failed: [HideRecord] = []
    var isDone = false
    engine.onReleaseFailed = { record in
      #expect(!isDone)
      failed.append(record)
    }
    engine.setLicensedDisplays(["main"]) { isDone = true }
    backend.flush()
    #expect(isDone && failed.map(\.window) == [3])
    #expect(engine.hideRecords.isEmpty && engine.managedWindow(3) == nil)
  }

  @Test("restore all keeps the record of a window that did not come back")
  func restoreAllFailure() throws {
    let (engine, backend) = try makeTwoDisplayEngine()
    engine.windowAppeared(snapshot(3, pid: 300, app: "com.side2", frame: onRight))
    backend.flush()
    backend.failsRestore.insert(3)
    var isDone = false
    engine.restoreAll { isDone = true }
    backend.flush()
    #expect(isDone && engine.hideRecords[3] != nil)
  }
}

private let chrome = "com.google.Chrome"

// MARK: Spaces mode

/// A Space driver that records requests. Tests change `current` and `windowSpaces` to act as macOS.
@MainActor
private final class FakeSpaces: SpaceDriver {
  struct Request: Equatable {
    let display: DisplayID
    let index: Int
  }

  var displays: [DisplayID: SpaceLayout.Spaces]
  var windowSpaces: [WindowID: SpaceID] = [:]
  var shows: [Request] = []
  var carries: [Request] = []
  var grabs: [CGPoint] = []
  var cancels = 0
  private var completions: [@MainActor @Sendable () -> Void] = []

  init(_ displays: [DisplayID: SpaceLayout.Spaces]) {
    self.displays = displays
  }

  func layout() -> SpaceLayout {
    SpaceLayout(displays: displays)
  }

  func spaces(of windows: [WindowID]) -> [WindowID: SpaceID] {
    windowSpaces.filter { windows.contains($0.key) }
  }

  func show(display: DisplayID, index: Int) {
    shows.append(Request(display: display, index: index))
  }

  func carry(
    _ window: WindowID, grab: CGPoint, display: DisplayID, index: Int,
    completion: @escaping @MainActor @Sendable () -> Void
  ) {
    carries.append(Request(display: display, index: index))
    grabs.append(grab)
    completions.append(completion)
  }

  func cancelCarry() {
    cancels += 1
  }

  /// Shows Space `space` on `display`, as a Ctrl-arrow does.
  func switchTo(_ space: SpaceID, on display: DisplayID = "main") {
    displays[display] = SpaceLayout.Spaces(user: displays[display]?.user ?? [], current: space)
  }

  /// Releases the mouse of the oldest carry.
  func finishCarry() {
    completions.removeFirst()()
  }
}

/// `makeEngine` in spaces mode: Space 10 is `dev`, Space 11 is `mail`. Window 1 sits in `code`.
@MainActor
private func makeSpacesEngine() throws -> (Engine, FakeBackend, FakeSpaces) {
  let (engine, backend) = try makeEngine()
  let spaces = FakeSpaces(["main": SpaceLayout.Spaces(user: [10, 11], current: 10)])
  engine.spaceDriver = spaces
  engine.start()
  spaces.windowSpaces[1] = 10
  engine.windowAppeared(snapshot(1))
  backend.flush()
  backend.writes = []
  backend.raises = []
  return (engine, backend, spaces)
}

@MainActor
@Suite("Engine: spaces mode")
struct SpacesEngineTests {
  @Test("activateWorkspace shows the Space and writes no frames")
  func activate() throws {
    let (engine, backend, spaces) = try makeSpacesEngine()
    engine.send(.activateWorkspace("mail"))
    #expect(spaces.shows == [.init(display: "main", index: 1)])
    #expect(engine.state.activeWorkspaces == ["main": "dev"])
    #expect(backend.writes.isEmpty)
  }

  @Test("a Space count change that reloads the config calls back once")
  func spaceCountReload() throws {
    let (engine, _, spaces) = try makeSpacesEngine()
    var countCalls = 0
    engine.onSpaceCountsChanged = { _ in
      countCalls += 1
      let state = engine.state
      engine.send(.reconfigure(state.settings, workspaces: state.workspaces, rules: state.rules))
    }
    spaces.displays["main"] = SpaceLayout.Spaces(user: [10, 11, 12], current: 10)
    engine.spacesChanged()
    #expect(countCalls == 1)
  }

  @Test("a send loop stops at the depth limit")
  func sendLoop() throws {
    let (engine, _) = try makeEngine()
    var sends = 0
    engine.onChange = {
      sends += 1
      let state = engine.state
      engine.send(.reconfigure(state.settings, workspaces: state.workspaces, rules: state.rules))
    }
    let state = engine.state
    engine.send(.reconfigure(state.settings, workspaces: state.workspaces, rules: state.rules))
    #expect(sends == Engine.maxSendDepth)
  }

  @Test("an offscreen window on a hidden Space stays; on the shown Space it counts as closed")
  func closedButKeptOnSpace() throws {
    let (engine, backend, spaces) = try makeSpacesEngine()
    backend.offscreen = [1]
    spaces.switchTo(11)
    engine.windowsMaybeGone(pid: 100)
    #expect(engine.state.cell(of: 1) != nil)
    spaces.switchTo(10)
    engine.windowsMaybeGone(pid: 100)
    #expect(engine.state.cell(of: 1) == nil)
  }

  @Test("a Space switch shows its workspace and leaves the windows of the old Space alone")
  func switchSpace() throws {
    let (engine, backend, spaces) = try makeSpacesEngine()
    var shownCalls = 0
    engine.onSpacesShown = { shownCalls += 1 }
    spaces.switchTo(11)
    engine.spacesChanged()
    #expect(engine.state.activeWorkspaces == ["main": "mail"])
    #expect(shownCalls == 1)
    engine.windowMoved(1, report: moved(elsewhere), cursor: nil)
    backend.flush()
    #expect(backend.writes.isEmpty)
    #expect(engine.scannedWorkspaces == ["dev", "mail"])
  }

  @Test("a new window on the shown Space goes to its workspace, and one with no Space waits")
  func adoption() throws {
    let (engine, _, spaces) = try makeSpacesEngine()
    spaces.switchTo(11)
    engine.spacesChanged()
    spaces.windowSpaces[2] = 11
    engine.windowAppeared(snapshot(2))
    engine.windowAppeared(snapshot(3))
    #expect(engine.state.cell(of: 2) == CellRef(workspace: "mail", cell: "inbox"))
    #expect(engine.state.cell(of: 3) == nil)
  }

  @Test("a shown scratchpad window moves to its frame, though it has no cell")
  func scratchpadShows() throws {
    let (engine, backend, _) = try makeSpacesEngine()
    engine.windowFocused(snapshot(1))
    engine.send(.moveToScratchpad)
    backend.flush()
    backend.writes = []
    engine.send(.toggleScratchpad)
    backend.flush()
    let frame = scratchpadFrame(on: CGRect(x: 0, y: 0, width: 1000, height: 600))
    #expect(backend.writes == [WindowWrite(id: 1, frame: frame)])
  }

  @Test("a Space with no workspace pauses the display, and the return writes the cells again")
  func unmapped() throws {
    let (engine, backend, spaces) = try makeSpacesEngine()
    spaces.switchTo(99)
    engine.spacesChanged()
    #expect(engine.suspendedDisplays == ["main"])
    engine.windowMoved(1, report: moved(elsewhere), cursor: nil)
    #expect(backend.writes.isEmpty)
    spaces.switchTo(10)
    engine.spacesChanged()
    #expect(engine.suspendedDisplays.isEmpty)
    #expect(backend.writes == [WindowWrite(id: 1, frame: codeWindow)])
  }

  @Test("a Mission Control move puts the window in the workspace of its new Space")
  func missionControlMove() throws {
    let (engine, backend, spaces) = try makeSpacesEngine()
    spaces.windowSpaces[1] = 11
    engine.audit()
    #expect(engine.state.cell(of: 1) == CellRef(workspace: "mail", cell: "inbox"))
    #expect(backend.writes.isEmpty)
  }

  @Test("a focus event for a window on a hidden Space changes nothing")
  func staleFocus() throws {
    let (engine, _, spaces) = try makeSpacesEngine()
    spaces.switchTo(11)
    engine.spacesChanged()
    let focus = engine.state.focus
    engine.windowFocused(snapshot(1, frame: codeWindow))
    #expect(engine.state.focus == focus)
    #expect(engine.state.activeWorkspaces == ["main": "mail"])
  }

  @Test("a window on another Space at the same frame is not a native tab")
  func notNativeTab() throws {
    let (engine, backend, spaces) = try makeSpacesEngine()
    spaces.switchTo(11)
    engine.spacesChanged()
    backend.offscreen = [1]
    spaces.windowSpaces[2] = 11
    engine.windowAppeared(snapshot(2, frame: codeWindow))
    #expect(engine.state.cell(of: 1) == code)
    #expect(engine.state.cell(of: 2)?.workspace == "mail")
  }

  @Test("send to workspace carries the window; it lands in the entry cell and takes focus")
  func carry() throws {
    let (engine, backend, spaces) = try makeSpacesEngine()
    engine.send(.moveToWorkspace("mail"))
    #expect(spaces.carries == [.init(display: "main", index: 1)])
    #expect(engine.state.cell(of: 1) == code)
    spaces.windowSpaces[1] = 11
    spaces.switchTo(11)
    // A Space notification during the carry does not write the carried window.
    engine.spacesChanged()
    #expect(backend.writes.isEmpty)
    spaces.finishCarry()
    #expect(engine.state.cell(of: 1) == CellRef(workspace: "mail", cell: "inbox"))
    #expect(backend.writes == [WindowWrite(id: 1, frame: CGRect(x: 8, y: 32, width: 984, height: 560))])
    #expect(backend.focused == [1])
  }

  @Test("a carry grabs the title bar just right of the window buttons")
  func carryGrab() throws {
    let (engine, backend, spaces) = try makeSpacesEngine()
    backend.buttons = [2: CGRect(x: 8, y: 6, width: 52, height: 14)]
    spaces.windowSpaces[2] = 10
    engine.windowAppeared(snapshot(2))
    backend.flush()
    engine.send(.moveToWorkspace("mail"))
    #expect(spaces.grabs == [CGPoint(x: codeWindow.minX + 68, y: codeWindow.minY + 13)])
  }

  @Test("a failed carry keeps the window in its cell and does not focus it")
  func failedCarry() throws {
    let (engine, backend, spaces) = try makeSpacesEngine()
    engine.send(.moveToWorkspace("mail"))
    spaces.finishCarry()
    #expect(engine.state.cell(of: 1) == code)
    #expect(backend.focused.isEmpty)
    #expect(backend.writes == [WindowWrite(id: 1, frame: codeWindow)])
  }

  @Test("a carry timeout releases the mouse before the move ends, and a late release changes nothing")
  func carryTimeout() async throws {
    let (engine, backend, spaces) = try makeSpacesEngine()
    engine.transactionStepTimeout = .milliseconds(10)
    engine.send(.moveToWorkspace("mail"))
    try await Task.sleep(for: .milliseconds(100))
    #expect(spaces.cancels == 1)
    spaces.windowSpaces[1] = 11
    spaces.finishCarry()
    #expect(engine.state.cell(of: 1) == code)
    #expect(backend.focused.isEmpty)
    engine.send(.moveToWorkspace("mail"))
    #expect(spaces.carries.count == 2)
  }
}

/// Two displays in spaces mode: `dev` on `main` (Space 10), `side` on `right` (Space 20).
@MainActor
private func makeTransferEngine() throws -> (Engine, FakeBackend, FakeSpaces) {
  let state = State(
    settings: FrameSettings(gap: 8, headerHeight: 24),
    displays: [
      Display(id: "main", frame: CGRect(x: 0, y: 0, width: 1000, height: 600)),
      Display(id: "right", frame: CGRect(x: 1000, y: 0, width: 1000, height: 600)),
    ],
    workspaces: [
      Workspace(name: "dev", display: "main", layout: try parseLayout("h(cell:code, cell:chat)")),
      Workspace(name: "side", display: "right", layout: try parseLayout("cell:wide")),
    ],
    rules: [])
  let backend = FakeBackend()
  let engine = Engine(state: state, backend: backend)
  let spaces = FakeSpaces([
    "main": SpaceLayout.Spaces(user: [10], current: 10),
    "right": SpaceLayout.Spaces(user: [20], current: 20),
  ])
  engine.spaceDriver = spaces
  engine.start()
  spaces.windowSpaces[1] = 10
  engine.windowAppeared(snapshot(1))
  backend.flush()
  backend.writes = []
  backend.focused = []
  return (engine, backend, spaces)
}

private let wideWindow = CGRect(x: 1008, y: 32, width: 984, height: 560)

@MainActor
@Suite("Engine: Space transfers")
struct SpaceTransferTests {
  @Test("moveToDisplay writes onto the other display and focuses after the Space check")
  func transfer() throws {
    let (engine, backend, spaces) = try makeTransferEngine()
    engine.send(.moveToDisplay(1))
    #expect(backend.writes == [WindowWrite(id: 1, frame: wideWindow)])
    #expect(backend.focused.isEmpty)
    spaces.windowSpaces[1] = 20
    backend.flush()
    #expect(engine.state.cell(of: 1) == CellRef(workspace: "side", cell: "wide"))
    #expect(backend.focused == [1])
  }

  @Test("a transfer that leaves the window on its old Space puts it back in that workspace")
  func failedTransfer() async throws {
    let (engine, backend, _) = try makeTransferEngine()
    engine.transactionStepTimeout = .milliseconds(10)
    engine.keepDelay = .milliseconds(50)
    var kept: [String] = []
    engine.onMoveKept = { bundleID, _ in kept.append(bundleID) }
    engine.send(.moveToDisplay(1))
    backend.flush()
    try await Task.sleep(for: .milliseconds(200))
    backend.flush()
    #expect(kept.isEmpty)
    #expect(engine.state.cell(of: 1)?.workspace == "dev")
    #expect(backend.focused.isEmpty)
    #expect(backend.writes.last?.frame == CGRect(x: 8, y: 32, width: 984, height: 560))
  }

  @Test("a transfer writes again when macOS still reports the old Space")
  func retriedTransfer() async throws {
    let (engine, backend, spaces) = try makeTransferEngine()
    engine.transferRetryDelay = .milliseconds(10)
    engine.send(.moveToDisplay(1))
    backend.flush()
    #expect(engine.state.cell(of: 1) == wide)
    try await Task.sleep(for: .milliseconds(100))
    #expect(backend.writes == Array(repeating: WindowWrite(id: 1, frame: wideWindow), count: 2))
    spaces.windowSpaces[1] = 20
    backend.flush()
    #expect(engine.state.cell(of: 1) == wide)
    #expect(backend.focused == [1])
  }
}

private let slack = "com.tinyspeck.slackmacgap"
private let wide = CellRef(workspace: "side", cell: "wide")
private let rightCursor = CGPoint(x: 1500, y: 300)

@MainActor
@Suite("Engine: opened windows and snap mode")
struct SnapTests {
  /// `makeEngine` with snap mode on and one window in each cell.
  private func makeSnapEngine(rules: [Rule] = []) throws -> (Engine, FakeBackend) {
    let (engine, backend) = try makeEngine(rules: rules)
    engine.windowAppeared(snapshot(1))
    engine.windowAppeared(snapshot(2, app: slack))
    backend.flush()
    engine.snapsToCursor = true
    return (engine, backend)
  }

  @Test(
    "an opened window joins the cell nearest to the cursor, with no split",
    arguments: [
      (CGPoint(x: 700, y: 100), "chat"), (CGPoint(x: 100, y: 100), "code"),
      (CGPoint(x: 503, y: 300), "chat"), (CGPoint(x: 700, y: -20), "chat"),
    ])
  func snaps(cursor: CGPoint, cell: String) throws {
    let (engine, _) = try makeSnapEngine()
    let layout = engine.state.workspaces[0].layout
    engine.windowOpened(3, at: cursor)
    engine.windowAppeared(snapshot(3))
    #expect(engine.state.cell(of: 3) == CellRef(workspace: "dev", cell: cell))
    #expect(engine.state.workspaces[0].layout == layout)
  }

  @Test("snap mode off, or a window that was not opened, splits as before")
  func noSnap() throws {
    let (engine, _) = try makeSnapEngine()
    engine.send(.focus(chat))
    engine.windowAppeared(snapshot(3))
    #expect(engine.state.workspaces[0].layout.cellIDs.count == 3)
    let (off, _) = try makeSnapEngine()
    off.snapsToCursor = false
    off.send(.focus(chat))
    off.windowOpened(3, at: inCode)
    off.windowAppeared(snapshot(3))
    #expect(off.state.workspaces[0].layout.cellIDs.count == 3)
  }

  @Test(
    "a rule, a slot, float, and scratchpad win over the cursor and over a rescan",
    arguments: [true, false], [true, false])
  func homeWins(isSnapOn: Bool, isNearPosition: Bool) throws {
    let (engine, _) = try makeSnapEngine(rules: [
      try Rule(app: "float.app", target: .float), try Rule(app: "scratch.app", target: .scratchpad),
    ])
    engine.snapsToCursor = isSnapOn
    engine.send(
      .applyLayout(
        workspace: "dev", layout: engine.state.workspaces[0].layout, slots: ["chat": ["slot.app"]],
        placements: [1: "code", 2: "chat"]))
    for (id, app) in [(3, slack), (4, "slot.app"), (5, "float.app"), (6, "scratch.app")] {
      engine.windowOpened(WindowID(id), at: inCode)
      engine.windowAppeared(snapshot(WindowID(id), app: app), isNearPosition: isNearPosition)
    }
    #expect(engine.state.cell(of: 3) == chat && engine.state.cell(of: 4) == chat)
    #expect(engine.state.cell(of: 5) == nil && engine.state.scratchpad == [6])
  }

  @Test("a move counts after the delay, and only when the window stays")
  func keptMove() async throws {
    let (engine, _) = try makeSnapEngine()
    engine.keepDelay = .milliseconds(50)
    var kept: [String: RestoreTarget] = [:]
    engine.onMoveKept = { kept[$0] = $1 }
    // Keeps the cell `code` when window 1 leaves it.
    engine.send(.setFixedLayout(workspace: "dev", isOn: true))
    engine.send(.assign(1, to: chat))
    #expect(kept.isEmpty)
    engine.send(.assign(1, to: code))
    try await Task.sleep(for: .milliseconds(200))
    #expect(kept.keys.sorted() == ["dev.zed.Zed"])
    #expect(kept["dev.zed.Zed"]?.cell == code)
  }

  @Test("an opened window goes to the kept cell, above the cursor and a slot, below a rule")
  func keptCellWins() throws {
    let (engine, _) = try makeSnapEngine()
    engine.keptCell = { _ in RestoreTarget(cell: code) }
    engine.send(
      .applyLayout(
        workspace: "dev", layout: engine.state.workspaces[0].layout, slots: ["chat": ["slot.app"]],
        placements: [1: "code", 2: "chat"]))
    for (id, app) in [(3, "dev.zed.Zed"), (4, "slot.app"), (5, slack)] {
      engine.windowOpened(WindowID(id), at: inChat)
      engine.windowAppeared(snapshot(WindowID(id), app: app))
    }
    #expect(engine.state.cell(of: 3) == code && engine.state.cell(of: 4) == code)
    #expect(engine.state.cell(of: 5) == chat)
  }

  @Test("a kept cell in a hidden workspace leaves the choice to the cursor")
  func keptCellHidden() throws {
    let (engine, _) = try makeSnapEngine()
    engine.keptCell = { _ in RestoreTarget(cell: CellRef(workspace: "mail", cell: "inbox")) }
    engine.windowOpened(3, at: inChat)
    engine.windowAppeared(snapshot(3))
    #expect(engine.state.cell(of: 3) == chat)
  }

  @Test("a kept cell on another display gets the opened window")
  func keptCellOtherDisplay() throws {
    let (engine, backend, spaces) = try makeTransferEngine()
    engine.keptCell = { _ in RestoreTarget(cell: wide) }
    spaces.windowSpaces[2] = 10
    engine.windowOpened(2, at: inCode)
    engine.windowAppeared(snapshot(2))
    spaces.windowSpaces[2] = 20
    backend.flush()
    #expect(engine.state.cell(of: 2) == wide)
  }

  @Test("a snap ranks above a restore hint")
  func aboveHint() throws {
    let (engine, _) = try makeSnapEngine()
    engine.restoreHint = { _, _ in RestoreTarget(cell: code) }
    engine.windowOpened(3, at: inChat)
    engine.windowAppeared(snapshot(3))
    #expect(engine.state.cell(of: 3) == chat)
  }

  @Test("the first cursor counts, also when the window shows up on screen later")
  func firstCursor() throws {
    let (engine, _) = try makeSnapEngine()
    engine.windowOpened(3, at: inChat)
    engine.windowAppeared(snapshot(3, isOnscreen: false))
    engine.windowOpened(3, at: inCode)
    engine.windowFocused(snapshot(3))
    #expect(engine.state.cell(of: 3) == chat)
    engine.windowOpened(3, at: inCode)
    engine.windowAppeared(snapshot(3), isNearPosition: true)
    #expect(engine.state.cell(of: 3) == chat)
  }

  @Test("an old opening and the opening of a window that is gone have no effect")
  func staleOpenings() throws {
    let (engine, backend) = try makeSnapEngine()
    engine.openingLifetime = .zero
    engine.windowOpened(3, at: inChat)
    engine.windowAppeared(snapshot(3), isNearPosition: true)
    #expect(engine.state.cell(of: 3) == code)
    engine.openingLifetime = .seconds(30)
    engine.windowOpened(4, at: inCode)
    backend.gone = [4]
    engine.windowsMaybeGone(pid: 100)
    backend.gone = []
    engine.windowOpened(4, at: inChat)
    engine.windowAppeared(snapshot(4))
    #expect(engine.state.cell(of: 4) == chat)
  }

  @Test("a window ID counts as new only above the horizon")
  func newWindow() {
    #expect(!isNewWindow(9, horizon: 10) && !isNewWindow(10, horizon: 10) && isNewWindow(11, horizon: 10))
  }

  @Test("an opened window goes to the display of the cursor and takes the focus there")
  func otherDisplay() throws {
    let (engine, backend, spaces) = try makeTransferEngine()
    let layouts = engine.state.workspaces.map(\.layout)
    engine.snapsToCursor = true
    spaces.windowSpaces[2] = 10
    engine.windowOpened(2, at: rightCursor)
    engine.windowAppeared(snapshot(2))
    #expect(backend.writes == [WindowWrite(id: 2, frame: wideWindow)])
    // A second window during the transfer stays on its display, with no split.
    spaces.windowSpaces[3] = 10
    engine.windowOpened(3, at: rightCursor)
    engine.windowAppeared(snapshot(3))
    #expect(engine.state.cell(of: 3) == code)
    spaces.windowSpaces[2] = 20
    backend.flush()
    #expect(engine.state.cell(of: 2) == wide)
    #expect(backend.focused == [2])
    #expect(engine.state.workspaces.map(\.layout) == layouts)
    #expect(engine.state.contents(of: code)?.windows == [1, 3])
  }

  @Test("a new window leaves the empty cells and the tabs of the source display alone")
  func sourceStays() throws {
    let (engine, _, spaces) = try makeTransferEngine()
    engine.send(.setFixedLayout(workspace: "dev", isOn: true))
    spaces.windowSpaces[5] = 10
    engine.windowAppeared(snapshot(5))
    engine.send(.selectTab(code, index: 0))
    let source = engine.state.workspaces[0]
    engine.snapsToCursor = true
    spaces.windowSpaces[2] = 10
    engine.windowOpened(2, at: rightCursor)
    engine.windowAppeared(snapshot(2))
    #expect(engine.state.workspaces[0].cells == source.cells)
    #expect(engine.state.workspaces[0].layout == source.layout)
  }

  @Test("a failed move puts the opened window in the workspace of its Space")
  func failedMove() async throws {
    let (engine, backend, spaces) = try makeTransferEngine()
    engine.transactionStepTimeout = .milliseconds(10)
    engine.snapsToCursor = true
    spaces.windowSpaces[2] = 10
    engine.windowOpened(2, at: rightCursor)
    engine.windowAppeared(snapshot(2))
    backend.flush()
    try await Task.sleep(for: .milliseconds(100))
    #expect(engine.state.cell(of: 2)?.workspace == "dev")
  }

  @Test("the nearest cell on a paused display gives no snap")
  func pausedDisplay() throws {
    let (engine, _, spaces) = try makeTransferEngine()
    engine.snapsToCursor = true
    engine.setSuspended("right", true)
    spaces.windowSpaces[2] = 10
    engine.windowOpened(2, at: rightCursor)
    engine.windowAppeared(snapshot(2))
    #expect(engine.state.cell(of: 2)?.workspace == "dev")
  }
}

@MainActor
@Suite("Engine: Recently seen here")
struct OpenHereTests {
  /// The cells that `onWindowOpened` reported, in order.
  private final class Uses {
    var list: [CellRef] = []
  }

  private func record(_ engine: Engine) -> Uses {
    let uses = Uses()
    engine.onWindowOpened = { uses.list.append($1) }
    return uses
  }

  @Test("the front window of the app moves to the cell, else the newest one")
  func movesFront() throws {
    for (order, moved) in [([WindowID(1), 3], WindowID(1)), ([], 3)] {
      let (engine, backend) = try makeEngine()
      engine.windowAppeared(snapshot(1))
      engine.windowAppeared(snapshot(3))
      backend.flush()
      backend.frontToBack = order
      let uses = record(engine)
      #expect(!engine.openHere(bundleID: "dev.zed.Zed", cell: chat))
      #expect(engine.state.contents(of: chat)?.windows == [moved])
      #expect(uses.list == [chat])
    }
  }

  @Test("a window of a hidden workspace moves in parked mode")
  func movesHidden() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    backend.flush()
    engine.send(.activateWorkspace("mail"))
    backend.flush()
    let inbox = CellRef(workspace: "mail", cell: "inbox")
    #expect(!engine.openHere(bundleID: "dev.zed.Zed", cell: inbox))
    #expect(engine.state.cell(of: 1) == inbox)
  }

  @Test("the next opened window of the app gets the cell, above its rule and the cursor, once")
  func waitsForWindow() throws {
    let (engine, _) = try makeEngine()
    engine.snapsToCursor = true
    let uses = record(engine)
    #expect(engine.openHere(bundleID: slack, cell: code))
    #expect(engine.state.focus == code && uses.list.isEmpty)
    engine.windowOpened(1, at: inChat)
    engine.windowAppeared(snapshot(1, app: "other.app"))
    engine.windowOpened(2, at: inChat)
    engine.windowAppeared(snapshot(2, app: slack, isOnscreen: false))
    engine.windowFocused(snapshot(2, app: slack))
    engine.windowAppeared(snapshot(2, app: slack), isNearPosition: true)
    engine.windowOpened(3, at: inChat)
    engine.windowAppeared(snapshot(3, app: slack))
    #expect(engine.state.cell(of: 2) == code && engine.state.cell(of: 3) == chat)
    #expect(uses.list == [chat, code, chat])
  }

  @Test("a floating window that the app opens first does not use up the cell")
  func splashWindow() throws {
    let (engine, _) = try makeEngine()
    #expect(engine.openHere(bundleID: slack, cell: code))
    let splash = WindowSnapshot(
      info: WindowInfo(
        id: 1, bundleID: slack, title: "Welcome", role: "AXWindow", subrole: "AXDialog", hasZoomButton: false),
      pid: 100, report: FrameReport(frame: elsewhere, isFullScreen: false), isOnscreen: true)
    engine.windowOpened(1, at: inChat)
    engine.windowFocused(splash)
    engine.windowFocused(splash)
    #expect(engine.state.cell(of: 1) == nil)
    engine.windowOpened(2, at: inChat)
    engine.windowAppeared(snapshot(2, app: slack))
    #expect(engine.state.cell(of: 2) == code)
  }

  @Test(
    "the wait ends at the deadline, on focus of an older window, and when the cell is hidden",
    arguments: ["deadline", "focus", "hidden"])
  func waitEnds(reason: String) throws {
    let (engine, _) = try makeEngine()
    engine.openingLifetime = reason == "deadline" ? .zero : .seconds(30)
    #expect(engine.openHere(bundleID: slack, cell: code))
    engine.openingLifetime = .seconds(30)
    switch reason {
    case "focus": engine.windowFocused(snapshot(1, app: slack, isOnscreen: false))
    case "hidden": engine.send(.activateWorkspace("mail"))
    default: break
    }
    engine.windowOpened(2, at: inCode)
    engine.windowAppeared(snapshot(2, app: slack))
    #expect(engine.state.cell(of: 2) == chat)
  }

  @Test("only opened windows count, also with a restore hint")
  func history() throws {
    let (engine, _) = try makeEngine()
    let uses = record(engine)
    engine.windowAppeared(snapshot(1))
    engine.send(.assign(1, to: chat))
    #expect(uses.list.isEmpty)
    engine.restoreHint = { _, _ in RestoreTarget(cell: chat) }
    engine.windowOpened(2, at: inCode)
    engine.windowAppeared(snapshot(2))
    #expect(uses.list == [chat])
  }

  @Test("a click during a Space move changes and counts nothing")
  func duringTransfer() throws {
    let (engine, _, spaces) = try makeTransferEngine()
    spaces.windowSpaces[2] = 10
    engine.windowAppeared(snapshot(2, app: slack))
    engine.send(.focusWindow(1))
    engine.send(.moveToDisplay(1))
    let before = engine.state.cell(of: 2)
    let uses = record(engine)
    #expect(!engine.openHere(bundleID: slack, cell: wide))
    #expect(engine.state.cell(of: 2) == before && uses.list.isEmpty)
  }
}

@MainActor
@Suite("Engine: divider drag")
struct DividerDragTests {
  private let divider = DividerID(workspace: "dev", before: "code", after: "chat")
  private let minimum = CGSize(width: 400, height: 100)

  /// The frame of the code window with the divider at `position`: the cell starts at 8, and half of
  /// the gap is 4.
  private func codeFrame(_ position: CGFloat) -> CGRect {
    CGRect(x: 8, y: 32, width: position - 12, height: 560)
  }

  /// Window 1 sits settled in `code`.
  private func makeDragEngine() throws -> (Engine, FakeBackend) {
    let (engine, backend) = try makeEngine()
    engine.start()
    engine.windowAppeared(snapshot(1))
    backend.flush()
    backend.writes = []
    return (engine, backend)
  }

  private func isOverflowing(_ engine: Engine) -> Bool {
    engine.headers.first { $0.cell == code }?.isOverflowing == true
  }

  @Test("many steps give one write in flight, then one write with the last frame")
  func coalesces() throws {
    let (engine, backend) = try makeDragEngine()
    for position in [450, 400, 350, 300] as [CGFloat] {
      engine.resize(divider, to: position)
    }
    #expect(engine.isResizing)
    #expect(backend.writes == [WindowWrite(id: 1, frame: codeFrame(450))])
    #expect(engine.headers.allSatisfy { $0.windowFrame == nil })
    backend.flush()
    #expect(backend.writes.count == 2 && backend.frames[1] == codeFrame(300))
    engine.resizeEnded()
    #expect(!engine.isResizing && backend.writes.count == 2)
    #expect(engine.headers.first { $0.cell == code }?.windowFrame == codeFrame(300))
    #expect(backend.focused.isEmpty)
  }

  @Test("a drag back to a frame in flight never has two writes in flight")
  func backAndForth() throws {
    let (engine, backend) = try makeDragEngine()
    backend.minimumSizes[1] = minimum
    for position in [300, 200, 300] as [CGFloat] {
      engine.resize(divider, to: position)
    }
    engine.resizeEnded()
    #expect(backend.writes.count == 1)
    backend.flushOne()
    #expect(backend.writes.count == 2 && backend.pendingCount == 1)
    while backend.pendingCount > 0 {
      backend.flushOne()
      #expect(backend.pendingCount <= 1)
    }
    #expect(isOverflowing(engine))
  }

  @Test("a window at its minimum size gets no retry until the drag ends")
  func minimumSize() throws {
    let (engine, backend) = try makeDragEngine()
    backend.minimumSizes[1] = minimum
    engine.resize(divider, to: 300)
    backend.flush()
    #expect(backend.writes.count == 1 && !isOverflowing(engine))
    engine.resizeEnded()
    backend.flush()
    #expect(isOverflowing(engine))
    #expect(backend.frames[1]?.size == CGSize(width: 400, height: 560))
  }

  @Test("a cell that grows until its window fits loses the badge during the drag")
  func badgeClears() throws {
    let (engine, backend) = try makeEngine()
    backend.minimumSizes[1] = CGSize(width: 600, height: 100)
    engine.start()
    engine.windowAppeared(snapshot(1))
    backend.flush()
    #expect(isOverflowing(engine))
    engine.resize(divider, to: 700)
    backend.flush()
    #expect(engine.isResizing && !isOverflowing(engine))
  }

  @Test("a pause holds the owed write until the display resumes")
  func pauseWithOwedWrite() throws {
    let (engine, backend) = try makeDragEngine()
    engine.resize(divider, to: 400)
    engine.resize(divider, to: 300)
    engine.setSuspended("main", true)
    #expect(engine.dividers.isEmpty)
    backend.flush()
    #expect(backend.writes.count == 1)
    engine.setSuspended("main", false)
    backend.flush()
    #expect(backend.writes.count == 2 && backend.frames[1] == codeFrame(300))
  }

  @Test(
    "a window that is too big settles after the resume, when the drag ends in a pause",
    arguments: [true, false])
  func pauseWithOverflow(completesBeforePause: Bool) throws {
    let (engine, backend) = try makeDragEngine()
    backend.minimumSizes[1] = minimum
    engine.resize(divider, to: 300)
    if completesBeforePause {
      backend.flush()
    }
    engine.setSuspended("main", true)
    engine.resizeEnded()
    backend.flush()
    #expect(backend.writes.count == 1 && !isOverflowing(engine))
    engine.setSuspended("main", false)
    backend.flush()
    #expect(isOverflowing(engine))
  }

  @Test("a hidden Space holds the owed write until it shows")
  func hiddenSpace() throws {
    let (engine, backend, spaces) = try makeSpacesEngine()
    engine.resize(divider, to: 400)
    engine.resize(divider, to: 300)
    spaces.switchTo(11)
    engine.spacesChanged()
    backend.flush()
    #expect(backend.writes.count == 1)
    engine.resizeEnded()
    spaces.switchTo(10)
    engine.spacesChanged()
    backend.flush()
    #expect(backend.writes.count == 2 && backend.frames[1] == codeFrame(300))
  }

  @Test("restore all starts no more writes")
  func restoreAll() throws {
    let (engine, backend) = try makeDragEngine()
    backend.minimumSizes[1] = minimum
    for position in [300, 200, 300] as [CGFloat] {
      engine.resize(divider, to: position)
    }
    engine.restoreAll {}
    backend.flush()
    #expect(!engine.isResizing && engine.dividers.isEmpty)
    #expect(backend.writes.count == 1)
  }

  @Test("a late move event during the drag is not a window drag")
  func lateMove() throws {
    let (engine, backend) = try makeDragEngine()
    engine.resize(divider, to: 300)
    backend.flush()
    engine.windowMoved(1, report: moved(elsewhere), cursor: inChat)
    #expect(engine.dropTarget == nil && engine.dropItem == nil)
    engine.mouseReleased(at: inChat)
    engine.resizeEnded()
    backend.flush()
    #expect(backend.writes.count == 1)
  }
}
