// AI-generated (Claude, Gridlock): menu edits of top-level `gridlock.toml` keys.

/// Returns `text` with the top-level `key` set to `value`, for menu settings such as the gap.
///
/// Only lines before the first table header are top level. An existing `key = ...` line there is
/// replaced, so its trailing comment goes too. Without one, the line goes at the start of the file.
/// Other lines, comments included, stay as they are.
///
/// - Parameters:
///   - text: The current file content.
///   - key: A bare TOML key, such as `gap`.
///   - value: The value as TOML, such as `4` or `false`.
/// - Returns: The new file content.
/// A TOML array of strings, for `settingTopLevelKey`.
public func tomlStringArray(_ items: [String]) -> String {
  let quoted = items.map {
    "\"" + $0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
      + "\""
  }
  return "[\(quoted.joined(separator: ", "))]"
}

public func settingTopLevelKey(_ text: String, key: String, value: String) -> String {
  var lines = text.components(separatedBy: "\n")
  let line = "\(key) = \(value)"
  let topLevel = lines.firstIndex { $0.trimmingPrefixSpaces.hasPrefix("[") } ?? lines.count
  let existing = lines[..<topLevel].firstIndex { candidate in
    let trimmed = candidate.trimmingPrefixSpaces
    guard trimmed.hasPrefix(key) else {
      return false
    }
    return trimmed.dropFirst(key.count).trimmingPrefixSpaces.hasPrefix("=")
  }
  if let existing {
    lines[existing] = line
  } else {
    lines.insert(line, at: 0)
  }
  return lines.joined(separator: "\n")
}

extension StringProtocol {
  fileprivate var trimmingPrefixSpaces: SubSequence {
    self[(firstIndex { $0 != " " && $0 != "\t" } ?? endIndex)...]
  }
}
