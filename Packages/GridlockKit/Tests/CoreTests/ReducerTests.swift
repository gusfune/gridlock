import CoreGraphics
import Testing

@testable import GridlockCore

/// Display 1000×600, gap 8, header 24, layout `code | chat` with equal widths.
/// code cell: x 8, w 488. chat cell: x 504, w 488. Window frames start at y 32, height 560.
private let codeWindow = CGRect(x: 8, y: 32, width: 488, height: 560)
private let chatWindow = CGRect(x: 504, y: 32, width: 488, height: 560)
private let code = CellRef(workspace: "dev", cell: "code")
private let chat = CellRef(workspace: "dev", cell: "chat")

private func makeState() throws -> State {
  State(
    settings: FrameSettings(gap: 8, headerHeight: 24),
    displays: [Display(id: "main", frame: CGRect(x: 0, y: 0, width: 1000, height: 600))],
    workspaces: [
      Workspace(name: "dev", display: "main", layout: try parseLayout("h(cell:code, cell:chat)")),
      Workspace(name: "mail", display: "main", layout: try parseLayout("cell:inbox")),
    ],
    rules: [
      try Rule(app: "com.tinyspeck.slackmacgap", target: .cell(workspace: nil, cell: "chat")),
      try Rule(app: "com.apple.mail", target: .cell(workspace: "mail", cell: "inbox")),
      try Rule(app: "com.apple.systempreferences", target: .float),
    ])
}

private func window(
  _ id: WindowID, app: String = "dev.zed.Zed", subrole: String = "AXStandardWindow", zoom: Bool = true
) -> WindowInfo {
  WindowInfo(id: id, bundleID: app, title: "w\(id)", role: "AXWindow", subrole: subrole, hasZoomButton: zoom)
}

/// Applies events in order and returns the final state and the effects of the last event.
private func run(_ state: State, _ events: [Event]) -> (State, [Effect]) {
  events.reduce((state, [])) { result, event in reduce(result.0, event) }
}

@Suite("reduce")
struct ReducerTests {
  @Test("initial effects show every header of the active workspaces")
  func initial() throws {
    #expect(
      initialEffects(for: try makeState()) == [
        .showHeader(chat, CGRect(x: 504, y: 8, width: 488, height: 24)),
        .showHeader(code, CGRect(x: 8, y: 8, width: 488, height: 24)),
      ])
  }

  @Test("an unassigned window opens as a tab in the focused cell")
  func focusedCellDefault() throws {
    let (state, effects) = reduce(try makeState(), .windowAppeared(window(1)))
    #expect(state.cell(of: 1) == code)
    #expect(effects == [.setFrame(1, codeWindow), .raise(1)])
  }

  @Test("a new window becomes the active tab")
  func newTabActive() throws {
    let (state, effects) = run(try makeState(), [.windowAppeared(window(1)), .windowAppeared(window(2))])
    #expect(state.contents(of: code)?.windows == [1, 2])
    #expect(state.contents(of: code)?.active == 2)
    #expect(effects == [.setFrame(2, codeWindow), .raise(2)])
  }

  @Test("a rule places the window in its home cell")
  func rulePlacement() throws {
    let (state, effects) = reduce(
      try makeState(), .windowAppeared(window(1, app: "com.tinyspeck.slackmacgap")))
    #expect(state.cell(of: 1) == chat)
    #expect(effects == [.setFrame(1, chatWindow), .raise(1)])
  }

  @Test("a rule for a hidden workspace places the window with no effects")
  func hiddenWorkspace() throws {
    let (state, effects) = reduce(try makeState(), .windowAppeared(window(1, app: "com.apple.mail")))
    #expect(state.cell(of: 1) == CellRef(workspace: "mail", cell: "inbox"))
    #expect(effects.isEmpty)
  }

  @Test("float rules and unmanaged subroles leave the window alone")
  func unmanaged() throws {
    let events: [Event] = [
      .windowAppeared(window(1, app: "com.apple.systempreferences")),
      .windowAppeared(window(2, subrole: "AXHelpTag")),
      .windowAppeared(window(3, subrole: "AXDialog", zoom: false)),
      .windowAppeared(
        WindowInfo(id: 4, bundleID: "x", title: "", role: "AXSheet", subrole: "", hasZoomButton: true)),
    ]
    let (state, effects) = run(try makeState(), events)
    #expect(effects.isEmpty)
    #expect([1, 2, 3, 4].allSatisfy { state.cell(of: $0) == nil })
  }

  @Test("a dialog with a zoom button is managed (Catalyst main windows)")
  func catalystDialog() throws {
    let (state, _) = reduce(try makeState(), .windowAppeared(window(1, subrole: "AXDialog", zoom: true)))
    #expect(state.cell(of: 1) == code)
  }

  @Test("a restore hint beats a rule, including a float rule")
  func restoreHint() throws {
    let state = try makeState()
    let (slack, _) = reduce(
      state, .windowAppeared(window(1, app: "com.tinyspeck.slackmacgap"), restoreHint: code))
    #expect(slack.cell(of: 1) == code)
    let (settings, _) = reduce(
      state, .windowAppeared(window(2, app: "com.apple.systempreferences"), restoreHint: chat))
    #expect(settings.cell(of: 2) == chat)
  }

  @Test("a hint to a missing cell falls back to the rule")
  func staleHint() throws {
    let stale = CellRef(workspace: "dev", cell: "gone")
    let (state, _) = reduce(
      try makeState(), .windowAppeared(window(1, app: "com.tinyspeck.slackmacgap"), restoreHint: stale))
    #expect(state.cell(of: 1) == chat)
  }

  @Test("rules apply only when a window is first seen")
  func manualBeatsRule() throws {
    let (state, effects) = run(
      try makeState(),
      [
        .windowAppeared(window(1, app: "com.tinyspeck.slackmacgap")),
        .focusCell(.right),
        .moveTab(.left),
        .windowAppeared(window(1, app: "com.tinyspeck.slackmacgap")),
      ])
    #expect(state.cell(of: 1) == code)
    #expect(effects.isEmpty)
  }

  @Test("closing the active tab raises the tab that takes its place")
  func windowGone() throws {
    let start = run(try makeState(), [.windowAppeared(window(1)), .windowAppeared(window(2))]).0
    let (state, effects) = reduce(start, .windowGone(2))
    #expect(state.contents(of: code)?.windows == [1])
    #expect(effects == [.raise(1)])

    let (inactiveGone, quiet) = reduce(start, .windowGone(1))
    #expect(inactiveGone.contents(of: code)?.active == 2)
    #expect(quiet.isEmpty)
  }

  @Test("focus moves to the neighbour and raises its active tab")
  func focusCell() throws {
    let start = reduce(try makeState(), .windowAppeared(window(1, app: "com.tinyspeck.slackmacgap"))).0
    let (state, effects) = reduce(start, .focusCell(.right))
    #expect(state.focus == chat)
    #expect(effects == [.raise(1)])
    #expect(reduce(state, .focusCell(.right)).0.focus == chat)
  }

  @Test("move tab sends the active tab to the neighbour and focus follows")
  func moveTab() throws {
    let start = run(try makeState(), [.windowAppeared(window(1)), .windowAppeared(window(2))]).0
    let (state, effects) = reduce(start, .moveTab(.right))
    #expect(state.contents(of: code)?.windows == [1])
    #expect(state.contents(of: chat)?.windows == [2])
    #expect(state.focus == chat)
    #expect(effects == [.setFrame(2, chatWindow), .raise(2)])
  }

  @Test("swap exchanges all tabs of two cells")
  func swap() throws {
    let start = run(
      try makeState(),
      [
        .windowAppeared(window(1)), .windowAppeared(window(2)),
        .windowAppeared(window(3, app: "com.tinyspeck.slackmacgap")),
      ]
    ).0
    let (state, effects) = reduce(start, .swap(.right))
    #expect(state.contents(of: chat)?.windows == [1, 2])
    #expect(state.contents(of: code)?.windows == [3])
    #expect(state.focus == chat)
    #expect(
      effects == [
        .setFrame(1, chatWindow), .setFrame(2, chatWindow), .setFrame(3, codeWindow), .raise(3), .raise(2),
      ])
  }

  @Test("assign moves a window, makes it active in the target, and focuses the target")
  func assign() throws {
    let start = run(try makeState(), [.windowAppeared(window(1)), .windowAppeared(window(2))]).0
    let (state, effects) = reduce(start, .assign(1, to: chat))
    #expect(state.contents(of: code)?.windows == [2])
    #expect(state.contents(of: chat)?.active == 1)
    #expect(state.focus == chat)
    #expect(effects == [.setFrame(1, chatWindow), .raise(1)])
  }

  @Test("assign to the window's own cell, a missing cell, or a hidden workspace does nothing")
  func assignNoop() throws {
    let start = run(try makeState(), [.windowAppeared(window(1))]).0
    let inbox = CellRef(workspace: "mail", cell: "inbox")
    for target in [code, CellRef(workspace: "dev", cell: "nope"), inbox] {
      let (state, effects) = reduce(start, .assign(1, to: target))
      #expect(state.contents(of: code)?.windows == [1])
      #expect(effects.isEmpty)
    }
    #expect(reduce(start, .assign(9, to: chat)).1.isEmpty)
  }

  @Test("assign collapses an expanded cell first")
  func assignCollapses() throws {
    let start = run(
      try makeState(), [.windowAppeared(window(1)), .windowAppeared(window(2)), .expand(.zoom)]
    ).0
    let (state, _) = reduce(start, .assign(2, to: chat))
    #expect(state.workspaces[0].expansion == nil)
    #expect(state.contents(of: chat)?.windows == [2])
  }

  @Test("swapCells exchanges two cells by reference, and the same cell does nothing")
  func swapCells() throws {
    let start = run(
      try makeState(),
      [.windowAppeared(window(1)), .windowAppeared(window(3, app: "com.tinyspeck.slackmacgap"))]
    ).0
    let (state, effects) = reduce(start, .swapCells(chat, to: code))
    #expect(state.contents(of: code)?.windows == [3])
    #expect(state.contents(of: chat)?.windows == [1])
    #expect(state.focus == code)
    #expect(effects == [.setFrame(1, chatWindow), .setFrame(3, codeWindow), .raise(1), .raise(3)])
    #expect(reduce(start, .swapCells(code, to: code)).1.isEmpty)
  }

  @Test("visibleCells gives the expanded geometry and leaves out covered cells")
  func visible() throws {
    let start = run(try makeState(), [.windowAppeared(window(1))]).0
    #expect(visibleCells(of: start)[chat]?.window == chatWindow)
    let zoomed = reduce(start, .expand(.zoom)).0
    #expect(visibleCells(of: zoomed).keys.sorted() == [code])
    #expect(visibleCells(of: zoomed)[code]?.window == CGRect(x: 8, y: 32, width: 984, height: 560))
  }

  @Test("split adds a cell, moves the active tab into it, and focuses it")
  func split() throws {
    let start = run(try makeState(), [.windowAppeared(window(1)), .windowAppeared(window(2))]).0
    let (state, effects) = reduce(start, .split(.vertical))
    let newCell = CellRef(workspace: "dev", cell: "code-2")
    #expect(
      state.workspaces[0].layout
        == .split(
          axis: .horizontal, ratios: [0.5, 0.5],
          children: [
            .split(
              axis: .vertical, ratios: [0.5, 0.5],
              children: [.cell(id: "code", name: "code"), .cell(id: "code-2", name: "code-2")]),
            .cell(id: "chat", name: "chat"),
          ]))
    #expect(state.contents(of: code)?.windows == [1])
    #expect(state.contents(of: newCell)?.windows == [2])
    #expect(state.focus == newCell)
    // The code column (y 8, height 584) splits into two 288 pt cells with an 8 pt gap.
    // The code header frame does not change, so only the new header is in the diff.
    #expect(
      effects == [
        .setFrame(1, CGRect(x: 8, y: 32, width: 488, height: 264)),
        .setFrame(2, CGRect(x: 8, y: 328, width: 488, height: 264)),
        .showHeader(newCell, CGRect(x: 8, y: 304, width: 488, height: 24)),
        .raise(2),
      ])
    #expect(
      reduce(state, .split(.vertical)).0.workspaces[0].layout.cellIDs == [
        "code", "code-2", "code-2-2", "chat",
      ])
  }

  @Test("zoom covers other headers and the same command toggles back")
  func zoomToggle() throws {
    let start = run(
      try makeState(),
      [.windowAppeared(window(1)), .windowAppeared(window(2, app: "com.tinyspeck.slackmacgap"))]
    ).0
    let (zoomed, effects) = reduce(start, .expand(.zoom))
    #expect(zoomed.workspaces[0].expansion == Expansion(cell: "code", mode: .zoom))
    #expect(
      effects == [
        .setFrame(1, CGRect(x: 8, y: 32, width: 984, height: 560)),
        .hideHeader(chat),
        .showHeader(code, CGRect(x: 8, y: 8, width: 984, height: 24)),
        .raise(1),
      ])

    let (restored, back) = reduce(zoomed, .expand(.zoom))
    #expect(restored.workspaces[0].expansion == nil)
    #expect(
      back == [
        .setFrame(1, codeWindow),
        .showHeader(chat, CGRect(x: 504, y: 8, width: 488, height: 24)),
        .showHeader(code, CGRect(x: 8, y: 8, width: 488, height: 24)),
      ])
  }

  @Test("expand with no ancestor on the axis does nothing")
  func expandNoAxis() throws {
    let (state, effects) = reduce(try makeState(), .expand(.vertical))
    #expect(state.workspaces[0].expansion == nil)
    #expect(effects.isEmpty)
  }

  @Test("a focus command collapses an expanded cell")
  func focusCollapses() throws {
    let zoomed = run(try makeState(), [.windowAppeared(window(1)), .expand(.horizontal)]).0
    #expect(zoomed.workspaces[0].expansion != nil)
    let (state, effects) = reduce(zoomed, .focusCell(.right))
    #expect(state.workspaces[0].expansion == nil)
    #expect(effects.first == .setFrame(1, codeWindow))
  }
}

@Suite("reduce: OS focus and native tabs")
struct ReducerFocusTests {
  @Test("a focused window becomes the active tab and its cell gets focus")
  func windowFocused() throws {
    let start = run(
      try makeState(),
      [
        .windowAppeared(window(1)), .windowAppeared(window(2)),
        .windowAppeared(window(3, app: "com.tinyspeck.slackmacgap")),
      ]
    ).0
    let (state, effects) = reduce(start, .windowFocused(1))
    #expect(state.contents(of: code)?.active == 1)
    #expect(effects.isEmpty)
    #expect(reduce(state, .windowFocused(3)).0.focus == chat)
    #expect(reduce(state, .windowFocused(99)).0.focus == code)
  }

  @Test("a replacement keeps the tab slot and the active index")
  func windowReplaced() throws {
    let start = run(try makeState(), [.windowAppeared(window(1)), .windowAppeared(window(2))]).0
    let (state, effects) = reduce(start, .windowReplaced(old: 2, new: 7))
    #expect(state.contents(of: code)?.windows == [1, 7])
    #expect(state.contents(of: code)?.active == 7)
    #expect(effects == [.setFrame(7, codeWindow)])
  }
}

@Suite("reduce: tabs")
struct ReducerTabTests {
  private func twoTabs() throws -> State {
    run(
      try makeState(),
      [
        .windowAppeared(window(1)), .windowAppeared(window(2)), .windowAppeared(window(3)),
        .windowAppeared(window(4, app: "com.tinyspeck.slackmacgap")),
      ]
    ).0
  }

  @Test("selectTab activates the tab, focuses its cell, and raises it")
  func selectTab() throws {
    let start = run(try twoTabs(), [.focusCell(.right)]).0
    let (state, effects) = reduce(start, .selectTab(code, index: 0))
    #expect(state.contents(of: code)?.active == 1)
    #expect(state.focus == code)
    #expect(effects == [.raise(1)])
    #expect(reduce(state, .selectTab(code, index: 9)).1.isEmpty)
  }

  @Test("cycleTab wraps in both directions")
  func cycleTab() throws {
    let start = try twoTabs()
    #expect(reduce(start, .cycleTab(1)).0.contents(of: code)?.active == 1)
    #expect(reduce(start, .cycleTab(-1)).0.contents(of: code)?.active == 2)
    #expect(reduce(start, .cycleTab(-1)).1 == [.raise(2)])
  }

  @Test("focus moves focus to a cell and keeps an expansion")
  func focusRef() throws {
    let start = run(try twoTabs(), [.expand(.horizontal)]).0
    let (state, effects) = reduce(start, .focus(chat))
    #expect(state.focus == chat)
    #expect(effects == [.raise(4)])
    #expect(state.workspaces[0].expansion != nil)
  }

  @Test("jumpToTab selects a tab of the focused cell and ignores a missing index")
  func jumpToTab() throws {
    let start = try twoTabs()
    let (state, effects) = reduce(start, .jumpToTab(0))
    #expect(state.contents(of: code)?.active == 1)
    #expect(effects == [.raise(1)])
    #expect(reduce(start, .jumpToTab(5)).1.isEmpty)
  }
}
