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

  @Test("the default keymap follows Magnet and has no clashes")
  func defaults() throws {
    let keymap = try parseKeymap(defaultKeymap)
    #expect(keymap.count == defaultKeymap.count)
    #expect(keymap[try parseChord("ctrl+alt+left")] == .event(.moveTab(.left)))
    #expect(keymap[try parseChord("ctrl+alt+return")] == .event(.expand(.zoom)))
    #expect(keymap[try parseChord("ctrl+alt+shift+right")] == .event(.focusCell(.right)))
    #expect(keymap[try parseChord("ctrl+alt+shift+cmd+up")] == .event(.swap(.up)))
    #expect(keymap[try parseChord("ctrl+alt+shift+tab")] == .event(.cycleTab(-1)))
    #expect(keymap[try parseChord("ctrl+alt+3")] == .event(.jumpToTab(2)))
    #expect(keymap[try parseChord("ctrl+alt+\\")] == .event(.split(.horizontal)))
    #expect(keymap[try parseChord("ctrl+alt+v")] == .event(.expand(.vertical)))
    #expect(keymap[try parseChord("ctrl+alt+cmd+2")] == .event(.activateWorkspace("2")))
    #expect(keymap[try parseChord("ctrl+alt+shift+2")] == .event(.moveToWorkspace("2")))
    #expect(keymap[try parseChord("ctrl+alt+cmd+right")] == .event(.moveToDisplay(1)))
    #expect(keymap[try parseChord("ctrl+alt+cmd+left")] == .event(.moveToDisplay(-1)))
    #expect(keymap[try parseChord("ctrl+alt+space")] == .event(.toggleFloat))
    #expect(keymap[try parseChord("ctrl+alt+shift+r")] == .reload)
  }

  @Test("the default keymap leaves Magnet chords with no Gridlock equivalent free")
  func magnetGaps() throws {
    let keymap = try parseKeymap(defaultKeymap)
    // Quarters, thirds, two-thirds, center, and restore.
    for text in [
      "ctrl+alt+u", "ctrl+alt+d", "ctrl+alt+e",
      "ctrl+alt+c", "ctrl+alt+f",
    ] {
      #expect(keymap[try parseChord(text)] == nil, "\(text)")
    }
  }

  @Test("an override replaces a binding, and `none` removes it")
  func overrides() throws {
    let keymap = try parseKeymap(
      defaultKeymap, overrides: ["ctrl+alt+tab": "none", "alt+e": "swap:left", "ctrl+cmd+z": "expand:zoom"])
    #expect(keymap[try parseChord("ctrl+alt+tab")] == nil)
    #expect(keymap[try parseChord("alt+e")] == .event(.swap(.left)))
    #expect(keymap[try parseChord("cmd+ctrl+z")] == .event(.expand(.zoom)))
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
    #expect(parseCommand("move:left") == .event(.moveTab(.left)))
    #expect(parseCommand("expand:v") == .event(.expand(.vertical)))
    #expect(parseCommand("tab:next") == .event(.cycleTab(1)))
    #expect(parseCommand("tab:9") == .event(.jumpToTab(8)))
    #expect(parseCommand("tab:0") == nil)
    #expect(parseCommand("focus:sideways") == nil)
    #expect(parseCommand("dump") == nil)
    #expect(parseCommand("float:toggle") == .event(.toggleFloat))
    #expect(parseCommand("tabs:toggle") == .event(.toggleTabs))
    #expect(parseCommand("cell:remove") == .event(.removeCell))
    #expect(parseCommand("config:reload") == .reload)
    #expect(parseCommand("config:other") == nil)
  }
}
