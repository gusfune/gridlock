// AI-generated (Claude, Gridlock M1 Core): the fixed layout tree.

/// The direction along which a split places its children.
public enum Axis: Sendable, Hashable {
  /// Children sit left to right. DSL `h(...)`.
  case horizontal
  /// Children sit top to bottom. DSL `v(...)`.
  case vertical
}

/// The stable identifier of a cell inside one workspace layout.
public typealias CellID = String

/// A fixed layout tree. The shape changes only on an explicit user action, such as a split.
public indirect enum Layout: Sendable, Hashable {
  case cell(id: CellID, name: String)
  /// `ratios` has one value per child. Each value is greater than 0, and the sum is 1.
  case split(axis: Axis, ratios: [Double], children: [Layout])

  /// The cell IDs in depth-first order: left to right, top to bottom.
  public var cellIDs: [CellID] {
    switch self {
    case .cell(let id, _):
      return [id]
    case .split(_, _, let children):
      return children.flatMap(\.cellIDs)
    }
  }

  /// The tree as layout DSL with every ratio written out. `parseLayout` reads it back to the same
  /// tree, because each cell ID is equal to its name. `state.json` stores layouts in this form.
  public var dsl: String {
    switch self {
    case .cell(_, let name):
      return "cell:\(name)"
    case .split(let axis, let ratios, let children):
      let parts = ratios.dropLast().map { "\($0)" } + children.map(\.dsl)
      return "\(axis == .horizontal ? "h" : "v")(\(parts.joined(separator: ", ")))"
    }
  }

  /// Returns the tree with the cell `id` replaced by `node`.
  func replacingCell(_ id: CellID, with node: Layout) -> Layout {
    switch self {
    case .cell(let cellID, _):
      return cellID == id ? node : self
    case .split(let axis, let ratios, let children):
      return .split(axis: axis, ratios: ratios, children: children.map { $0.replacingCell(id, with: node) })
    }
  }

  /// Returns the tree without the cell `id`. The siblings of the cell share its ratio in proportion,
  /// and a split left with one child becomes that child. Returns `nil` when the tree is that cell.
  func removingCell(_ id: CellID) -> Layout? {
    switch self {
    case .cell(let cellID, _):
      return cellID == id ? nil : self
    case .split(let axis, let ratios, let children):
      let kept = zip(ratios, children).compactMap { ratio, child in
        child.removingCell(id).map { (ratio, $0) }
      }
      guard kept.count > 1 else {
        return kept.first?.1
      }
      let total = kept.reduce(0) { $0 + $1.0 }
      return .split(axis: axis, ratios: kept.map { $0.0 / total }, children: kept.map(\.1))
    }
  }

  /// Returns the tree with new ratios on the deepest `axis` split that holds the cell `id`. `adjust`
  /// gets the ratios of that split and the index of the child that holds the cell. Returns `nil` when
  /// no `axis` split holds the cell.
  func adjustingRatios(around id: CellID, axis: Axis, _ adjust: ([Double], Int) -> [Double]) -> Layout? {
    guard case .split(let ownAxis, let ratios, var children) = self,
      let index = children.firstIndex(where: { $0.cellIDs.contains(id) })
    else {
      return nil
    }
    if let inner = children[index].adjustingRatios(around: id, axis: axis, adjust) {
      children[index] = inner
      return .split(axis: ownAxis, ratios: ratios, children: children)
    }
    guard ownAxis == axis else {
      return nil
    }
    return .split(axis: ownAxis, ratios: adjust(ratios, index), children: children)
  }

  /// Returns the tree with new ratios on the split whose adjacent children hold `before` and `after`.
  /// `adjust` gets its ratios and the index of the child with `before`. Returns `nil` when no split
  /// has the two cells in adjacent children.
  func adjustingRatios(
    between before: CellID, and after: CellID, _ adjust: ([Double], Int) -> [Double]
  ) -> Layout? {
    guard case .split(let axis, let ratios, var children) = self,
      let index = children.firstIndex(where: { $0.cellIDs.contains(before) })
    else {
      return nil
    }
    if children[index].cellIDs.contains(after) {
      return children[index].adjustingRatios(between: before, and: after, adjust).map {
        children[index] = $0
        return .split(axis: axis, ratios: ratios, children: children)
      }
    }
    guard index + 1 < children.count, children[index + 1].cellIDs.contains(after) else {
      return nil
    }
    return .split(axis: axis, ratios: adjust(ratios, index), children: children)
  }

  /// Returns the name of the cell `id`, or `nil` when the tree has no such cell.
  public func name(of id: CellID) -> String? {
    switch self {
    case .cell(let cellID, let name):
      return cellID == id ? name : nil
    case .split(_, _, let children):
      return children.lazy.compactMap { $0.name(of: id) }.first
    }
  }
}
