import GridlockCore
import Testing

@testable import GridlockHotkeys

@Suite("Key hints")
struct KeyHintsTests {
  @Test("all modifiers of a tab or focus chord show the tab chords and the focus arrows")
  func defaults() throws {
    let keymap = try parseKeymap(defaultKeymap)
    let expected = KeyHints(
      tabs: Dictionary(uniqueKeysWithValues: (0..<9).map { ($0, "⌃⌥\($0 + 1)") }),
      focus: [.left: "⌃⌥⇧←", .right: "⌃⌥⇧→", .up: "⌃⌥⇧↑", .down: "⌃⌥⇧↓"])
    #expect(keyHints(keymap, held: [.control, .option]) == expected)
    #expect(keyHints(keymap, held: [.control, .option, .shift]) == expected)
    #expect(keyHints(keymap, held: [.control, .option, .shift, .command]) == expected)
  }

  @Test("no modifiers, or only part of every chord's modifiers, show nothing")
  func partial() throws {
    let keymap = try parseKeymap(defaultKeymap)
    #expect(keyHints(keymap, held: []).isEmpty)
    #expect(keyHints(keymap, held: [.control]).isEmpty)
    #expect(keyHints(keymap, held: [.command]).isEmpty)
    #expect(keyHints(keymap, held: [.control, .shift]).isEmpty)
  }

  @Test("with ctrl+shift tab chords, Control-Shift shows hints and Control alone does not")
  func ctrlShift() throws {
    let keymap = try parseKeymap(
      defaultKeymap, overrides: ["ctrl+alt+1": "none", "ctrl+shift+1": "tab:1"])
    #expect(keyHints(keymap, held: [.control]).isEmpty)
    #expect(keyHints(keymap, held: [.control, .shift]).tabs[0] == "⌃⇧1")
  }

  @Test("the first chord in sort order wins for one command")
  func firstChord() throws {
    let keymap = try parseKeymap(["ctrl+2": "tab:1", "alt+1": "tab:1"])
    #expect(keyHints(keymap, held: [.option]).tabs == [0: "⌥1"])
  }

  @Test("glyphs use menu order and key symbols")
  func glyphs() throws {
    #expect(modifierGlyphs([.command, .shift, .control, .option]) == "⌃⌥⇧⌘")
    #expect(chordGlyphs(try parseChord("cmd+ctrl+left")) == "⌃⌘←")
    #expect(chordGlyphs(try parseChord("alt+h")) == "⌥H")
  }
}
