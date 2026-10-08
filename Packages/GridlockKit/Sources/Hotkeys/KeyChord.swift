// AI-generated (Claude, Gridlock M3): key chords such as `alt+shift+left`, parsed from text.
import Carbon.HIToolbox

/// The modifier keys of a chord.
public struct Modifiers: OptionSet, Sendable, Hashable {
  public let rawValue: Int
  public init(rawValue: Int) {
    self.rawValue = rawValue
  }

  public static let option = Modifiers(rawValue: 1 << 0)
  public static let shift = Modifiers(rawValue: 1 << 1)
  public static let control = Modifiers(rawValue: 1 << 2)
  public static let command = Modifiers(rawValue: 1 << 3)

  /// The Carbon modifier mask for `RegisterEventHotKey`.
  public var carbonFlags: UInt32 {
    var flags = 0
    if contains(.option) { flags |= optionKey }
    if contains(.shift) { flags |= shiftKey }
    if contains(.control) { flags |= controlKey }
    if contains(.command) { flags |= cmdKey }
    return UInt32(flags)
  }
}

/// A virtual key code plus modifiers. Key codes are positions on an ANSI keyboard.
public struct KeyChord: Sendable, Hashable, CustomStringConvertible {
  public let keyCode: UInt32
  public let modifiers: Modifiers
  /// The source text, for log lines. It is not part of equality: `alt+x` and `option+x` are equal.
  public let description: String

  public static func == (lhs: KeyChord, rhs: KeyChord) -> Bool {
    lhs.keyCode == rhs.keyCode && lhs.modifiers == rhs.modifiers
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(keyCode)
    hasher.combine(modifiers)
  }
}

public enum KeyChordError: Error, Equatable {
  case unknownModifier(String)
  case unknownKey(String)
  case missingKey(String)
}

/// Parses `alt+shift+left`. Modifiers: `alt` (or `option`), `shift`, `ctrl`, `cmd`. Keys: letters,
/// digits, arrows, `tab`, `space`, `return`, `escape`, and the punctuation keys `- = [ ] \ ; ' , . / \``.
public func parseChord(_ text: String) throws -> KeyChord {
  let parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init)
  guard let key = parts.last, !key.isEmpty else {
    throw KeyChordError.missingKey(text)
  }
  var modifiers: Modifiers = []
  for name in parts.dropLast() {
    guard let modifier = modifierNames[name] else {
      throw KeyChordError.unknownModifier(name)
    }
    modifiers.insert(modifier)
  }
  guard let code = keyCodes[key] else {
    throw KeyChordError.unknownKey(key)
  }
  return KeyChord(keyCode: UInt32(code), modifiers: modifiers, description: text)
}

/// Writes `keyCode` and `modifiers` as chord text in the order `ctrl+alt+shift+cmd+<key>`, the
/// form of `defaultKeymap`. Returns `nil` for a key that `parseChord` does not know.
public func chordText(keyCode: UInt32, modifiers: Modifiers) -> String? {
  guard let key = keyNames[Int(keyCode)] else {
    return nil
  }
  let names: [(Modifiers, String)] = [
    (.control, "ctrl"), (.option, "alt"), (.shift, "shift"), (.command, "cmd"),
  ]
  let parts = names.filter { modifiers.contains($0.0) }.map(\.1) + [key]
  return parts.joined(separator: "+")
}

private let modifierNames: [String: Modifiers] = [
  "alt": .option, "option": .option, "opt": .option, "shift": .shift, "ctrl": .control,
  "control": .control, "cmd": .command, "command": .command,
]

private let keyCodes: [String: Int] = [
  "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
  "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
  "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
  "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
  "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
  "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
  "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
  "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
  "\\": kVK_ANSI_Backslash, ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, ",": kVK_ANSI_Comma,
  ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash, "`": kVK_ANSI_Grave,
  "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
  "tab": kVK_Tab, "space": kVK_Space, "return": kVK_Return, "escape": kVK_Escape,
]

/// `keyCodes` the other way round, for `chordText`.
private let keyNames: [Int: String] = Dictionary(uniqueKeysWithValues: keyCodes.map { ($0.value, $0.key) })
