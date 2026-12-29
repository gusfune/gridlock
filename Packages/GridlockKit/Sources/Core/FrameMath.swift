// AI-generated (Claude, Gridlock M1 Core): frame math for cells, headers, expand, and neighbours.
//
// All rectangles use the AX coordinate space: top-left origin on the primary display, y grows down.
// So the header sits at `minY` of its cell.
import CoreGraphics

/// Gap and header size, in points.
public struct FrameSettings: Sendable, Hashable {
  /// Space around the display edge and between cells.
  public var gap: CGFloat
  /// Height of the header strip at the top of each cell.
  public var headerHeight: CGFloat

  public init(gap: CGFloat, headerHeight: CGFloat) {
    self.gap = gap
    self.headerHeight = headerHeight
  }
}

/// The frames of one cell: the full cell, its header, and the window area below the header.
public struct CellGeometry: Sendable, Equatable {
  public let cell: CGRect
  public let header: CGRect
  public let window: CGRect

  init(cell: CGRect, headerHeight: CGFloat) {
    let headerHeight = min(headerHeight, cell.height)
    self.cell = cell
    header = CGRect(x: cell.minX, y: cell.minY, width: cell.width, height: headerHeight)
    window = CGRect(
      x: cell.minX, y: cell.minY + headerHeight, width: cell.width, height: cell.height - headerHeight)
  }
}

/// How a cell grows over its neighbours. See "Expand" in PLAN.md.
public enum ExpandMode: Sendable, Hashable {
  /// Take the x-range of the outermost ancestor `h` split. Keep the y-range.
  case horizontal
  /// Take the y-range of the outermost ancestor `v` split. Keep the x-range.
  case vertical
  /// Take the full display frame minus gaps.
  case zoom
}

/// A direction for focus, swap, and move-tab commands.
public enum Direction: Sendable, Hashable {
  case left, right, up, down
}

/// Names the gap between two adjacent children of one split.
public struct DividerID: Sendable, Hashable {
  public let workspace: String
  /// The last cell of the child before the gap.
  public let before: CellID
  /// The first cell of the child after the gap.
  public let after: CellID
}

/// The gap between two adjacent children of one split. The user drags it to resize them.
public struct CellDivider: Sendable, Equatable {
  public let before: CellID
  public let after: CellID
  /// The axis of the split, so the direction the divider moves in.
  public let axis: Axis
  /// The gap over the full cross size of the split, in AX coordinates.
  public let frame: CGRect
  /// The cells that touch the gap.
  public let cells: [CellID]
  let split: CGRect
}

/// The resolved frames of one layout on one display.
public struct LayoutFrames: Sendable {
  /// Geometry per cell.
  public let cells: [CellID: CellGeometry]
  public let dividers: [CellDivider]
  /// Cell IDs in layout order. Used for deterministic tie-breaks.
  let order: [CellID]
  /// Per cell, the axis and frame of each ancestor split, root first.
  let ancestors: [CellID: [(axis: Axis, frame: CGRect)]]
  /// The display frame minus the outer gap.
  let root: CGRect
  let headerHeight: CGFloat

  /// Computes the frames of `layout` inside `display`.
  ///
  /// Split edges are rounded to whole points from the cumulative ratio, so rounding errors do not
  /// add up across children. The last child always ends at the split edge.
  ///
  /// - Parameters:
  ///   - layout: The layout tree.
  ///   - display: The visible display frame (without menu bar and Dock), in AX coordinates.
  ///   - settings: Gap and header height.
  public init(layout: Layout, display: CGRect, settings: FrameSettings) {
    let root = display.insetBy(dx: settings.gap, dy: settings.gap).integral
    var cells: [CellID: CellGeometry] = [:]
    var ancestors: [CellID: [(axis: Axis, frame: CGRect)]] = [:]
    var dividers: [CellDivider] = []

    func visit(_ node: Layout, frame: CGRect, path: [(axis: Axis, frame: CGRect)]) {
      switch node {
      case .cell(let id, _):
        cells[id] = CellGeometry(cell: frame, headerHeight: settings.headerHeight)
        ancestors[id] = path
      case .split(let axis, let ratios, let children):
        let frames = divide(frame, axis: axis, ratios: ratios, gap: settings.gap)
        for (child, childFrame) in zip(children, frames) {
          visit(child, frame: childFrame, path: path + [(axis, frame)])
        }
        for index in children.indices.dropLast() {
          let (first, second) = (children[index].cellIDs, children[index + 1].cellIDs)
          let isHorizontal = axis == .horizontal
          let start = isHorizontal ? frames[index].maxX : frames[index].maxY
          let end = isHorizontal ? frames[index + 1].minX : frames[index + 1].minY
          let touching =
            first.filter { id in
              cells[id].map { abs((isHorizontal ? $0.cell.maxX : $0.cell.maxY) - start) <= 1 } ?? false
            }
            + second.filter { id in
              cells[id].map { abs((isHorizontal ? $0.cell.minX : $0.cell.minY) - end) <= 1 } ?? false
            }
          dividers.append(
            CellDivider(
              before: first.last!, after: second.first!, axis: axis,
              frame: isHorizontal
                ? CGRect(x: start, y: frame.minY, width: end - start, height: frame.height)
                : CGRect(x: frame.minX, y: start, width: frame.width, height: end - start),
              cells: touching, split: frame))
        }
      }
    }
    visit(layout, frame: root, path: [])

    self.cells = cells
    self.ancestors = ancestors
    self.dividers = dividers
    self.order = layout.cellIDs
    self.root = root
    self.headerHeight = settings.headerHeight
  }

  /// Returns the geometry of `id` when expanded with `mode`.
  ///
  /// - Returns: `nil` when the cell does not exist, or when it has no ancestor split on the
  ///   expand axis. In that case the command does nothing.
  public func expanded(_ id: CellID, mode: ExpandMode) -> CellGeometry? {
    guard let own = cells[id]?.cell, let path = ancestors[id] else {
      return nil
    }
    let frame: CGRect
    switch mode {
    case .zoom:
      frame = root
    case .horizontal:
      guard let outer = path.first(where: { $0.axis == .horizontal })?.frame else {
        return nil
      }
      frame = CGRect(x: outer.minX, y: own.minY, width: outer.width, height: own.height)
    case .vertical:
      guard let outer = path.first(where: { $0.axis == .vertical })?.frame else {
        return nil
      }
      frame = CGRect(x: own.minX, y: outer.minY, width: own.width, height: outer.height)
    }
    return CellGeometry(cell: frame, headerHeight: headerHeight)
  }

  /// Returns the cells whose frame overlaps `frame` by a positive area, except `id`.
  public func covered(by frame: CGRect, except id: CellID) -> Set<CellID> {
    Set(
      cells.compactMap { other, geometry in
        let overlap = geometry.cell.intersection(frame)
        return other != id && !overlap.isNull && overlap.width > 0 && overlap.height > 0 ? other : nil
      })
  }

  /// Returns the nearest cell in `direction` from `id`.
  ///
  /// A candidate must lie fully past the edge of `id` and overlap it on the other axis.
  /// The nearest edge wins, then the larger overlap, then layout order. O(cells).
  public func neighbour(of id: CellID, toward direction: Direction) -> CellID? {
    guard let from = cells[id]?.cell else {
      return nil
    }
    let candidates = order.compactMap { other -> (id: CellID, distance: CGFloat, overlap: CGFloat)? in
      guard other != id, let to = cells[other]?.cell else {
        return nil
      }
      let distance: CGFloat
      let overlap: CGFloat
      switch direction {
      case .left:
        distance = from.minX - to.maxX
        overlap = min(from.maxY, to.maxY) - max(from.minY, to.minY)
      case .right:
        distance = to.minX - from.maxX
        overlap = min(from.maxY, to.maxY) - max(from.minY, to.minY)
      case .up:
        distance = from.minY - to.maxY
        overlap = min(from.maxX, to.maxX) - max(from.minX, to.minX)
      case .down:
        distance = to.minY - from.maxY
        overlap = min(from.maxX, to.maxX) - max(from.minX, to.minX)
      }
      return distance >= 0 && overlap > 0 ? (other, distance, overlap) : nil
    }
    // `min(by:)` keeps the first of equal elements, so layout order breaks the last tie.
    return candidates.min { lhs, rhs in
      lhs.distance != rhs.distance ? lhs.distance < rhs.distance : lhs.overlap > rhs.overlap
    }?.id
  }
}

/// Divides `rect` along `axis` by `ratios`, with `gap` between children.
private func divide(_ rect: CGRect, axis: Axis, ratios: [Double], gap: CGFloat) -> [CGRect] {
  let isHorizontal = axis == .horizontal
  let origin = isHorizontal ? rect.minX : rect.minY
  let available = (isHorizontal ? rect.width : rect.height) - gap * CGFloat(ratios.count - 1)
  let cumulative = ratios.dropLast().reduce(into: [0.0]) { sums, ratio in sums.append(sums.last! + ratio) }
  let edges = cumulative.map { (CGFloat($0) * available).rounded() } + [available]

  return ratios.indices.map { index in
    let start = origin + edges[index] + gap * CGFloat(index)
    let size = edges[index + 1] - edges[index]
    return isHorizontal
      ? CGRect(x: start, y: rect.minY, width: size, height: rect.height)
      : CGRect(x: rect.minX, y: start, width: rect.width, height: size)
  }
}
