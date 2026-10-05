import Testing

@testable import GridlockCore

@Suite("parseLayout")
struct LayoutParserTests {
  @Test("parses the nested plan example")
  func nested() throws {
    let layout = try parseLayout("h(0.6, cell:code, v(0.5, cell:web, cell:chat))")
    #expect(
      layout
        == .split(
          axis: .horizontal, ratios: [0.6, 1 - 0.6],
          children: [
            .cell(id: "code", name: "code"),
            .split(
              axis: .vertical, ratios: [0.5, 0.5],
              children: [.cell(id: "web", name: "web"), .cell(id: "chat", name: "chat")]),
          ]))
    #expect(layout.cellIDs == ["code", "web", "chat"])
  }

  @Test("gives equal ratios when none are written")
  func equalRatios() throws {
    guard case .split(_, let ratios, _) = try parseLayout("v(cell:a,cell:b,cell:c,cell:d)") else {
      Issue.record("expected a split")
      return
    }
    #expect(ratios == [0.25, 0.25, 0.25, 0.25])
  }

  @Test("gives the remainder to the last child")
  func remainder() throws {
    guard case .split(_, let ratios, _) = try parseLayout("h(0.25, 0.5, cell:a, cell:b, cell:c)") else {
      Issue.record("expected a split")
      return
    }
    #expect(ratios == [0.25, 0.5, 0.25])
  }

  @Test("parses a single cell")
  func singleCell() throws {
    #expect(try parseLayout("  cell:main ") == .cell(id: "main", name: "main"))
  }

  @Test(
    "reports bad input with a message and offset",
    arguments: [
      ("", "expected \"cell:<name>\", \"h(\", or \"v(\"", 0),
      ("x(cell:a, cell:b)", "expected \"cell:<name>\", \"h(\", or \"v(\"", 0),
      ("h cell:a", "expected \"(\"", 2),
      ("h(cell:a, cell:b", "expected \",\" or \")\"", 16),
      ("cell:", "expected a cell name after \"cell:\"", 5),
      ("h(cell:a, cell:a)", "duplicate cell \"a\"", 10),
      ("h(cell:a)", "a split needs at least 2 children", 0),
      ("h(0.5, cell:a)", "a split needs at least 2 children", 0),
      ("h(0.2, 0.3, cell:a, cell:b)", "a split with 2 children takes 1 ratios or none, not 2", 0),
      ("v(1.2, cell:a, cell:b)", "ratios must be greater than 0 with a sum less than 1", 0),
      ("v(0, cell:a, cell:b)", "ratios must be greater than 0 with a sum less than 1", 0),
      ("h(0.1.2, cell:a, cell:b)", "invalid number \"0.1.2\"", 2),
      ("h(cell:a, 0.5, cell:b)", "expected \"cell:<name>\", \"h(\", or \"v(\"", 10),
      ("cell:a cell:b", "unexpected text after the layout", 7),
    ])
  func errors(source: String, message: String, offset: Int) {
    #expect(throws: LayoutParseError(message: message, offset: offset)) {
      try parseLayout(source)
    }
  }
}
