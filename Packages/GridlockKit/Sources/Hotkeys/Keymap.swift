// AI-generated (Claude, Gridlock M3): the command grammar and the default keybindings (PLAN.md table).
import GridlockCore

/// What a hotkey or a command text does.
public enum Command: Sendable, Hashable {
  /// A Core event for the engine.
  case event(Event)
  /// Reads `gridlock.toml` again. The app handles it.
  case reload
}

/// Parses a command: `focus:<dir>`, `move:<dir>`, `swap:<dir>`, `split:<h|v>`, `expand:<h|v|zoom>`,
/// `tab:<next|prev|1..9>`, `workspace:<name>`, `send:<name>`, `display:<next|prev>`, `float:toggle`,
/// `config:reload`. `<dir>` is `left`, `right`, `up`, or `down`. Hotkeys, the command
/// notification, and keymap overrides all use this grammar.
public func parseCommand(_ text: String) -> Command? {
  if text == "config:reload" {
    return .reload
  }
  return parseEvent(text).map(Command.event)
}

private func parseEvent(_ text: String) -> Event? {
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
  case ("workspace", let name):
    return .activateWorkspace(name)
  case ("send", let name):
    return .moveToWorkspace(name)
  case ("display", "next"):
    return .moveToDisplay(1)
  case ("display", "prev"):
    return .moveToDisplay(-1)
  case ("float", "toggle"):
    return .toggleFloat
  case ("tabs", "toggle"):
    return .toggleTabs
  case ("cell", "remove"):
    return .removeCell
  default:
    return nil
  }
}

/// Default chord to command. For now it follows Magnet (`ctrl+alt` prefix): the Magnet halves
/// move the active tab to the neighbour cell, and Magnet maximize zooms. Actions with no Magnet
/// equivalent use free `ctrl+alt` chords. `ctrl+alt+cmd+left/right` follows Magnet next/previous
/// display. Workspace chords add `cmd` (show) or `shift` (send) to the tab chords. Float toggle and
/// reload use chords that Magnet leaves free.
public let defaultKeymap: [String: String] = {
  var map: [String: String] = [
    "ctrl+alt+return": "expand:zoom", "ctrl+alt+h": "expand:h", "ctrl+alt+v": "expand:v",
    "ctrl+alt+tab": "tab:next", "ctrl+alt+shift+tab": "tab:prev",
    "ctrl+alt+\\": "split:h", "ctrl+alt+-": "split:v",
  ]
  for direction in ["left", "right", "up", "down"] {
    map["ctrl+alt+\(direction)"] = "move:\(direction)"
    map["ctrl+alt+shift+\(direction)"] = "focus:\(direction)"
    map["ctrl+alt+shift+cmd+\(direction)"] = "swap:\(direction)"
  }
  for index in 1...9 {
    map["ctrl+alt+\(index)"] = "tab:\(index)"
    map["ctrl+alt+cmd+\(index)"] = "workspace:\(index)"
    map["ctrl+alt+shift+\(index)"] = "send:\(index)"
  }
  map["ctrl+alt+cmd+left"] = "display:prev"
  map["ctrl+alt+cmd+right"] = "display:next"
  map["ctrl+alt+space"] = "float:toggle"
  map["ctrl+alt+shift+r"] = "config:reload"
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
  -> [KeyChord: Command]
{
  let merged = defaults.merging(overrides) { _, override in override }
  var keymap: [KeyChord: Command] = [:]
  for (text, command) in merged.sorted(by: { $0.key < $1.key }) where command != "none" {
    guard let chord = try? parseChord(text) else {
      throw KeymapError.invalidChord(text)
    }
    guard let parsed = parseCommand(command) else {
      throw KeymapError.invalidCommand(chord: text, command: command)
    }
    guard keymap[chord] == nil else {
      throw KeymapError.duplicateChord(text)
    }
    keymap[chord] = parsed
  }
  return keymap
}
