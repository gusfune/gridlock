import Carbon.HIToolbox
import GridlockCore
import Testing

@testable import GridlockHotkeys

@Suite("Hotkeys")
struct KeymapTests {
  @Test("parses modifiers in any order and case, with alias names")
  func chords() throws {
    let chord = try parseChord("Shift+ALT+left")
    #expect(chord.keyCode == UInt32(kVK_LeftArrow))
    #expect(chord.modifiers == [.option, .shift])
    #expect(chord.modifiers.carbonFlags == UInt32(optionKey | shiftKey))
    #expect(try parseChord("option+\\").keyCode == UInt32(kVK_ANSI_Backslash))
    #expect(try parseChord("alt+-").keyCode == UInt32(kVK_ANSI_Minus))
    #expect(try parseChord("ctrl+cmd+9").modifiers == [.control, .command])
  }

  @Test("rejects unknown modifiers and keys, and a chord without a key")
  func badChords() {
    #expect(throws: KeyChordError.unknownModifier("hyper")) { try parseChord("hyper+a") }
    #expect(throws: KeyChordError.unknownKey("f13")) { try parseChord("alt+f13") }
    #expect(throws: KeyChordError.missingKey("alt+")) { try parseChord("alt+") }
  }

  @Test("the default keymap covers the PLAN.md table with no clashes")
  func defaults() throws {
    let keymap = try parseKeymap(defaultKeymap)
    #expect(keymap.count == defaultKeymap.count)
    #expect(keymap[try parseChord("alt+right")] == .focusCell(.right))
    #expect(keymap[try parseChord("alt+shift+up")] == .swap(.up))
    #expect(keymap[try parseChord("alt+ctrl+down")] == .moveTab(.down))
    #expect(keymap[try parseChord("alt+shift+tab")] == .cycleTab(-1))
    #expect(keymap[try parseChord("alt+ctrl+3")] == .jumpToTab(2))
    #expect(keymap[try parseChord("alt+\\")] == .split(.horizontal))
    #expect(keymap[try parseChord("alt+f")] == .expand(.zoom))
  }

  @Test("an override replaces a binding, and `none` removes it")
  func overrides() throws {
    let keymap = try parseKeymap(
      defaultKeymap, overrides: ["alt+tab": "none", "alt+e": "swap:left", "ctrl+cmd+z": "expand:zoom"])
    #expect(keymap[try parseChord("alt+tab")] == nil)
    #expect(keymap[try parseChord("alt+e")] == .swap(.left))
    #expect(keymap[try parseChord("cmd+ctrl+z")] == .expand(.zoom))
  }

  @Test("reports a bad override and two names for the same chord")
  func badOverrides() {
    #expect(throws: KeymapError.invalidCommand(chord: "alt+t", command: "float")) {
      try parseKeymap([:], overrides: ["alt+t": "float"])
    }
    #expect(throws: KeymapError.invalidChord("alt+nope")) {
      try parseKeymap([:], overrides: ["alt+nope": "tab:next"])
    }
    #expect(throws: KeymapError.duplicateChord("option+left")) {
      try parseKeymap(["alt+left": "focus:left", "option+left": "focus:right"])
    }
  }

  @Test("the command grammar covers every command and rejects the rest")
  func commands() {
    #expect(parseCommand("move:left") == .moveTab(.left))
    #expect(parseCommand("expand:v") == .expand(.vertical))
    #expect(parseCommand("tab:next") == .cycleTab(1))
    #expect(parseCommand("tab:9") == .jumpToTab(8))
    #expect(parseCommand("tab:0") == nil)
    #expect(parseCommand("focus:sideways") == nil)
    #expect(parseCommand("dump") == nil)
  }
}
