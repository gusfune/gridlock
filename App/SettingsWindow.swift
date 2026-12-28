// AI-generated (Claude, Gridlock settings): a settings window with sections that takes the settings out
// of the menu. Prompt: "create a new settings window with tabs for cleaning up the drop menu, like
// border radius, random tint, etc".
import AppKit
import Carbon.HIToolbox
import GridlockHotkeys
import SwiftUI

/// The values the settings window shows. `AppController` builds them again after each change.
struct SettingsValues: Equatable {
  var gap = 8
  var headerHeight = 24
  var isRounded = true
  var fillsCorners = false
  var hasRandomTints = false
  var fadesUnfocusedTints = false
  var splitsBrowserTabs = true
  var snapsToCursor = false
  var showsWindowIDs = false
  var showsFocusBorder = false
  var showsTabPreviews = true
  /// `true` when Gridlock is a login item. macOS keeps this state, not Gridlock.
  var opensAtLogin = false
  var isControlSocketOn = false
  var socketPath = ""
  var isTelemetryOn = false
  var syncsWithICloud = false
  var isICloudAvailable = false
  var checksForUpdates = false
  /// The `managed-apps` list. When it is set, Gridlock manages only these apps.
  var managedApps: [String]?
  /// The `ignored-apps` list. It applies only when `managedApps` is `nil`.
  var ignoredApps: [String] = []
  /// The `[keys]` table of `gridlock.toml`.
  var keyOverrides: [String: String] = [:]
  /// Chords that another app holds, so Gridlock could not register them.
  var takenChords: Set<KeyChord> = []
  /// The alert of the Hotkeys tab, or `nil`.
  var keysAlert: KeysAlert?
}

/// An alert of the Hotkeys tab.
enum KeysAlert: Equatable {
  /// `chord` already runs `owner`. Replace binds it to `command` and unbinds `owner`.
  case conflict(command: String, chord: String, owner: String)
  /// The edit failed. Nothing was written.
  case failed(String)
}

/// A request from the settings window. `AppController` writes the setting where it lives: the TOML
/// file, the state file, or the user defaults.
enum SettingsCommand {
  case gap(Int)
  case headerHeight(Int)
  case rounded(Bool)
  case fillsCorners(Bool)
  case randomTints(Bool)
  case fadeTints(Bool)
  case splitsBrowserTabs(Bool)
  case snapsToCursor(Bool)
  case showsWindowIDs(Bool)
  case focusBorder(Bool)
  case tabPreviews(Bool)
  case opensAtLogin(Bool)
  case controlSocket(Bool)
  case telemetry(Bool)
  case checksForUpdates(Bool)
  /// Turns management of one app on or off.
  case manages(bundleID: String, isOn: Bool)
  /// Binds `command` to `chord` only. `nil` unbinds it. `replacing` is the command that the user
  /// agreed to unbind when the chord already runs it.
  case bindKey(command: String, chord: String?, replacing: String?)
  /// Removes the `[keys]` table, so the default chords apply.
  case resetKeys
  /// `true` while a recorder listens. Gridlock removes its hotkeys meanwhile, because Carbon takes
  /// a registered chord before the recorder sees it.
  case recordsKeys(Bool)
  case dismissKeysAlert
  /// Syncs `gridlock.toml` with iCloud Drive, or stops.
  case iCloudSync(Bool)
  case openConfig
  case reloadConfig
  case openLog
  case dumpState
}

/// The state the settings view reads. `perform` sends a change to `AppController`.
@MainActor
@Observable
final class SettingsModel {
  var values: SettingsValues
  let perform: (SettingsCommand) -> Void
  /// The command whose recorder listens, or `nil`. One recorder listens at a time.
  private(set) var recordingCommand: String?
  @ObservationIgnored private var monitor: Any?

  init(values: SettingsValues, perform: @escaping (SettingsCommand) -> Void) {
    self.values = values
    self.perform = perform
  }

  /// Starts the recorder of `command`. A recorder that listens already stops first.
  func startRecording(_ command: String) {
    stopRecording()
    recordingCommand = command
    perform(.recordsKeys(true))
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      // AppKit calls local monitors on the main thread.
      let (keyCode, flags) = (Int(event.keyCode), event.modifierFlags)
      let isHandled = MainActor.assumeIsolated { self?.record(keyCode: keyCode, flags: flags) ?? false }
      return isHandled ? nil : event
    }
  }

  /// Stops the recorder that listens, if any, and gives Gridlock its hotkeys back.
  func stopRecording() {
    guard recordingCommand != nil else {
      return
    }
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
    monitor = nil
    recordingCommand = nil
    perform(.recordsKeys(false))
  }

  /// Handles one key press of the recorder. Returns `false` when no recorder listens.
  ///
  /// Escape cancels and Delete unbinds. A chord needs `ctrl`, `alt`, or `cmd`, because a key with
  /// no modifier or with `shift` only would take typing from every app.
  private func record(keyCode: Int, flags: NSEvent.ModifierFlags) -> Bool {
    guard let command = recordingCommand else {
      return false
    }
    let modifiers = Modifiers(flags)
    if modifiers.isEmpty, keyCode == kVK_Escape {
      stopRecording()
      return true
    }
    if modifiers.isEmpty, keyCode == kVK_Delete || keyCode == kVK_ForwardDelete {
      stopRecording()
      perform(.bindKey(command: command, chord: nil, replacing: nil))
      return true
    }
    guard !modifiers.subtracting(.shift).isEmpty,
      let chord = chordText(keyCode: UInt32(keyCode), modifiers: modifiers)
    else {
      NSSound.beep()
      return true
    }
    stopRecording()
    perform(.bindKey(command: command, chord: chord, replacing: nil))
    return true
  }
}

extension Modifiers {
  /// The chord modifiers of an AppKit key event.
  fileprivate init(_ flags: NSEvent.ModifierFlags) {
    self = []
    if flags.contains(.control) {
      insert(.control)
    }
    if flags.contains(.option) {
      insert(.option)
    }
    if flags.contains(.shift) {
      insert(.shift)
    }
    if flags.contains(.command) {
      insert(.command)
    }
  }
}

/// Owns the settings window. One window exists; `show` brings it to the front.
@MainActor
final class SettingsWindowController {
  let model: SettingsModel
  private let window: NSWindow

  init(model: SettingsModel) {
    self.model = model
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 700, height: 480),
      styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
    window.title = "Gridlock Settings"
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: SettingsView(model: model))
    window.center()
    // A recorder stops when the window closes or loses focus, so the hotkeys always come back.
    for name in [NSWindow.willCloseNotification, NSWindow.didResignKeyNotification] {
      NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [model] _ in
        MainActor.assumeIsolated { model.stopRecording() }
      }
    }
  }

  func show() {
    window.showInFront()
  }
}

extension NSWindow {
  /// Activates Gridlock and shows the window in front. A menu-bar app is not active, and activation
  /// from the status menu is cooperative and can fail, so the window is ordered in front anyway.
  func showInFront() {
    NSApp.activate()
    makeKeyAndOrderFront(nil)
    orderFrontRegardless()
  }
}

/// A section of the settings window, listed in the sidebar.
private enum SettingsPane: String, CaseIterable, Identifiable {
  case appearance = "Appearance"
  case behaviour = "Behaviour"
  case hotkeys = "Hotkeys"
  case advanced = "Advanced"

  var id: Self { self }

  var symbol: String {
    switch self {
    case .appearance: "paintbrush"
    case .behaviour: "rectangle.split.2x1"
    case .hotkeys: "keyboard"
    case .advanced: "wrench.and.screwdriver"
    }
  }
}

/// A sidebar of sections on the left and the selected section on the right, like System Settings.
private struct SettingsView: View {
  let model: SettingsModel
  @State private var pane: SettingsPane? = .appearance

  var body: some View {
    NavigationSplitView {
      List(SettingsPane.allCases, selection: $pane) { pane in
        Label(pane.rawValue, systemImage: pane.symbol).tag(pane)
      }
      .navigationSplitViewColumnWidth(180)
      .toolbar(removing: .sidebarToggle)
    } detail: {
      switch pane ?? .appearance {
      case .appearance: AppearanceTab(model: model)
      case .behaviour: BehaviourTab(model: model)
      case .hotkeys: HotkeysTab(model: model)
      case .advanced: AdvancedTab(model: model)
      }
    }
    .frame(width: 700, height: 480)
  }
}

/// A binding that reads a value and sends a command on change.
@MainActor
private func binding<Value>(
  _ model: SettingsModel, _ keyPath: KeyPath<SettingsValues, Value>,
  _ command: @escaping (Value) -> SettingsCommand
) -> Binding<Value> {
  Binding(get: { model.values[keyPath: keyPath] }, set: { model.perform(command($0)) })
}

private struct AppearanceTab: View {
  let model: SettingsModel

  var body: some View {
    Form {
      Section {
        Stepper(value: binding(model, \.gap, SettingsCommand.gap), in: 0...200) {
          LabeledContent("Gap between cells", value: "\(model.values.gap) pt")
        }
        Stepper(value: binding(model, \.headerHeight, SettingsCommand.headerHeight), in: 0...200) {
          LabeledContent("Header height", value: "\(model.values.headerHeight) pt")
        }
      } footer: {
        Text("Saved to gridlock.toml.").foregroundStyle(.secondary)
      }
      Section {
        Toggle("Rounded corners", isOn: binding(model, \.isRounded, SettingsCommand.rounded))
        Toggle(isOn: binding(model, \.showsFocusBorder, SettingsCommand.focusBorder)) {
          Text("Focus border")
          Text("Outlines the focused cell in the accent colour.")
        }
        Toggle(isOn: binding(model, \.showsTabPreviews, SettingsCommand.tabPreviews)) {
          Text("Tab previews")
          Text(
            "Shows a picture of the window when the pointer rests on a background tab. Needs Screen Recording."
          )
        }
        Toggle(isOn: binding(model, \.fillsCorners, SettingsCommand.fillsCorners)) {
          Text("Fill window corners")
          Text("Puts the window colour behind its rounded corners. Needs Screen Recording.")
        }
      }
      Section("Header tints") {
        Toggle(
          "Random tint for new cells", isOn: binding(model, \.hasRandomTints, SettingsCommand.randomTints))
        Toggle(
          "Fade tints of unfocused cells",
          isOn: binding(model, \.fadesUnfocusedTints, SettingsCommand.fadeTints))
      }
    }
    .formStyle(.grouped)
  }
}

private struct BehaviourTab: View {
  let model: SettingsModel

  /// `true` when `managed-apps` is set, so the list holds the managed apps, not the ignored ones.
  private var isAllowList: Bool { model.values.managedApps != nil }
  private var listed: [String] { model.values.managedApps ?? model.values.ignoredApps }

  var body: some View {
    Form {
      Section {
        Toggle(isOn: binding(model, \.opensAtLogin, SettingsCommand.opensAtLogin)) {
          Text("Open at login")
          Text("Starts Gridlock when you log in to the Mac.")
        }
        Toggle(isOn: binding(model, \.splitsBrowserTabs, SettingsCommand.splitsBrowserTabs)) {
          Text("Split moves only the active browser tab")
          Text("Off: a split moves the whole browser window.")
        }
        Toggle(isOn: binding(model, \.snapsToCursor, SettingsCommand.snapsToCursor)) {
          Text("Snap mode")
          Text(
            "A new window opens in the cell under the mouse. Rules, apps you moved, and blueprint slots come first."
          )
        }
        Toggle(isOn: binding(model, \.isControlSocketOn, SettingsCommand.controlSocket)) {
          Text("Control socket")
          Text("Lets scripts and the Raycast Find Window command read the layout and run commands.")
        }
        if model.values.isControlSocketOn {
          LabeledContent("Socket") {
            Text(model.values.socketPath).textSelection(.enabled).font(.caption.monospaced())
          }
        }
        Toggle(isOn: binding(model, \.isTelemetryOn, SettingsCommand.telemetry)) {
          Text("Send anonymous crash reports")
          Text(
            isOfficialBuild
              ? "No personal data. Turning it off stops new reports; queued ones can send until Gridlock quits."
              : officialBuildsOnly)
        }
        .disabled(!isOfficialBuild)
        Toggle(isOn: binding(model, \.checksForUpdates, SettingsCommand.checksForUpdates)) {
          Text("Check for updates automatically")
          Text(
            isOfficialBuild
              ? "Asks GitHub once a day for a new release. Gridlock asks before it installs one."
              : "Only official releases check for updates.")
        }
        .disabled(!isOfficialBuild)
      }
      Section {
        if listed.isEmpty {
          Text(isAllowList ? "No apps." : "No ignored apps.").foregroundStyle(.secondary)
        }
        ForEach(listed, id: \.self) { bundleID in
          HStack {
            AppRow(bundleID: bundleID)
            Spacer()
            Button {
              // In an allow list, removing an app stops management. In an ignore list, it starts it.
              model.perform(.manages(bundleID: bundleID, isOn: !isAllowList))
            } label: {
              Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Remove \(appName(bundleID))")
          }
        }
        Menu(isAllowList ? "Manage an app" : "Ignore an app") {
          ForEach(addableApps(), id: \.self) { bundleID in
            Button(appName(bundleID)) {
              model.perform(.manages(bundleID: bundleID, isOn: isAllowList))
            }
          }
        }
        .fixedSize()
      } header: {
        Text(isAllowList ? "Managed apps" : "Ignored apps")
      } footer: {
        Text(
          isAllowList
            ? "Gridlock manages only these apps (managed-apps in gridlock.toml)."
            : "Gridlock manages every app except these (ignored-apps in gridlock.toml)."
        )
        .foregroundStyle(.secondary)
      }
    }
    .formStyle(.grouped)
  }

  /// Running regular apps that are not in the list yet, by name.
  private func addableApps() -> [String] {
    let ownID = Bundle.main.bundleIdentifier
    let ids = NSWorkspace.shared.runningApplications
      .filter { $0.activationPolicy == .regular }
      .compactMap(\.bundleIdentifier)
      .filter { $0 != ownID && !listed.contains($0) }
    return Array(Set(ids)).sorted {
      appName($0).localizedCaseInsensitiveCompare(appName($1)) == .orderedAscending
    }
  }
}

private struct AppRow: View {
  let bundleID: String

  var body: some View {
    HStack {
      if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 18, height: 18)
          .accessibilityHidden(true)
      }
      VStack(alignment: .leading) {
        Text(appName(bundleID))
        Text(bundleID).font(.caption).foregroundStyle(.secondary)
      }
    }
  }
}

/// The display name of an installed app, or the bundle ID when the app is not installed.
@MainActor
func appName(_ bundleID: String) -> String {
  NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
    ?? bundleID
}

private struct AdvancedTab: View {
  let model: SettingsModel

  var body: some View {
    Form {
      Section {
        Toggle(isOn: binding(model, \.showsWindowIDs, SettingsCommand.showsWindowIDs)) {
          Text("Show window IDs")
          Text("Headers show the cell ID and each tab its window ID, the numbers the log uses.")
        }
      }
      Section("Config file") {
        Toggle(isOn: binding(model, \.syncsWithICloud, SettingsCommand.iCloudSync)) {
          Text("Sync with iCloud Drive")
          Text(
            model.values.isICloudAvailable || model.values.syncsWithICloud
              ? "Keeps gridlock.toml the same on your Macs. When both copies change, Gridlock asks which to keep."
              : "Turn on iCloud Drive in System Settings to sync gridlock.toml.")
        }
        .disabled(!model.values.isICloudAvailable && !model.values.syncsWithICloud)
        HStack {
          Button("Open config") { model.perform(.openConfig) }
          Button("Reload config") { model.perform(.reloadConfig) }
        }
      }
      Section("Log") {
        HStack {
          Button("Open log") { model.perform(.openLog) }
          Button("Dump state to log") { model.perform(.dumpState) }
        }
      }
    }
    .formStyle(.grouped)
  }
}

/// The actions of the Hotkeys tab: command text and row title.
private let hotkeyActions: [(command: String, title: String)] = [
  ("tab:next", "Next tab"), ("tab:prev", "Previous tab"),
  ("move:left", "Move tab left"), ("move:right", "Move tab right"),
  ("move:up", "Move tab up"), ("move:down", "Move tab down"),
  ("split:h", "Split side by side"), ("split:v", "Split top and bottom"),
]

/// The row title of `command`, or the command text for a command the tab does not list.
private func actionTitle(_ command: String) -> String {
  hotkeyActions.first { $0.command == command }?.title ?? command
}

private struct HotkeysTab: View {
  let model: SettingsModel

  var body: some View {
    Form {
      Section {
        ForEach(hotkeyActions, id: \.command) { action in
          LabeledContent(action.title) {
            ShortcutRecorder(model: model, command: action.command, title: action.title)
          }
        }
      } footer: {
        Text(
          "Click a shortcut, then press the new keys. Escape cancels, Delete removes. Saved to [keys] in gridlock.toml."
        )
        .foregroundStyle(.secondary)
      }
      Section {
        Button("Reset to defaults") { model.perform(.resetKeys) }
      }
    }
    .formStyle(.grouped)
    .onDisappear { model.stopRecording() }
    .alert(alertTitle, isPresented: isAlertShown, presenting: model.values.keysAlert) { alert in
      switch alert {
      case .conflict(let command, let chord, let owner):
        Button("Replace") {
          model.perform(.dismissKeysAlert)
          model.perform(.bindKey(command: command, chord: chord, replacing: owner))
        }
        Button("Cancel", role: .cancel) { model.perform(.dismissKeysAlert) }
      case .failed:
        Button("OK") { model.perform(.dismissKeysAlert) }
      }
    } message: { alert in
      switch alert {
      case .conflict(_, let chord, let owner):
        Text("\(chordSymbols(chord)) runs \(actionTitle(owner)). Replace it?")
      case .failed(let message):
        Text(message)
      }
    }
  }

  private var alertTitle: String {
    if case .conflict? = model.values.keysAlert {
      return "Shortcut in use"
    }
    return "Hotkey not saved"
  }

  /// Each alert button dismisses on its own, so a new alert from a Replace stays.
  private var isAlertShown: Binding<Bool> {
    Binding(get: { model.values.keysAlert != nil }, set: { _ in })
  }
}

private struct ShortcutRecorder: View {
  let model: SettingsModel
  let command: String
  let title: String

  private var chord: String? { GridlockHotkeys.chord(for: command, overrides: model.values.keyOverrides) }
  private var isRecording: Bool { model.recordingCommand == command }
  private var isTaken: Bool {
    chord.flatMap { try? parseChord($0) }.map(model.values.takenChords.contains) ?? false
  }

  var body: some View {
    HStack(spacing: 6) {
      if isTaken {
        Image(systemName: "exclamationmark.triangle")
          .foregroundStyle(.yellow)
          .help("Another app holds this shortcut.")
          .accessibilityLabel("Another app holds this shortcut")
      }
      Button {
        if isRecording {
          model.stopRecording()
        } else {
          model.startRecording(command)
        }
      } label: {
        Text(isRecording ? "Press keys…" : chord.map(chordSymbols) ?? "None")
          .monospaced()
          .frame(minWidth: 110, minHeight: 24)
      }
      .accessibilityLabel(
        isRecording ? "\(title): recording, press the new keys" : "\(title): \(chord ?? "no shortcut")")
      Button {
        model.perform(.bindKey(command: command, chord: nil, replacing: nil))
      } label: {
        Image(systemName: "xmark.circle.fill")
      }
      .buttonStyle(.borderless)
      .disabled(chord == nil)
      .accessibilityLabel("Remove the \(title) shortcut")
    }
  }
}

/// `ctrl+alt+shift+left` as `⌃⌥⇧←`, the way macOS menus show shortcuts.
private func chordSymbols(_ chord: String) -> String {
  let symbols = [
    "ctrl": "⌃", "control": "⌃", "alt": "⌥", "option": "⌥", "opt": "⌥", "shift": "⇧", "cmd": "⌘",
    "command": "⌘", "left": "←", "right": "→", "up": "↑", "down": "↓", "tab": "⇥", "return": "↩",
    "escape": "⎋", "space": "Space",
  ]
  return chord.lowercased().split(separator: "+", omittingEmptySubsequences: false)
    .map { symbols[String($0)] ?? $0.uppercased() }
    .joined()
}
