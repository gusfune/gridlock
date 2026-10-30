import Foundation
import Testing

@testable import GridlockHotkeys

/// Keeps the Raycast extension in `raycast/src` in step with the command grammar. The extension
/// sends plain command text, so a renamed command fails here before it fails silently in Raycast.
@Suite("Raycast commands")
struct RaycastCommandTests {
  /// `raycast/src`, found from this file: `Packages/GridlockKit/Tests/HotkeysTests/<file>`.
  private static let sourceDirectory = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "raycast/src")

  /// The command text of each `grid-*.ts` file. An argument command such as
  /// `` runGridCommand(`tab:${target.trim()}`) `` gets the sample target `3`.
  private static func extensionCommands() throws -> [String: String] {
    let files = try FileManager.default.contentsOfDirectory(atPath: sourceDirectory.path())
      .filter { $0.hasPrefix("grid-") && $0.hasSuffix(".ts") }
    let pattern = /runGridCommand\(["`]([a-z]+:)(\$\{[^}]*\}|[a-z0-9]+)["`]\)/
    return try files.reduce(into: [:]) { commands, file in
      let source = try String(contentsOf: sourceDirectory.appending(path: file), encoding: .utf8)
      let match = try #require(source.firstMatch(of: pattern), "\(file) has no runGridCommand call")
      let target = match.2.hasPrefix("${") ? "3" : String(match.2)
      commands[file] = "\(match.1)\(target)"
    }
  }

  @Test("every Raycast command parses")
  func parses() throws {
    let commands = try Self.extensionCommands()
    #expect(commands.count == 28)
    for (file, command) in commands {
      #expect(parseCommand(command) != nil, "\(file) sends \(command)")
    }
  }

  @Test("every default hotkey command has a Raycast command")
  func coversKeymap() throws {
    let sent = Set(try Self.extensionCommands().values)
    // `tab:1` to `tab:9` and the workspace chords share one argument command each.
    let numbered = /^(tab|workspace|send):[1-9]$/
    for command in Set(defaultKeymap.values) {
      let expected = command.wholeMatch(of: numbered).map { "\($0.1):3" } ?? command
      #expect(sent.contains(expected), "no Raycast command for \(command)")
    }
  }
}
