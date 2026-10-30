// AI-generated (Claude, Gridlock): the key hints that the headers show while modifier keys are held.
import GridlockCore

/// The chords that reach tabs: the tab chords of the focused cell and the focus arrows toward its
/// neighbour cells, as glyph text such as `⌃⌥2` and `⌃⌥⇧→`.
public struct KeyHints: Sendable, Equatable {
  /// Tab index (0-based) to the chord that selects that tab in the focused cell.
  public let tabs: [Int: String]
  /// Direction to the chord that focuses the neighbour cell there.
  public let focus: [Direction: String]

  public static let none = KeyHints(tabs: [:], focus: [:])

  public var isEmpty: Bool {
    tabs.isEmpty && focus.isEmpty
  }
}

/// The hints while `held` is down. They show once `held` holds every modifier of a tab or focus
/// chord in `keymap`, so with `ctrl+shift+1` Control alone shows nothing and Control-Shift shows
/// all hints. With several chords for one command, the first chord text in sort order wins.
public func keyHints(_ keymap: [KeyChord: Command], held: Modifiers) -> KeyHints {
  var tabs: [Int: KeyChord] = [:]
  var focus: [Direction: KeyChord] = [:]
  for (chord, command) in keymap.sorted(by: { $0.key.description < $1.key.description }) {
    switch command {
    case .event(.jumpToTab(let index)) where tabs[index] == nil:
      tabs[index] = chord
    case .event(.focusCell(let direction)) where focus[direction] == nil:
      focus[direction] = chord
    default:
      continue
    }
  }
  let chords = Array(tabs.values) + Array(focus.values)
  guard !held.isEmpty, chords.contains(where: { held.isSuperset(of: $0.modifiers) }) else {
    return .none
  }
  return KeyHints(tabs: tabs.compactMapValues(chordGlyphs), focus: focus.compactMapValues(chordGlyphs))
}

/// The macOS glyphs of `modifiers` in menu order, such as `⌃⌥⇧⌘`.
public func modifierGlyphs(_ modifiers: Modifiers) -> String {
  let glyphs: [(Modifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
  return glyphs.filter { modifiers.contains($0.0) }.map(\.1).joined()
}

/// `chord` as menu glyphs, such as `⌃⌥⇧→`. Returns `nil` for a key that `parseChord` does not know.
public func chordGlyphs(_ chord: KeyChord) -> String? {
  guard let key = chordText(keyCode: chord.keyCode, modifiers: []) else {
    return nil
  }
  let keys = [
    "left": "←", "right": "→", "up": "↑", "down": "↓", "tab": "⇥", "space": "␣", "return": "↩",
    "escape": "⎋",
  ]
  return modifierGlyphs(chord.modifiers) + (keys[key] ?? key.uppercased())
}
