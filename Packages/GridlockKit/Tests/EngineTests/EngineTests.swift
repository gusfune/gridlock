import CoreGraphics
import GridlockCore
import Testing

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
  private var pending: [@MainActor () -> Void] = []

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

  func readFrame(of window: WindowID, completion: @escaping @MainActor @Sendable (FrameReport?) -> Void) {
    pending.append { [self] in
      completion(frames[window].map { FrameReport(frame: $0, isFullScreen: false) })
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

@MainActor
private func makeEngine() throws -> (Engine, FakeBackend) {
  let state = State(
    settings: FrameSettings(gap: 8, headerHeight: 24),
    displays: [Display(id: "main", frame: CGRect(x: 0, y: 0, width: 1000, height: 600))],
    workspaces: [Workspace(name: "dev", display: "main", layout: try parseLayout("h(cell:code, cell:chat)"))],
    rules: [try Rule(app: "com.tinyspeck.slackmacgap", target: .cell(workspace: nil, cell: "chat"))])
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
    engine.windowMoved(1, report: moved(elsewhere), isDragging: false)
    backend.flush()
    engine.windowMoved(1, report: moved(codeWindow.offsetBy(dx: 0.5, dy: 0)), isDragging: false)
    #expect(backend.writes.count == 1)
  }

  @Test("snaps back an unexpected move, then gives up on an app that keeps moving")
  func snapBack() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    backend.flush()
    for _ in 0..<Engine.maxSnapBacks {
      engine.windowMoved(1, report: moved(elsewhere), isDragging: false)
      backend.flush()
    }
    #expect(backend.writes.count == 1 + Engine.maxSnapBacks)
    #expect(backend.writes.last == WindowWrite(id: 1, frame: codeWindow))

    engine.windowMoved(1, report: moved(elsewhere), isDragging: false)
    engine.windowMoved(1, report: moved(elsewhere), isDragging: false)
    #expect(backend.writes.count == 1 + Engine.maxSnapBacks)
  }

  @Test("waits for mouse up before it snaps back a dragged window")
  func drag() throws {
    let (engine, backend) = try makeEngine()
    engine.windowAppeared(snapshot(1))
    backend.flush()
    backend.frames[1] = elsewhere
    engine.windowMoved(1, report: moved(elsewhere), isDragging: true)
    #expect(backend.writes.count == 1)
    engine.mouseReleased()
    backend.flush()
    #expect(backend.writes.count == 2)
    #expect(backend.frames[1] == codeWindow)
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

    engine.windowMoved(1, report: moved(anchored), isDragging: false)
    #expect(backend.writes.count == 3)

    engine.windowMoved(1, report: moved(elsewhere), isDragging: false)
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
    engine.windowMoved(1, report: moved(elsewhere), isDragging: false)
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
    #expect(changes == 4)
    engine.setSuspended("main", true)
    #expect(engine.headers.isEmpty)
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
}
