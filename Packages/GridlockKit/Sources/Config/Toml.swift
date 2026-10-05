// AI-generated (Claude, Gridlock M6): a parser for the TOML subset that `gridlock.toml` uses.
//
// `LebJe/TOMLKit` was the planned dependency. Its last release is from January 2024, so it fails the
// library hygiene rule (updated in the last 6 months). The config needs only a small subset.

/// A TOML value.
public enum TomlValue: Sendable, Equatable {
  case string(String)
  case integer(Int)
  case float(Double)
  case bool(Bool)
  case array([TomlValue])
  case table([String: TomlValue])
}

/// A TOML syntax error with its 1-based line.
public struct TomlError: Error, Equatable, CustomStringConvertible {
  public let line: Int
  public let message: String

  public var description: String { "line \(line): \(message)" }
}

/// Parses TOML text into its root table.
///
/// Supported: `#` comments, `key = value` with bare or quoted keys, `[table]`, `[[array-of-tables]]`,
/// basic and literal strings, integers, floats, booleans, and arrays (also across lines).
/// Not supported (a `TomlError`): dotted keys, inline tables, multi-line strings, and dates.
///
/// - Parameter text: The file content.
/// - Returns: The root table.
/// - Throws: `TomlError` at the first problem, or for a key that is set twice.
public func parseToml(_ text: String) throws(TomlError) -> [String: TomlValue] {
  var parser = TomlParser(characters: Array(text))
  return try parser.parse()
}

private struct TomlParser {
  /// Where `key = value` lines go.
  enum Target {
    case root
    case table(String)
    case arrayTable(String)
  }

  let characters: [Character]
  var index = 0
  var line = 1
  var root: [String: TomlValue] = [:]
  var target = Target.root

  var isAtEnd: Bool { index >= characters.count }
  var current: Character? { isAtEnd ? nil : characters[index] }

  mutating func parse() throws(TomlError) -> [String: TomlValue] {
    while true {
      skipBlankLines()
      guard let character = current else {
        return root
      }
      if character == "[" {
        try parseHeader()
      } else {
        let key = try parseKey()
        skipSpaces()
        guard consume("=") else {
          throw failure("expected \"=\" after key \"\(key)\"")
        }
        let value = try parseValue()
        try set(key, value)
      }
      try expectLineEnd()
    }
  }

  /// `[name]` or `[[name]]`.
  mutating func parseHeader() throws(TomlError) {
    index += 1
    let isArray = consume("[")
    skipSpaces()
    let name = try parseKey()
    skipSpaces()
    guard consume("]"), !isArray || consume("]") else {
      throw failure("expected \"\(isArray ? "]]" : "]")\" after table name \"\(name)\"")
    }
    switch (root[name], isArray) {
    case (nil, false):
      root[name] = .table([:])
      target = .table(name)
    case (nil, true):
      root[name] = .array([.table([:])])
      target = .arrayTable(name)
    case (.array(let items)?, true) where items.allSatisfy(\.isTable):
      root[name] = .array(items + [.table([:])])
      target = .arrayTable(name)
    default:
      throw failure("table \"\(name)\" is defined twice")
    }
  }

  mutating func set(_ key: String, _ value: TomlValue) throws(TomlError) {
    let duplicate = failure("key \"\(key)\" is set twice")
    func insert(_ table: inout [String: TomlValue]) throws(TomlError) {
      guard table[key] == nil else {
        throw duplicate
      }
      table[key] = value
    }
    switch target {
    case .root:
      var table = root
      try insert(&table)
      root = table
    case .table(let name):
      guard case .table(var table)? = root[name] else {
        return
      }
      try insert(&table)
      root[name] = .table(table)
    case .arrayTable(let name):
      guard case .array(var items)? = root[name], case .table(var table)? = items.last else {
        return
      }
      try insert(&table)
      items[items.count - 1] = .table(table)
      root[name] = .array(items)
    }
  }

  mutating func parseKey() throws(TomlError) -> String {
    if current == "\"" || current == "'" {
      return try parseString()
    }
    let key = read { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    guard !key.isEmpty else {
      throw failure("expected a key")
    }
    if current == "." {
      throw failure("dotted keys are not supported")
    }
    return key
  }

  mutating func parseValue() throws(TomlError) -> TomlValue {
    skipSpaces()
    switch current {
    case "\""?, "'"?:
      return .string(try parseString())
    case "["?:
      return try parseArray()
    case "{"?:
      throw failure("inline tables are not supported")
    default:
      let text = read { !$0.isWhitespace && $0 != "," && $0 != "]" && $0 != "#" }
      if text == "true" || text == "false" {
        return .bool(text == "true")
      }
      let digits = String(text.filter { $0 != "_" })
      if let integer = Int(digits) {
        return .integer(integer)
      }
      if let float = Double(digits), digits.contains(where: { $0.isNumber }) {
        return .float(float)
      }
      throw failure(text.isEmpty ? "expected a value" : "invalid value \"\(text)\"")
    }
  }

  mutating func parseArray() throws(TomlError) -> TomlValue {
    index += 1
    var items: [TomlValue] = []
    while true {
      skipBlankLines()
      if consume("]") {
        return .array(items)
      }
      items.append(try parseValue())
      skipBlankLines()
      if consume("]") {
        return .array(items)
      }
      guard consume(",") else {
        throw failure("expected \",\" or \"]\" in array")
      }
    }
  }

  /// A basic string (`"..."` with escapes) or a literal string (`'...'`), on one line.
  mutating func parseString() throws(TomlError) -> String {
    let quote = characters[index]
    index += 1
    var result = ""
    while let character = current, character != quote {
      guard !character.isNewline else {
        break
      }
      index += 1
      guard quote == "\"", character == "\\" else {
        result.append(character)
        continue
      }
      let escapes: [Character: Character] = ["\"": "\"", "\\": "\\", "n": "\n", "t": "\t", "r": "\r"]
      guard let escaped = current.flatMap({ escapes[$0] }) else {
        throw failure("unsupported escape in string")
      }
      result.append(escaped)
      index += 1
    }
    guard consume(String(quote)) else {
      throw failure("unterminated string")
    }
    return result
  }

  /// After a value or header: spaces, an optional comment, then a line break or the end.
  mutating func expectLineEnd() throws(TomlError) {
    skipSpaces()
    if current == "#" {
      _ = read { !$0.isNewline }
    }
    guard isAtEnd || current?.isNewline == true else {
      throw failure("unexpected text after value")
    }
  }

  /// Skips spaces, comments, and line breaks.
  mutating func skipBlankLines() {
    while let character = current {
      if character.isNewline {
        line += 1
        index += 1
      } else if character == "#" {
        _ = read { !$0.isNewline }
      } else if character.isWhitespace {
        index += 1
      } else {
        return
      }
    }
  }

  mutating func skipSpaces() {
    _ = read { $0 == " " || $0 == "\t" }
  }

  mutating func read(while predicate: (Character) -> Bool) -> String {
    let start = index
    while let character = current, predicate(character) {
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

  func failure(_ message: String) -> TomlError {
    TomlError(line: line, message: message)
  }
}

extension TomlValue {
  fileprivate var isTable: Bool {
    if case .table = self {
      return true
    }
    return false
  }
}
