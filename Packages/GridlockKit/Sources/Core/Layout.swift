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
