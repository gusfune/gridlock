// AI-generated (Claude, Gridlock): menu and settings edits of `gridlock.toml` keys and tables.

/// A TOML basic string with `\` and `"` escaped.
public func tomlString(_ text: String) -> String {
  "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    + "\""
}

/// A TOML array of strings, for `settingTopLevelKey`.
public func tomlStringArray(_ items: [String]) -> String {
  "[\(items.map(tomlString).joined(separator: ", "))]"
}

/// Returns `text` with the `[name]` table replaced by `entries`, for the hotkeys in the settings
/// window.
///
/// The table runs from its header to the next header or the end of the file. Comments inside it go.
/// Empty `entries` removes the table. Without a table, it goes at the end of the file. Other lines
/// stay as they are.
///
/// - Parameters:
///   - text: The current file content.
///   - name: A bare table name, such as `keys`.
///   - entries: The string keys and values of the table. They are written sorted by key.
/// - Returns: The new file content.
public func replacingTable(_ text: String, name: String, entries: [String: String]) -> String {
  var lines = text.components(separatedBy: "\n")
  let header = "[\(name)]"
  let section =
    entries.isEmpty
    ? []
    : [header] + entries.sorted { $0.key < $1.key }.map { "\(tomlString($0.key)) = \(tomlString($0.value))" }
  let isHeader: (String) -> Bool = { line in
    let trimmed = line.trimmingPrefixSpaces
    return trimmed.hasPrefix(header)
      && (trimmed.dropFirst(header.count).trimmingPrefixSpaces.first.map { $0 == "#" } ?? true)
  }
  guard let start = lines.firstIndex(where: isHeader) else {
    guard !section.isEmpty else {
      return text
    }
    let base = text.isEmpty || text.hasSuffix("\n") ? text : text + "\n"
    return base + (base.isEmpty ? "" : "\n") + section.joined(separator: "\n") + "\n"
  }
  let end = lines[(start + 1)...].firstIndex { $0.trimmingPrefixSpaces.hasPrefix("[") } ?? lines.count
  // Keep one blank line before the next table, or the final newline at the end of the file.
  let tail = section.isEmpty && end < lines.count ? [] : [""]
  lines.replaceSubrange(start..<end, with: section + tail)
  return lines.joined(separator: "\n")
}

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
