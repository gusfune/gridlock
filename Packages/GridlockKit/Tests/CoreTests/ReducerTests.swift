import CoreGraphics
import Testing

@testable import GridlockCore

/// Display 1000×600, gap 8, header 24, layout `code | chat` with equal widths.
/// code cell: x 8, w 488. chat cell: x 504, w 488. Window frames start at y 32, height 560.
private let codeWindow = CGRect(x: 8, y: 32, width: 488, height: 560)
private let chatWindow = CGRect(x: 504, y: 32, width: 488, height: 560)
private let code = CellRef(workspace: "dev", cell: "code")
private let chat = CellRef(workspace: "dev", cell: "chat")
private let inbox = CellRef(workspace: "mail", cell: "inbox")
private let inboxWindow = CGRect(x: 8, y: 32, width: 984, height: 560)
/// Bottom-right parking on the 1000×600 display: 1 pt stays inside.
private let inboxParked = CGRect(x: 999, y: 599, width: 984, height: 560)

private func makeState() throws -> State {
  State(
    settings: FrameSettings(gap: 8, headerHeight: 24),
    displays: [Display(id: "main", frame: CGRect(x: 0, y: 0, width: 1000, height: 600))],
    workspaces: [
      Workspace(
        name: "dev", display: "main", layout: try parseLayout("h(cell:code, cell:chat)"),
        tabbedCells: ["code"]),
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

  @Test("a rule for a hidden workspace places the window and parks it")
  func hiddenWorkspace() throws {
    let (state, effects) = reduce(try makeState(), .windowAppeared(window(1, app: "com.apple.mail")))
    #expect(state.cell(of: 1) == inbox)
    #expect(effects == [.park(1, inboxParked, restore: inboxWindow)])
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
      state,
      .windowAppeared(window(1, app: "com.tinyspeck.slackmacgap"), restoreHint: RestoreTarget(cell: code)))
    #expect(slack.cell(of: 1) == code)
    let (settings, _) = reduce(
      state,
      .windowAppeared(window(2, app: "com.apple.systempreferences"), restoreHint: RestoreTarget(cell: chat)))
    #expect(settings.cell(of: 2) == chat)
  }

  @Test("a hint to a missing cell falls back to the rule")
  func staleHint() throws {
    let stale = CellRef(workspace: "dev", cell: "gone")
    let (state, _) = reduce(
      try makeState(),
      .windowAppeared(window(1, app: "com.tinyspeck.slackmacgap"), restoreHint: RestoreTarget(cell: stale)))
    #expect(state.cell(of: 1) == chat)
  }

  @Test("a hint to a missing cell with a position goes to the closest cell, before the rule")
  func closestHint() throws {
    let stale = CellRef(workspace: "dev", cell: "gone")
    let right = RestoreTarget(cell: stale, center: CGPoint(x: 0.9, y: 0.5))
    let state = reduce(try makeState(), .windowAppeared(window(1), restoreHint: right)).0
    #expect(state.cell(of: 1) == chat)
    let left = RestoreTarget(cell: stale, center: CGPoint(x: 0.1, y: 0.1))
    let ruled = reduce(
      try makeState(), .windowAppeared(window(2, app: "com.tinyspeck.slackmacgap"), restoreHint: left)
    ).0
    #expect(ruled.cell(of: 2) == code)
    #expect(try makeState().relativeCenter(of: chat) == CGPoint(x: 0.748, y: 0.5))
  }

  @Test("a cell whose last window closes goes away; a new empty split stays")
  func emptiedCellGoesAway() throws {
    var state = reduce(try makeState(), .windowAppeared(window(1))).0
    state = reduce(state, .split(.horizontal)).0
    let cells = state.workspaces.first { $0.name == "dev" }?.layout.cellIDs ?? []
    #expect(cells.count == 3)
    state = reduce(state, .windowGone(1)).0
    let after = state.workspaces.first { $0.name == "dev" }?.layout.cellIDs ?? []
    #expect(after.count == 2)
  }

  @Test("a split that does not move the window focuses the new empty cell")
  func splitKeepsWindow() throws {
    let start = reduce(try makeState(), .windowAppeared(window(1))).0
    let source = try #require(start.cell(of: 1))
    let state = reduce(start, .split(.horizontal, movesWindow: false)).0
    let target = try #require(state.focus)
    #expect(target != source)
    #expect(state.cell(of: 1) == source)
    #expect(state.contents(of: target)?.windows.isEmpty == true)
  }

  @Test("remove empty cells keeps filled cells and one cell per workspace")
  func removeEmptyCells() throws {
    var state = reduce(try makeState(), .windowAppeared(window(1))).0
    state = reduce(state, .split(.horizontal)).0
    state = reduce(state, .removeEmptyCells).0
    for workspace in state.workspaces {
      let cells = workspace.layout.cellIDs
      #expect(cells.count == 1 || cells.allSatisfy { workspace.cells[$0]?.windows.isEmpty == false })
    }
    #expect(state.cell(of: 1) != nil)
  }

  @Test("the last cell of a workspace stays when its window closes")
  func lastCellStays() throws {
    var state = try makeState()
    state = reduce(state, .windowAppeared(window(1))).0
    state = reduce(state, .windowGone(1)).0
    state = reduce(state, .windowAppeared(window(2))).0
    state = reduce(state, .windowGone(2)).0
    #expect(state.workspaces.first { $0.name == "dev" }?.layout.cellIDs.count == 1)
  }

  @Test("set ratios changes one workspace's top split and resizes its windows")
  func setRatios() throws {
    let start = reduce(try makeState(), .windowAppeared(window(1))).0
    let (state, effects) = reduce(start, .setRatios(workspace: "dev", ratios: [0.75, 0.25]))
    guard case .split(_, let ratios, _) = try #require(state.workspaces.first { $0.name == "dev" }).layout
    else {
      Issue.record("dev has no top split")
      return
    }
    #expect(ratios == [0.75, 0.25])
    #expect(effects.contains { if case .setFrame(1, _) = $0 { true } else { false } })
    #expect(reduce(start, .setRatios(workspace: "dev", ratios: [0.5, 0.2])).0.workspaces == start.workspaces)
  }

  @Test("a position target picks the visible workspace of the display and the closest cell")
  func positionTarget() throws {
    let state = try makeState()
    let target = try #require(state.positionTarget(of: CGRect(x: 700, y: 100, width: 200, height: 100)))
    let placed = reduce(state, .windowAppeared(window(1), restoreHint: target)).0
    #expect(placed.cell(of: 1) == chat)
  }

  @Test("a reload moves windows of a removed cell to the closest remaining cell")
  func reloadClosest() throws {
    let start = run(try makeState(), [.focus(chat), .windowAppeared(window(1))]).0
    let fresh = Workspace(
      name: "dev", display: "main", layout: try parseLayout("v(0.6, cell:top, cell:bottom)"))
    let wide = Workspace(name: "dev", display: "main", layout: try parseLayout("h(cell:code, cell:right)"))
    let moved = reduce(start, .reconfigure(start.settings, workspaces: [wide], rules: [])).0
    #expect(moved.cell(of: 1) == CellRef(workspace: "dev", cell: "right"))
    #expect(
      reduce(start, .reconfigure(start.settings, workspaces: [fresh], rules: [])).0.cell(of: 1)
        == CellRef(workspace: "dev", cell: "top"))
  }

  @Test("a reload puts a window in its placement cell, and ignores a placement in a missing cell")
  func reloadPlacements() throws {
    let start = run(try makeState(), [.focus(chat), .windowAppeared(window(1)), .windowAppeared(window(2))]).0
    let wide = Workspace(name: "dev", display: "main", layout: try parseLayout("h(cell:code, cell:right)"))
    let moved = reduce(
      start,
      .reconfigure(
        start.settings, workspaces: [wide], rules: [],
        placements: [1: CellRef(workspace: "dev", cell: "code"), 2: CellRef(workspace: "dev", cell: "gone")])
    ).0
    #expect(moved.cell(of: 1) == CellRef(workspace: "dev", cell: "code"))
    #expect(moved.cell(of: 2) == CellRef(workspace: "dev", cell: "right"))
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

  @Test("assign moves a window out of a hidden workspace")
  func assignFromHidden() throws {
    let start = run(try makeState(), [.windowAppeared(window(1, app: "com.apple.mail"))]).0
    #expect(start.cell(of: 1)?.workspace == "mail" && !start.isActive("mail"))
    #expect(reduce(start, .assign(1, to: chat)).0.cell(of: 1) == chat)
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

@Suite("reduce: new-window placement and cell edits")
struct ReducerCellEditTests {
  private let slack = "com.tinyspeck.slackmacgap"

  @Test("a new window splits an occupied cell with tabs off along its longer side; a rule still stacks")
  func newWindowSplits() throws {
    let start = run(try makeState(), [.windowAppeared(window(1, app: slack)), .focus(chat)]).0
    let state = reduce(start, .windowAppeared(window(2))).0
    let half = CellRef(workspace: "dev", cell: "chat-2")
    // The chat cell is 488 wide and 584 tall, so it splits top and bottom.
    #expect(state.workspaces[0].layout.dsl == "h(0.5, cell:code, v(0.5, cell:chat, cell:chat-2))")
    #expect(state.contents(of: chat)?.windows == [1])
    #expect(state.contents(of: half)?.windows == [2])
    #expect(state.focus == half)

    let ruled = reduce(state, .windowAppeared(window(3, app: slack))).0
    #expect(ruled.contents(of: chat)?.windows == [1, 3])
    #expect(ruled.workspaces[0].layout == state.workspaces[0].layout)
  }

  @Test("a fixed layout stacks a new window as a tab and keeps a cell that loses its last window")
  func fixedLayout() throws {
    let start = run(
      try makeState(),
      [.setFixedLayout(workspace: "dev", isOn: true), .windowAppeared(window(1, app: slack)), .focus(chat)]
    ).0
    #expect(start.workspaces[0].isFixedLayout)
    var state = reduce(start, .windowAppeared(window(2))).0
    #expect(state.workspaces[0].layout == start.workspaces[0].layout)
    #expect(state.contents(of: chat)?.windows == [1, 2])
    state = run(state, [.windowGone(1), .windowGone(2), .removeEmptyCells]).0
    #expect(state.workspaces[0].layout == start.workspaces[0].layout)

    let unfixed = run(start, [.setFixedLayout(workspace: "dev", isOn: false), .windowAppeared(window(2))]).0
    #expect(unfixed.workspaces[0].layout.cellIDs == ["code", "chat", "chat-2"])
  }

  @Test("a rule cell ranks above a blueprint slot, and a scope limits both")
  func homeCell() throws {
    let state = run(
      try makeState(),
      [
        .applyLayout(
          workspace: "dev", layout: try parseLayout("h(cell:code, cell:chat)"),
          slots: ["code": ["com.tinyspeck.slackmacgap", "dev.zed.Zed"]], placements: [:])
      ]
    ).0
    #expect(state.homeCell(for: window(1, app: "com.tinyspeck.slackmacgap"), scope: nil) == chat)
    #expect(state.homeCell(for: window(1), scope: nil) == code)
    #expect(state.homeCell(for: window(1), scope: "mail") == nil)
    #expect(state.homeCell(for: window(1, app: "com.apple.systempreferences"), scope: nil) == nil)
  }

  @Test("a new layout keeps the fixed setting of the workspace", arguments: [true, false])
  func applyLayoutKeepsFixed(isFixed: Bool) throws {
    let state = run(
      try makeState(),
      [
        .setFixedLayout(workspace: "dev", isOn: isFixed),
        .applyLayout(workspace: "dev", layout: try parseLayout("cell:one"), slots: [:], placements: [:]),
      ]
    ).0
    #expect(state.workspaces[0].layout.cellIDs == ["one"])
    #expect(state.workspaces[0].isFixedLayout == isFixed)
  }

  @Test("a new window takes an empty focused cell, and stacks in a cell with tabs on")
  func newWindowFillsOrStacks() throws {
    let empty = run(try makeState(), [.focus(chat), .windowAppeared(window(1))]).0
    #expect(empty.contents(of: chat)?.windows == [1])
    #expect(empty.workspaces[0].layout.cellIDs == ["code", "chat"])

    let tabbed = run(empty, [.toggleTabs, .windowAppeared(window(2))]).0
    #expect(tabbed.workspaces[0].tabbedCells == ["code", "chat"])
    #expect(tabbed.contents(of: chat)?.windows == [1, 2])
    #expect(reduce(tabbed, .toggleTabs).0.workspaces[0].tabbedCells == ["code"])
  }

  @Test("remove cell gives the space to the siblings and keeps cells with windows and the last cell")
  func removeCell() throws {
    let start = run(try makeState(), [.windowAppeared(window(1)), .focus(chat)]).0
    let (state, effects) = reduce(start, .removeCell)
    #expect(state.workspaces[0].layout == .cell(id: "code", name: "code"))
    #expect(state.workspaces[0].cells.keys.sorted() == ["code"])
    #expect(state.focus == code)
    #expect(
      effects == [
        .setFrame(1, CGRect(x: 8, y: 32, width: 984, height: 560)),
        .hideHeader(chat),
        .showHeader(code, CGRect(x: 8, y: 8, width: 984, height: 24)),
      ])

    #expect(reduce(state, .removeCell).0.workspaces[0].layout == state.workspaces[0].layout)
    let occupied = run(start, [.focus(code), .removeCell]).0
    #expect(occupied.workspaces[0].layout.cellIDs == ["code", "chat"])
  }

  @Test("removing a cell shares its ratio among the siblings in proportion")
  func removeRatios() throws {
    let layout = try parseLayout("h(0.5, 0.25, cell:a, cell:b, cell:c)")
    #expect(layout.removingCell("b")?.dsl == "h(0.6666666666666666, cell:a, cell:c)")
    #expect(layout.removingCell("b")?.removingCell("c") == .cell(id: "a", name: "a"))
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

  @Test("activating a workspace parks the old one, shows the new one, and remembers focus")
  func activateWorkspace() throws {
    let start = run(
      try makeState(),
      [.windowAppeared(window(1)), .windowAppeared(window(2, app: "com.apple.mail")), .focusCell(.right)]
    ).0
    let (mail, effects) = reduce(start, .activateWorkspace("mail"))
    #expect(mail.activeWorkspaces["main"] == "mail")
    #expect(mail.focus == inbox)
    #expect(
      effects == [
        .park(1, CGRect(x: 999, y: 599, width: 488, height: 560), restore: codeWindow),
        .setFrame(2, inboxWindow),
        .hideHeader(chat), .hideHeader(code), .showHeader(inbox, CGRect(x: 8, y: 8, width: 984, height: 24)),
        .raise(2),
      ])
    let (dev, back) = reduce(mail, .activateWorkspace("dev"))
    #expect(dev.focus == chat)
    #expect(back.contains(.setFrame(1, codeWindow)) && back.last == .raise(1))
    #expect(reduce(dev, .activateWorkspace("nope")).1.isEmpty)
  }

  @Test("move to workspace parks the tab in the entry cell and keeps focus")
  func moveToWorkspace() throws {
    let start = run(try makeState(), [.windowAppeared(window(1)), .windowAppeared(window(2))]).0
    let (state, effects) = reduce(start, .moveToWorkspace("mail"))
    #expect(state.contents(of: inbox)?.windows == [2])
    #expect(state.focus == code)
    #expect(effects == [.park(2, inboxParked, restore: inboxWindow), .raise(1)])
    #expect(reduce(state, .moveToWorkspace("dev")).1.isEmpty)
  }

  @Test("focusing a parked window shows its workspace")
  func focusParked() throws {
    let start = run(
      try makeState(), [.windowAppeared(window(1)), .windowAppeared(window(2, app: "com.apple.mail"))]
    ).0
    let (state, effects) = reduce(start, .windowFocused(2))
    #expect(state.activeWorkspaces["main"] == "mail" && state.focus == inbox)
    #expect(effects.contains(.setFrame(2, inboxWindow)))
  }
}

/// Displays: `left` at x -1000, `center` at 0, and `right` at 1000, each 1000×600.
private let leftDisplay = Display(id: "left", frame: CGRect(x: -1000, y: 0, width: 1000, height: 600))
private let centerDisplay = Display(id: "center", frame: CGRect(x: 0, y: 0, width: 1000, height: 600))
private let rightDisplay = Display(id: "right", frame: CGRect(x: 1000, y: 0, width: 1000, height: 600))
private let full = CGRect(x: 8, y: 32, width: 984, height: 560)

/// One workspace `a` on center and one `b` on left, plus `c` hidden on center.
private func makeMultiState(_ displays: [Display] = [centerDisplay, leftDisplay]) throws -> State {
  let layout = try parseLayout("cell:only")
  return State(
    settings: FrameSettings(gap: 8, headerHeight: 24), displays: displays,
    workspaces: [
      Workspace(name: "a", display: "center", layout: layout),
      Workspace(name: "b", display: "left", layout: layout),
      Workspace(name: "c", display: "center", layout: layout),
    ],
    rules: [])
}

@Suite("reduce: displays")
struct DisplayTests {
  @Test("parking uses bottom-right, then bottom-left, and no corner between two displays")
  func corners() {
    let all = [leftDisplay, centerDisplay, rightDisplay]
    #expect(parkingCorner(of: rightDisplay, among: all) == .bottomRight)
    #expect(parkingCorner(of: leftDisplay, among: all) == .bottomLeft)
    #expect(parkingCorner(of: centerDisplay, among: all) == nil)
    #expect(
      parkedFrame(size: CGSize(width: 300, height: 200), display: leftDisplay.frame, corner: .bottomLeft)
        == CGRect(x: -1299, y: 599, width: 300, height: 200))
  }

  @Test("a display with no safe corner minimizes hidden windows and unminimizes them on return")
  func minimized() throws {
    let start = run(
      try makeMultiState([centerDisplay, leftDisplay, rightDisplay]), [.windowAppeared(window(1))]
    ).0
    let (hidden, effects) = reduce(start, .activateWorkspace("c"))
    #expect(effects.first == .minimize(1, restore: full))
    let (_, back) = reduce(hidden, .activateWorkspace("a"))
    #expect(Array(back.prefix(2)) == [.unminimize(1), .setFrame(1, full)])
  }

  @Test("move to display sends the tab to the active workspace of the next display, with wrap-around")
  func moveToDisplay() throws {
    let start = run(try makeMultiState(), [.windowAppeared(window(1))]).0
    let (state, effects) = reduce(start, .moveToDisplay(1))
    let b = CellRef(workspace: "b", cell: "only")
    #expect(state.cell(of: 1) == b && state.focus == b)
    #expect(effects.contains(.setFrame(1, full.offsetBy(dx: -1000, dy: 0))))
    #expect(reduce(state, .moveToDisplay(1)).0.cell(of: 1) == CellRef(workspace: "a", cell: "only"))
  }

  @Test("a disconnected display's workspaces park on the primary display and return on reconnect")
  func remap() throws {
    let start = run(try makeMultiState(), [.windowAppeared(window(1)), .moveToDisplay(1)]).0
    let (gone, effects) = reduce(start, .displaysChanged([centerDisplay], added: []))
    #expect(gone.workspaces.first { $0.name == "b" }?.display == "center")
    #expect(gone.activeWorkspaces == ["center": "a"])
    #expect(gone.focus == CellRef(workspace: "a", cell: "only"))
    #expect(effects.first == .park(1, CGRect(x: 999, y: 599, width: 984, height: 560), restore: full))
    let (back, _) = reduce(gone, .displaysChanged([centerDisplay, leftDisplay], added: []))
    #expect(back.activeWorkspaces == ["center": "a", "left": "b"])
    let added = Workspace(name: "d", display: "right", layout: try parseLayout("cell:only"))
    let (more, _) = reduce(
      back, .displaysChanged([centerDisplay, leftDisplay, rightDisplay], added: [added]))
    #expect(more.activeWorkspaces["right"] == "d")
  }
}

@Suite("reduce: float and reload")
struct ReloadTests {
  @Test("float toggle takes the focused window out of its cell and puts it back")
  func float() throws {
    var (state, effects) = run(try makeState(), [.windowAppeared(window(1)), .windowAppeared(window(2))])
    (state, effects) = run(state, [.windowFocused(1), .toggleFloat])
    #expect(state.floating == [1])
    #expect(state.cell(of: 1) == nil)
    // Every tab of a cell already has the cell frame, and the floated window keeps its frame.
    #expect(effects.isEmpty, "\(effects)")
    (state, effects) = reduce(state, .focus(chat))
    (state, effects) = reduce(state, .toggleFloat)
    #expect(state.floating.isEmpty)
    #expect(state.cell(of: 1) == chat)
    #expect(effects == [.setFrame(1, chatWindow), .raise(1)])
    (state, _) = reduce(state, .windowGone(1))
    #expect(state.focusedWindow == nil)
  }

  @Test("a closed floating window leaves the floating set")
  func floatGone() throws {
    let (state, _) = run(
      try makeState(), [.windowAppeared(window(1)), .windowFocused(1), .toggleFloat, .windowGone(1)])
    #expect(state.floating.isEmpty)
  }

  @Test("workspace commands take a position when no workspace has that name")
  func workspacePosition() throws {
    let (state, _) = reduce(try makeState(), .activateWorkspace("2"))
    #expect(state.activeWorkspaces["main"] == "mail")
    #expect(reduce(state, .activateWorkspace("9")).0.activeWorkspaces["main"] == "mail")
  }

  @Test("reload keeps cells that still exist and moves the rest, never dropping a window")
  func reconfigure() throws {
    var (state, _) = run(
      try makeState(),
      [
        .windowAppeared(window(1)), .windowAppeared(window(2, app: "com.tinyspeck.slackmacgap")),
        .windowAppeared(window(3, app: "com.apple.mail")), .focus(chat),
      ])
    let workspaces = [
      Workspace(name: "dev", display: "main", layout: try parseLayout("v(cell:code, cell:notes)")),
      Workspace(name: "web", display: "main", layout: try parseLayout("cell:page")),
    ]
    let effects: [Effect]
    (state, effects) = reduce(
      state, .reconfigure(FrameSettings(gap: 0, headerHeight: 24), workspaces: workspaces, rules: []))
    // `chat` and `mail` are gone. Their centres (right half, whole display) lie in `notes`, the
    // bottom half, so their windows join it as tabs.
    #expect(state.contents(of: code)?.windows == [1])
    #expect(state.contents(of: CellRef(workspace: "dev", cell: "notes"))?.windows == [2, 3])
    #expect(state.activeWorkspaces["main"] == "dev")
    #expect(state.focus == code)
    #expect(state.rules.isEmpty)
    #expect(effects.contains(.setFrame(1, CGRect(x: 0, y: 24, width: 1000, height: 276))))
    #expect(effects.contains(.hideHeader(chat)))
  }

  @Test("reload keeps the active workspace, the expansion, and the last focus when they still exist")
  func reconfigureKeeps() throws {
    var (state, _) = run(try makeState(), [.activateWorkspace("mail"), .expand(.zoom)])
    let same = try makeState().workspaces
    (state, _) = reduce(state, .reconfigure(state.settings, workspaces: same, rules: state.rules))
    #expect(state.activeWorkspaces["main"] == "mail")
    #expect(state.focus == inbox)
    #expect(state.workspaces[1].expansion == Expansion(cell: "inbox", mode: .zoom))
  }

  @Test("the layout DSL reads back to the same tree")
  func dsl() throws {
    let layout = try parseLayout("h(0.6, cell:code, v(cell:web, cell:chat, cell:x-2))")
    #expect(
      layout.dsl
        == "h(0.6, cell:code, v(0.3333333333333333, 0.3333333333333333, cell:web, cell:chat, cell:x-2))")
    #expect(try parseLayout(layout.dsl).dsl == layout.dsl)
  }
}

/// Scratchpad on the 1000×600 display: 600×420, centred.
private let scratchFrame = CGRect(x: 200, y: 90, width: 600, height: 420)
private let scratchParked = CGRect(x: 999, y: 599, width: 600, height: 420)

extension ReducerTests {
  @Test("move to scratchpad parks the window, and toggle shows it centred and focused")
  func scratchpadToggle() throws {
    var (state, effects) = run(
      try makeState(), [.windowAppeared(window(1)), .windowAppeared(window(2)), .windowFocused(2)])
    (state, effects) = reduce(state, .moveToScratchpad)
    #expect(state.scratchpad == [2])
    #expect(state.cell(of: 2) == nil)
    #expect(state.scratchpadDisplay == nil)
    #expect(effects == [.park(2, scratchParked, restore: scratchFrame), .raise(1)])

    (state, effects) = reduce(state, .toggleScratchpad)
    #expect(state.scratchpadDisplay == "main")
    #expect(state.focusedWindow == 2)
    #expect(effects == [.setFrame(2, scratchFrame), .raise(2)])

    // Focus inside the scratchpad: the toggle hides it.
    (state, effects) = reduce(state, .toggleScratchpad)
    #expect(state.scratchpadDisplay == nil)
    #expect(effects == [.park(2, scratchParked, restore: scratchFrame)])
  }

  @Test("toggle with focus outside the shown scratchpad raises it")
  func scratchpadRaise() throws {
    var (state, _) = run(
      try makeState(),
      [
        .windowAppeared(window(1)), .windowAppeared(window(2)), .windowFocused(2), .moveToScratchpad,
        .toggleScratchpad,
      ])
    (state, _) = reduce(state, .windowFocused(1))
    let effects: [Effect]
    (state, effects) = reduce(state, .toggleScratchpad)
    #expect(state.scratchpadDisplay == "main")
    #expect(effects == [.raise(2)])
  }

  @Test("move on a scratchpad window puts it back as a tab of the focused cell")
  func scratchpadMoveBack() throws {
    var (state, effects) = run(
      try makeState(),
      [
        .windowAppeared(window(1)), .windowAppeared(window(2)), .windowFocused(2), .moveToScratchpad,
        .toggleScratchpad,
      ])
    (state, effects) = reduce(state, .moveToScratchpad)
    #expect(state.scratchpad.isEmpty)
    #expect(state.contents(of: code)?.windows == [1, 2])
    #expect(effects == [.setFrame(2, codeWindow), .raise(2)])
  }

  @Test("a scratchpad rule sends a new window to the hidden scratchpad")
  func scratchpadRule() throws {
    var state = try makeState()
    state.rules = [try Rule(app: "com.mitchellh.ghostty", target: .scratchpad)]
    let (next, effects) = reduce(state, .windowAppeared(window(1, app: "com.mitchellh.ghostty")))
    #expect(next.scratchpad == [1])
    #expect(effects == [.park(1, scratchParked, restore: scratchFrame)])
  }

  @Test("focusing a hidden scratchpad window shows the scratchpad, and closing the last one hides it")
  func scratchpadFocusAndGone() throws {
    var (state, _) = run(
      try makeState(), [.windowAppeared(window(1)), .windowFocused(1), .moveToScratchpad, .windowFocused(1)])
    #expect(state.scratchpadDisplay == "main")
    (state, _) = reduce(state, .windowGone(1))
    #expect(state.scratchpad.isEmpty)
    #expect(state.scratchpadDisplay == nil)
  }

  @Test("focus window shows its hidden workspace and selects its tab")
  func focusWindowCommand() throws {
    let (state, effects) = run(
      try makeState(),
      [
        .windowAppeared(window(1)), .windowAppeared(window(2)),
        .windowAppeared(window(3, app: "com.apple.mail")), .focusWindow(1),
      ])
    #expect(state.contents(of: code)?.active == 1)
    #expect(state.focus == code)
    #expect(effects == [.raise(1)])
    let (mail, mailEffects) = reduce(state, .focusWindow(3))
    #expect(mail.activeWorkspaces["main"] == "mail")
    #expect(mail.focus == inbox)
    #expect(mailEffects.last == .raise(3))
  }
}

/// `makeState` in spaces mode, with window 1 in `code` and window 2 (Mail) in `inbox`.
private func makeSpacesState() throws -> State {
  var state = try makeState()
  state.hidesWithSpaces = true
  return run(state, [.windowAppeared(window(1)), .windowAppeared(window(2, app: "com.apple.mail"))]).0
}

@Suite("reduce: spaces mode")
struct SpacesModeReducerTests {
  @Test("a hidden workspace gets no park or minimize effects")
  func noParking() throws {
    let state = try makeSpacesState()
    #expect(state.cell(of: 2) == inbox)
    let effects = reduce(try makeSpacesState(), .windowAppeared(window(3, app: "com.apple.mail"))).1
    #expect(!effects.contains { if case .park = $0 { true } else { false } })
    #expect(!effects.contains { if case .minimize = $0 { true } else { false } })
    #expect(!effects.contains { if case .setFrame(2, _) = $0 { true } else { false } })
  }

  @Test("activateWorkspace and focus on a hidden window change nothing; only macOS shows a Space")
  func onlySpacesShow() throws {
    let state = try makeSpacesState()
    #expect(reduce(state, .activateWorkspace("mail")).0.activeWorkspaces == ["main": "dev"])
    let focused = reduce(state, .windowFocused(2)).0
    #expect(focused.activeWorkspaces == ["main": "dev"] && focused.focus == state.focus)
  }

  @Test("spacesObserved shows a workspace, writes its windows, and raises nothing")
  func observed() throws {
    let (state, effects) = reduce(try makeSpacesState(), .spacesObserved(shown: ["main": "mail"], moves: [:]))
    #expect(state.activeWorkspaces == ["main": "mail"])
    #expect(state.focus == inbox)
    #expect(effects.contains(.setFrame(2, inboxWindow)))
    #expect(!effects.contains { if case .raise = $0 { true } else { false } })
    #expect(!effects.contains { if case .setFrame(1, _) = $0 { true } else { false } })
  }

  @Test("spacesObserved moves a window to the entry cell of a hidden workspace")
  func movesToHidden() throws {
    let (state, effects) = reduce(try makeSpacesState(), .spacesObserved(shown: [:], moves: [1: "mail"]))
    #expect(state.cell(of: 1) == inbox)
    #expect(state.activeWorkspaces == ["main": "dev"])
    #expect(!effects.contains { if case .setFrame(1, _) = $0 { true } else { false } })
  }

  @Test("a Space switch and moves in one event give only the final effects")
  func finalOnly() throws {
    let (state, effects) = reduce(
      try makeSpacesState(), .spacesObserved(shown: ["main": "mail"], moves: [2: "dev"]))
    #expect(state.cell(of: 2) == code)
    #expect(state.activeWorkspaces == ["main": "mail"])
    #expect(effects.filter { if case .setFrame = $0 { true } else { false } }.isEmpty)
  }

  @Test(
    "a scoped new window ignores a rule's workspace and uses its cell, and a foreign hint uses its position")
  func scopedPlacement() throws {
    var state = try makeState()
    state.hidesWithSpaces = true
    state = reduce(state, .windowAppeared(window(1, app: "com.apple.mail"), workspace: "dev")).0
    #expect(state.cell(of: 1)?.workspace == "dev")
    let hint = RestoreTarget(cell: inbox, center: CGPoint(x: 700, y: 100))
    state = reduce(state, .windowAppeared(window(2), restoreHint: hint, workspace: "dev")).0
    #expect(state.cell(of: 2) == chat)
  }

  @Test("pruneEmptyCells touches only the named workspaces")
  func prune() throws {
    var state = try makeState()
    state = run(state, [.split(.horizontal, movesWindow: false)]).0
    let cells = state.workspaces.map(\.layout.cellIDs.count)
    #expect(reduce(state, .pruneEmptyCells(["mail"])).0.workspaces.map(\.layout.cellIDs.count) == cells)
  }
}

@Suite("moveDivider")
struct MoveDividerTests {
  private func state(_ layout: String) throws -> State {
    State(
      settings: FrameSettings(gap: 8, headerHeight: 24),
      displays: [Display(id: "main", frame: CGRect(x: 0, y: 0, width: 1000, height: 600))],
      workspaces: [
        Workspace(name: "dev", display: "main", layout: try parseLayout(layout)),
        Workspace(name: "mail", display: "main", layout: try parseLayout("h(cell:x, cell:y)")),
      ],
      rules: [])
  }

  private func move(_ state: State, _ before: CellID, _ after: CellID, to position: Double) -> State {
    reduce(state, .moveDivider(DividerID(workspace: "dev", before: before, after: after), to: position)).0
  }

  private func ratios(_ layout: Layout) -> [Double] {
    guard case .split(_, let ratios, _) = layout else {
      return []
    }
    return ratios
  }

  private func isClose(_ values: [Double], _ expected: [Double]) -> Bool {
    values.count == expected.count && zip(values, expected).allSatisfy { abs($0 - $1) < 1e-9 }
  }

  @Test(
    "puts the divider at the position and keeps 10 % for each side",
    arguments: [
      ("h(0.5, cell:a, cell:b)", 256, [0.25, 0.75]),
      ("h(0.5, cell:a, cell:b)", 0, [0.1, 0.9]),
      ("h(0.5, cell:a, cell:b)", 1000, [0.9, 0.1]),
      ("h(0.05, cell:a, cell:b)", 0, [0.05, 0.95]),
    ] as [(String, Double, [Double])])
  func twoCells(layout: String, position: Double, expected: [Double]) throws {
    let next = move(try state(layout), "a", "b", to: position)
    #expect(isClose(ratios(next.workspaces[0].layout), expected))
  }

  @Test("the other cells of the row share the change in proportion, and the divider follows the cursor")
  func threeCells() throws {
    let next = move(try state("h(0.25, 0.25, cell:a, cell:b, cell:c)"), "b", "c", to: 600)
    let result = ratios(next.workspaces[0].layout)
    #expect(abs(result[2] / result[0] - 2) < 1e-9)
    #expect(result[1] > 0.25)
    let divider = visibleDividers(of: next)[DividerID(workspace: "dev", before: "b", after: "c")]
    #expect(abs(try #require(divider).frame.midX - 600) <= 1)
  }

  @Test("changes only the split of the divider")
  func nested() throws {
    let start = try state("h(0.5, cell:a, v(0.5, cell:b, h(0.5, cell:c, cell:d)))")
    let next = move(start, "b", "c", to: 200)
    guard case .split(_, let outer, let children) = next.workspaces[0].layout,
      case .split(_, let inner, let rows) = children[1]
    else {
      Issue.record("the layout changed its shape")
      return
    }
    #expect(outer == [0.5, 0.5] && ratios(rows[1]) == [0.5, 0.5])
    // 584 high, one gap: (200 - 8 - 4) / 576.
    #expect(isClose(inner, [188.0 / 576, 388.0 / 576]))
    #expect(visibleFrames(of: next).isEmpty)
  }

  @Test("ignores an unknown divider, a hidden workspace, and an expanded workspace")
  func ignored() throws {
    let start = try state("h(cell:a, cell:b, cell:c)")
    #expect(move(start, "a", "c", to: 200).workspaces == start.workspaces)
    let hidden = Event.moveDivider(DividerID(workspace: "mail", before: "x", after: "y"), to: 200)
    #expect(reduce(start, hidden).0.workspaces == start.workspaces)
    let expanded = reduce(start, .expand(.zoom)).0
    #expect(expanded.workspaces[0].expansion != nil && visibleDividers(of: expanded).isEmpty)
    #expect(move(expanded, "a", "b", to: 200).workspaces == expanded.workspaces)
  }

  @Test("resizes a fixed grid, keeps empty cells, and moves the windows")
  func fixedGrid() throws {
    let start = run(
      try state("h(cell:a, cell:b)"),
      [.setFixedLayout(workspace: "dev", isOn: true), .windowAppeared(window(1))]
    ).0
    let (next, effects) = reduce(
      start, .moveDivider(DividerID(workspace: "dev", before: "a", after: "b"), to: 256))
    #expect(next.workspaces[0].layout.cellIDs == ["a", "b"])
    #expect(effects.contains(.setFrame(1, CGRect(x: 8, y: 32, width: 244, height: 560))))
  }
}
