// AI-generated (Claude, Gridlock settings hotkeys): the `[keys]` edit of the settings window.
// Prompt: "Hotkeys ... should be configured in the settings".

/// Returns `text` with its `[keys]` table replaced by `transform` of the current table.
///
/// The settings window calls it on the file as it is on disk now, so an edit made in an editor
/// since the last reload stays.
///
/// - Parameters:
///   - text: The current `gridlock.toml` content.
///   - transform: Gets the current `[keys]` table and returns the new one.
/// - Returns: The new file content. It parses as a valid config.
/// - Throws: `ConfigError` when `text` or the result is not a valid config, and any error of
///   `transform`.
public func editingKeys(_ text: String, _ transform: ([String: String]) throws -> [String: String]) throws
  -> String
{
  let current = try parseConfig(text)
  let next = replacingTable(text, name: "keys", entries: try transform(current.keyOverrides))
  _ = try parseConfig(next)
  return next
}
