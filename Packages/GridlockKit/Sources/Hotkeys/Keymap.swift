// AI-generated (Claude, Gridlock M3): the command grammar and the default keybindings (PLAN.md table).
import GridlockCore

/// Parses a command: `focus:<dir>`, `move:<dir>`, `swap:<dir>`, `split:<h|v>`, `expand:<h|v|zoom>`,
/// `tab:<next|prev|1..9>`. `<dir>` is `left`, `right`, `up`, or `down`. Hotkeys, the command
/// notification, and keymap overrides all use this grammar.
public func parseCommand(_ text: String) -> Event? {
  let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
  guard parts.count == 2 else {
    return nil
  }
  let directions: [String: Direction] = ["left": .left, "right": .right, "up": .up, "down": .down]
  switch (parts[0], parts[1]) {
  case ("focus", let value):
    return directions[value].map(Event.focusCell)
  case ("move", let value):
    return directions[value].map(Event.moveTab)
  case ("swap", let value):
    return directions[value].map(Event.swap)
  case ("split", "h"):
    return .split(.horizontal)
  case ("split", "v"):
    return .split(.vertical)
  case ("expand", "h"):
    return .expand(.horizontal)
  case ("expand", "v"):
    return .expand(.vertical)
  case ("expand", "zoom"):
    return .expand(.zoom)
  case ("tab", "next"):
    return .cycleTab(1)
  case ("tab", "prev"):
    return .cycleTab(-1)
  case ("tab", let value):
    return Int(value).flatMap { (1...9).contains($0) ? .jumpToTab($0 - 1) : nil }
  default:
    return nil
  }
}

/// Default chord to command, from the PLAN.md keybinding table. Float, workspaces, and reload
/// come with M4–M6.
public let defaultKeymap: [String: String] = {
  var map: [String: String] = [
    "alt+tab": "tab:next", "alt+shift+tab": "tab:prev",
    "alt+\\": "split:h", "alt+-": "split:v",
    "alt+e": "expand:h", "alt+shift+e": "expand:v", "alt+f": "expand:zoom",
  ]
  for direction in ["left", "right", "up", "down"] {
    map["alt+\(direction)"] = "focus:\(direction)"
    map["alt+shift+\(direction)"] = "swap:\(direction)"
    map["alt+ctrl+\(direction)"] = "move:\(direction)"
  }
  for index in 1...9 {
    map["alt+ctrl+\(index)"] = "tab:\(index)"
  }
  return map
}()

public enum KeymapError: Error, Equatable {
  case invalidChord(String)
  case invalidCommand(chord: String, command: String)
  /// Two chord texts, such as `alt+left` and `option+left`, name the same keys.
  case duplicateChord(String)
}

/// Merges `overrides` into `defaults` and parses the result. An override command `none` removes
/// the binding, for chords that collide with other apps.
public func parseKeymap(_ defaults: [String: String], overrides: [String: String] = [:]) throws
  -> [KeyChord: Event]
{
  let merged = defaults.merging(overrides) { _, override in override }
  var keymap: [KeyChord: Event] = [:]
  for (text, command) in merged.sorted(by: { $0.key < $1.key }) where command != "none" {
    guard let chord = try? parseChord(text) else {
      throw KeymapError.invalidChord(text)
    }
    guard let event = parseCommand(command) else {
      throw KeymapError.invalidCommand(chord: text, command: command)
    }
    guard keymap[chord] == nil else {
      throw KeymapError.duplicateChord(text)
    }
    keymap[chord] = event
  }
  return keymap
}
