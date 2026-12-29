import CoreGraphics
import Testing

@testable import GridlockCore

@Suite("LayoutFrames")
struct FrameMathTests {
  let display = CGRect(x: 0, y: 0, width: 1000, height: 600)
  let settings = FrameSettings(gap: 8, headerHeight: 24)

  /// a | (b / (c | d))
  let nested = try! parseLayout("h(0.5, cell:a, v(0.5, cell:b, h(0.5, cell:c, cell:d)))")

  @Test("applies gaps, ratios, and the header inset")
  func twoColumns() throws {
    let frames = LayoutFrames(
      layout: try parseLayout("h(0.6, cell:a, cell:b)"), display: display, settings: settings)
    // Root 984 wide, minus one 8 pt gap: 976. 0.6 × 976 = 585.6, rounded to 586.
    let a = try #require(frames.cells["a"])
    #expect(a.cell == CGRect(x: 8, y: 8, width: 586, height: 584))
    #expect(a.header == CGRect(x: 8, y: 8, width: 586, height: 24))
    #expect(a.window == CGRect(x: 8, y: 32, width: 586, height: 560))
    #expect(frames.cells["b"]?.cell == CGRect(x: 602, y: 8, width: 390, height: 584))
  }

  @Test("rounds ratios to whole points with no drift")
  func rounding() throws {
    let frames = LayoutFrames(
      layout: try parseLayout("h(cell:a, cell:b, cell:c)"), display: display,
      settings: FrameSettings(gap: 0, headerHeight: 0))
    #expect(frames.cells["a"]?.cell.width == 333)
    #expect(frames.cells["b"]?.cell == CGRect(x: 333, y: 0, width: 334, height: 600))
    #expect(frames.cells["c"]?.cell == CGRect(x: 667, y: 0, width: 333, height: 600))
  }

  @Test("places cells on a display with an offset origin")
  func offsetDisplay() throws {
    let frames = LayoutFrames(
      layout: try parseLayout("v(cell:top, cell:bottom)"),
      display: CGRect(x: 1440, y: -200, width: 800, height: 1000), settings: settings)
    #expect(frames.cells["top"]?.cell == CGRect(x: 1448, y: -192, width: 784, height: 488))
    #expect(frames.cells["bottom"]?.cell == CGRect(x: 1448, y: 304, width: 784, height: 488))
  }

  @Test("expand-h takes the outermost h split x-range and keeps the y-range")
  func expandHorizontal() throws {
    let frames = LayoutFrames(layout: nested, display: display, settings: settings)
    let c = try #require(frames.cells["c"]).cell
    let expanded = try #require(frames.expanded("c", mode: .horizontal))
    #expect(expanded.cell == CGRect(x: 8, y: c.minY, width: 984, height: c.height))
    #expect(expanded.window.minY == c.minY + 24)
    #expect(frames.covered(by: expanded.cell, except: "c") == ["a", "d"])
  }

  @Test("expand-v takes the outermost v split y-range and keeps the x-range")
  func expandVertical() throws {
    let frames = LayoutFrames(layout: nested, display: display, settings: settings)
    let c = try #require(frames.cells["c"]).cell
    let expanded = try #require(frames.expanded("c", mode: .vertical))
    #expect(expanded.cell == CGRect(x: c.minX, y: 8, width: c.width, height: 584))
    #expect(frames.covered(by: expanded.cell, except: "c") == ["b"])
  }

  @Test("expand does nothing without an ancestor on that axis")
  func expandWithoutAxis() {
    let frames = LayoutFrames(layout: nested, display: display, settings: settings)
    #expect(frames.expanded("a", mode: .vertical) == nil)
    #expect(frames.expanded("missing", mode: .zoom) == nil)
  }

  @Test("zoom takes the display minus gaps and covers every other cell")
  func zoom() throws {
    let frames = LayoutFrames(layout: nested, display: display, settings: settings)
    let zoomed = try #require(frames.expanded("d", mode: .zoom))
    #expect(zoomed.cell == CGRect(x: 8, y: 8, width: 984, height: 584))
    #expect(frames.covered(by: zoomed.cell, except: "d") == ["a", "b", "c"])
  }

  @Test(
    "finds the neighbour in each direction",
    arguments: [
      ("a", Direction.right, "b"),
      ("a", .left, nil),
      ("b", .down, "c"),
      ("b", .left, "a"),
      ("c", .right, "d"),
      ("d", .left, "c"),
      ("d", .up, "b"),
      ("d", .right, nil),
      ("c", .left, "a"),
    ] as [(CellID, Direction, CellID?)])
  func neighbours(from: CellID, direction: Direction, expected: CellID?) {
    let frames = LayoutFrames(layout: nested, display: display, settings: settings)
    #expect(frames.neighbour(of: from, toward: direction) == expected)
  }

  @Test("reports one divider per gap, with the cells that touch it")
  func dividers() {
    let dividers = LayoutFrames(layout: nested, display: display, settings: settings).dividers
    let byCells = Dictionary(uniqueKeysWithValues: dividers.map { ("\($0.before)|\($0.after)", $0) })
    #expect(Set(byCells.keys) == ["a|b", "b|c", "c|d"])
    #expect(byCells["a|b"]?.axis == .horizontal)
    #expect(byCells["a|b"]?.frame == CGRect(x: 496, y: 8, width: 8, height: 584))
    #expect(byCells["a|b"]?.cells == ["a", "b", "c"])
    #expect(byCells["b|c"]?.axis == .vertical)
    #expect(byCells["b|c"]?.frame == CGRect(x: 504, y: 296, width: 488, height: 8))
    #expect(byCells["b|c"]?.cells == ["b", "c", "d"])
    #expect(byCells["c|d"]?.axis == .horizontal)
    #expect(byCells["c|d"]?.frame == CGRect(x: 744, y: 304, width: 8, height: 288))
  }

  @Test("a divider with gap 0 has no width, and only the cells next to it")
  func dividersWithNoGap() throws {
    let dividers = LayoutFrames(
      layout: try parseLayout("h(h(cell:a, cell:b), cell:c)"), display: display,
      settings: FrameSettings(gap: 0, headerHeight: 24)
    ).dividers
    let outer = try #require(dividers.first { $0.after == "c" })
    #expect(outer.frame == CGRect(x: 500, y: 0, width: 0, height: 600))
    #expect(outer.before == "b" && outer.cells == ["b", "c"])
  }
}
