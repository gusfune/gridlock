// AI-generated (Claude, Gridlock M6): `gridlock.toml` loading and hot reload (PLAN.md "Config").
import Foundation
import GridlockConfig

/// Why `ConfigLoader.editKeys` wrote nothing.
enum KeysEditError: Error, CustomStringConvertible {
  /// The file on disk is not a valid config. The message names the problem.
  case invalidConfig(String)
  /// The file changed while Gridlock edited it.
  case changedOnDisk

  var description: String {
    switch self {
    case .invalidConfig(let message):
      "gridlock.toml is invalid, so Gridlock did not change it: \(message)"
    case .changedOnDisk:
      "gridlock.toml changed while Gridlock saved the hotkey. Try again."
    }
  }
}

/// The modification date of the file at `url`, or `nil` when it does not exist.
func modificationDate(of url: URL) -> Date? {
  (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
}

/// Loads `~/.config/gridlock/gridlock.toml` and watches it for changes.
///
/// The loader polls the file once per second and compares its content. A poll costs one `stat` and,
/// only after the modification date changes, one read. FSEvents would react faster, but editors that
/// save with an atomic rename replace the watched file, so a poll is simpler and robust.
/// An invalid file keeps the last valid config (PLAN.md "Reload precedence").
@MainActor
final class ConfigLoader {
  /// The result of the last load.
  enum Status: Equatable {
    /// No file: the built-in defaults apply.
    case defaults
    case loaded
    /// The file is invalid. The last valid config stays in use.
    case invalid(String)
  }

  static let url = FileManager.default.homeDirectoryForCurrentUser.appending(
    path: ".config/gridlock/gridlock.toml")

  /// The config in use: from the last valid file, else the defaults.
  private(set) var config = Config.defaults
  private(set) var status = Status.defaults
  /// Called after a poll finds a changed file. The argument is `true` when `config` changed.
  var onChange: ((Bool) -> Void)?
  private var text: String?
  private var modified: Date?
  private var timer: Timer?

  /// Reads the file once. Call before `watch()`.
  func load() {
    let text = try? String(contentsOf: Self.url, encoding: .utf8)
    modified = modificationDate(of: Self.url)
    apply(text)
  }

  /// Starts the one-second poll.
  func watch() {
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.poll() }
    }
  }

  /// Reads the file now, for the "Reload config" command. Returns `true` when `config` changed.
  @discardableResult
  func reload() -> Bool {
    let previous = config
    text = nil
    load()
    return config != previous
  }

  /// Writes a commented template when no file exists, so "Open config" has something to open.
  func createTemplateIfMissing() {
    guard !FileManager.default.fileExists(atPath: Self.url.path) else {
      return
    }
    do {
      try FileManager.default.createDirectory(
        at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Self.template.write(to: Self.url, atomically: true, encoding: .utf8)
      gridlockLog("config: created \(Self.url.path)")
    } catch {
      gridlockLog("config: cannot create \(Self.url.path): \(error)")
    }
  }

  /// Sets a top-level key in the file, for menu settings. Makes the file from the template first
  /// when it does not exist. The caller reloads.
  func set(_ key: String, to value: String) {
    createTemplateIfMissing()
    do {
      let text = try String(contentsOf: Self.url, encoding: .utf8)
      try settingTopLevelKey(text, key: key, value: value).write(
        to: Self.url, atomically: true, encoding: .utf8)
      gridlockLog("config: menu set \(key) = \(value)")
    } catch {
      gridlockLog("config: cannot write \(key) to \(Self.url.path): \(error)")
    }
  }

  /// Replaces the `[keys]` table with `transform` of the table on disk now, for the hotkeys in
  /// the settings window. Makes the file from the template first when it does not exist. The caller
  /// reloads.
  ///
  /// It reads the file again, so an edit from an editor since the last poll stays. Nothing is
  /// written when the file is invalid or changes during the edit.
  func editKeys(_ transform: ([String: String]) throws -> [String: String]) throws {
    createTemplateIfMissing()
    let date = modificationDate(of: Self.url)
    let text = try String(contentsOf: Self.url, encoding: .utf8)
    let next: String
    do {
      next = try editingKeys(text, transform)
    } catch let error as ConfigError {
      throw KeysEditError.invalidConfig(error.message)
    }
    guard modificationDate(of: Self.url) == date else {
      throw KeysEditError.changedOnDisk
    }
    try next.write(to: Self.url, atomically: true, encoding: .utf8)
    gridlockLog("config: settings wrote [keys]")
  }

  private func poll() {
    let date = modificationDate(of: Self.url)
    guard date != modified else {
      return
    }
    modified = date
    let next = try? String(contentsOf: Self.url, encoding: .utf8)
    guard next != text else {
      return
    }
    let previous = config
    apply(next)
    onChange?(config != previous)
  }

  private func apply(_ next: String?) {
    text = next
    guard let next else {
      config = .defaults
      status = .defaults
      gridlockLog("config: no \(Self.url.path), using defaults")
      return
    }
    do {
      config = try parseConfig(next)
      status = .loaded
      gridlockLog("config: loaded \(Self.url.path)")
    } catch {
      status = .invalid(error.message)
      gridlockLog("config: invalid, keeping the last valid config: \(error.message)")
    }
  }

  private static let template = """
    # Gridlock config. Gridlock reloads this file when you save it.
    # An invalid file keeps the last valid config; the menu shows the error.

    gap = 8                                   # points between cells and at the display edge
    header-height = 24
    rounded-corners = true                    # false: square headers and tabs
    corner-fill = false                       # true: fill window corners with their colour (Screen Recording)
    split-browser-tabs = true                 # false: a split moves the whole browser window
    snap-to-cursor = false                    # true: a new window opens in the cell under the mouse
    # Layout DSL: h(...) splits left to right, v(...) top to bottom. Ratios are optional.
    layout = "\(defaultLayoutSource)"
    workspaces-per-display = 3
    # managed-apps = ["com.apple.TextEdit"]   # omit to manage all regular apps
    # ignored-apps = ["net.whatsapp.WhatsApp"] # never manage these apps

    # [[workspace]]                           # named workspaces replace the generated ones
    # name = "dev"
    # display = "main"                        # or 1, 2, ... from the left
    # layout = "h(0.6, cell:code, v(cell:web, cell:chat))"

    # [[rule]]
    # app = "com.tinyspeck.slackmacgap"
    # cell = "side"

    # [[rule]]
    # app = "com.apple.systempreferences"
    # float = true

    # [[blueprint]]                           # menu > Apply blueprint; same name replaces a built-in
    # name = "Writing"
    # summary = "Notes beside a browser"
    # layout = "h(0.6, cell:notes, cell:web)"
    # slots = ["notes = @notes", "web = @browser, com.apple.Preview"]

    # [keys]                                  # Settings > Hotkeys rewrites this table
    # "ctrl+alt+tab" = "none"                 # remove a binding
    # "ctrl+cmd+z" = "expand:zoom"

    """
}
