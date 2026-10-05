// AI-generated (Claude, Gridlock M1 Core): parser for the compact layout DSL.

/// A layout DSL error with the character offset where parsing stopped.
public struct LayoutParseError: Error, Equatable, CustomStringConvertible {
  public let message: String
  public let offset: Int

  public var description: String { "\(message) (at character \(offset))" }
}

/// Parses a layout such as `h(0.6, cell:code, v(0.5, cell:web, cell:chat))`.
///
/// Grammar: `node := "cell:" name | ("h" | "v") "(" ratio* node ("," node)+ ")"`.
/// A split with N children takes no ratios (equal sizes) or N-1 ratios. The last child gets the
/// remainder. Cell names use letters, digits, `-`, and `_`, and must be unique.
///
/// - Parameter source: The DSL text.
/// - Returns: The layout tree. Each cell ID is equal to its name.
/// - Throws: `LayoutParseError` with the offset of the first problem.
public func parseLayout(_ source: String) throws(LayoutParseError) -> Layout {
  var parser = LayoutParser(characters: Array(source))
  let layout = try parser.parseNode()
  parser.skipSpaces()
  guard parser.isAtEnd else {
    throw parser.failure("unexpected text after the layout")
  }
  return layout
}

private struct LayoutParser {
  let characters: [Character]
  var index = 0
  var seenCells: Set<CellID> = []

  var isAtEnd: Bool { index >= characters.count }

  mutating func parseNode() throws(LayoutParseError) -> Layout {
    skipSpaces()
    let start = index
    if consume("cell:") {
      let name = read { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
      guard !name.isEmpty else {
        throw failure("expected a cell name after \"cell:\"")
      }
      guard seenCells.insert(name).inserted else {
        throw LayoutParseError(message: "duplicate cell \"\(name)\"", offset: start)
      }
      return .cell(id: name, name: name)
    }

    let axis: Axis
    if consume("h") {
      axis = .horizontal
    } else if consume("v") {
      axis = .vertical
    } else {
      throw failure("expected \"cell:<name>\", \"h(\", or \"v(\"")
    }
    skipSpaces()
    guard consume("(") else {
      throw failure("expected \"(\"")
    }

    var ratios: [Double] = []
    var children: [Layout] = []
    repeat {
      skipSpaces()
      if children.isEmpty, let ratio = try readRatio() {
        ratios.append(ratio)
      } else {
        children.append(try parseNode())
      }
      skipSpaces()
    } while consume(",")
    guard consume(")") else {
      throw failure("expected \",\" or \")\"")
    }

    guard children.count >= 2 else {
      throw LayoutParseError(message: "a split needs at least 2 children", offset: start)
    }
    return .split(
      axis: axis, ratios: try resolveRatios(ratios, count: children.count, at: start), children: children)
  }

  /// Turns the written ratios into one ratio per child.
  func resolveRatios(_ ratios: [Double], count: Int, at offset: Int) throws(LayoutParseError) -> [Double] {
    if ratios.isEmpty {
      return Array(repeating: 1 / Double(count), count: count)
    }
    guard ratios.count == count - 1 else {
      throw LayoutParseError(
        message: "a split with \(count) children takes \(count - 1) ratios or none, not \(ratios.count)",
        offset: offset)
    }
    let sum = ratios.reduce(0, +)
    guard ratios.allSatisfy({ $0 > 0 }), sum < 1 else {
      throw LayoutParseError(message: "ratios must be greater than 0 with a sum less than 1", offset: offset)
    }
    return ratios + [1 - sum]
  }

  /// Reads a number such as `0.6`. Returns `nil` when the next token is not a number.
  mutating func readRatio() throws(LayoutParseError) -> Double? {
    let start = index
    let text = read { $0.isNumber || $0 == "." }
    if text.isEmpty {
      return nil
    }
    guard let value = Double(text) else {
      throw LayoutParseError(message: "invalid number \"\(text)\"", offset: start)
    }
    return value
  }

  mutating func read(while predicate: (Character) -> Bool) -> String {
    let start = index
    while !isAtEnd, predicate(characters[index]) {
      index += 1
    }
    return String(characters[start..<index])
  }

  mutating func consume(_ token: String) -> Bool {
    let token = Array(token)
    guard characters.count - index >= token.count, Array(characters[index..<index + token.count]) == token
    else {
      return false
    }
    index += token.count
    return true
  }

  mutating func skipSpaces() {
    _ = read { $0.isWhitespace }
  }

  func failure(_ message: String) -> LayoutParseError {
    LayoutParseError(message: message, offset: index)
  }
}
