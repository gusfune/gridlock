import CoreGraphics
import Testing

@testable import GridlockCore

/// Display 1000×600, gap 8, header 24. Workspace `dev` starts as `code | chat`.
private func makeState(rules: [Rule] = []) throws -> State {
  State(
    settings: FrameSettings(gap: 8, headerHeight: 24),
    displays: [Display(id: "main", frame: CGRect(x: 0, y: 0, width: 1000, height: 600))],
    workspaces: [
      Workspace(
        name: "dev", display: "main", layout: try parseLayout("h(cell:code, cell:chat)"),
        tabbedCells: ["code"])
    ],
    rules: rules)
}

private func window(_ id: WindowID, app: String) -> WindowInfo {
  WindowInfo(
    id: id, bundleID: app, title: "w\(id)", role: "AXWindow", subrole: "AXStandardWindow", hasZoomButton: true
  )
}

private func blueprint(_ name: String) throws -> Blueprint {
  try #require(builtInBlueprints.first { $0.name == name })
}

private func ref(_ cell: CellID) -> CellRef {
  CellRef(workspace: "dev", cell: cell)
}

@Suite("Blueprints")
struct BlueprintTests {
  @Test("every built-in blueprint has a unique name and slots on cells that exist")
  func builtInsValid() {
    #expect(Set(builtInBlueprints.map(\.name)).count == builtInBlueprints.count)
    for blueprint in builtInBlueprints {
      for (cell, apps) in blueprint.slots {
        #expect(blueprint.layout.name(of: cell) != nil, "\(blueprint.name): \(cell)")
        #expect(!apps.isEmpty, "\(blueprint.name): \(cell)")
      }
    }
  }

  @Test("placements match slots first, then fill cells without a slot, then empty slot cells")
  func placements() throws {
    let code = try blueprint("Code")
    let placements = blueprintPlacements(
      code,
      windows: [
        (1, "com.apple.Safari"), (2, "com.apple.finder"), (3, "dev.zed.Zed"), (4, "com.apple.Notes"),
        (5, "com.apple.TextEdit"), (6, "dev.zed.Zed"),
      ])
    #expect(placements[1] == "browser")
    #expect(placements[3] == "editor")
    #expect(placements[6] == "editor")
    #expect(placements[2] == "terminal")
    #expect(placements[4] == nil)
    #expect(placements[5] == nil)

    let columns = try blueprint("Columns")
    let filled = blueprintPlacements(columns, windows: [(1, "a"), (2, "b")])
    #expect(filled == [1: "left", 2: "center"])
  }

  @Test("applyLayout moves every window, resets tabs and expansion, and focuses the first cell")
  func applyLayout() throws {
    let code = try blueprint("Code")
    var (state, _) = reduce(try makeState(), .windowAppeared(window(1, app: "dev.zed.Zed")))
    (state, _) = reduce(state, .focus(ref("chat")))
    (state, _) = reduce(state, .windowAppeared(window(2, app: "com.apple.Safari")))
    (state, _) = reduce(state, .windowAppeared(window(3, app: "com.apple.TextEdit")))
    (state, _) = reduce(state, .expand(.zoom))
    let windows = state.workspaces[0].cells.values.flatMap(\.windows)
    let (next, effects) = reduce(
      state,
      .applyLayout(
        workspace: "dev", layout: code.layout, slots: code.slots, placements: [1: "editor", 2: "browser"]))

    let workspace = next.workspaces[0]
    #expect(workspace.layout == code.layout)
    #expect(workspace.cells.values.flatMap(\.windows).sorted() == windows.sorted())
    #expect(next.cell(of: 1) == ref("editor"))
    #expect(next.cell(of: 2) == ref("browser"))
    #expect(next.cell(of: 3) != nil)
    #expect(workspace.expansion == nil)
    #expect(workspace.tabbedCells.isEmpty)
    #expect(workspace.slots == code.slots)
    #expect(next.focus == ref("editor"))
    #expect(effects.contains(.raise(1)))
  }

  @Test("a window with no placement goes to the cell closest to where it was")
  func closestCell() throws {
    let columns = try blueprint("Columns")
    var (state, _) = reduce(try makeState(), .focus(ref("chat")))
    (state, _) = reduce(state, .windowAppeared(window(1, app: "x")))
    let (next, _) = reduce(
      state, .applyLayout(workspace: "dev", layout: columns.layout, slots: [:], placements: [:]))
    #expect(next.cell(of: 1) == ref("right"))
  }

  @Test("a new window of a slot app goes to its slot cell, and a rule beats the slot")
  func slotPlacement() throws {
    let focus = try blueprint("Focus")
    let rule = try Rule(app: "com.apple.Safari", target: .cell(workspace: nil, cell: "editor"))
    var (state, _) = reduce(
      try makeState(rules: [rule]),
      .applyLayout(workspace: "dev", layout: focus.layout, slots: focus.slots, placements: [:]))
    (state, _) = reduce(state, .windowAppeared(window(1, app: "company.thebrowser.Browser")))
    #expect(state.cell(of: 1) == ref("browser"))
    (state, _) = reduce(state, .windowAppeared(window(2, app: "com.apple.Safari")))
    #expect(state.cell(of: 2) == ref("editor"))
  }

  @Test("a blueprint cell that loses its last window goes away with its slot")
  func emptiedCell() throws {
    let focus = try blueprint("Focus")
    var (state, _) = reduce(
      try makeState(),
      .applyLayout(workspace: "dev", layout: focus.layout, slots: focus.slots, placements: [:]))
    (state, _) = reduce(state, .windowAppeared(window(1, app: "dev.zed.Zed")))
    (state, _) = reduce(state, .windowAppeared(window(2, app: "com.apple.Safari")))
    (state, _) = reduce(state, .windowGone(2))
    #expect(state.workspaces[0].layout.cellIDs == ["editor"])
    #expect(state.workspaces[0].slots.keys.sorted() == ["editor"])
  }
}
