// AI-generated (Claude, Gridlock settings): a settings window with tabs that takes the settings out
// of the menu. Prompt: "create a new settings window with tabs for cleaning up the drop menu, like
// border radius, random tint, etc".
import AppKit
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
  var showsWindowIDs = false
  /// The `managed-apps` list. When it is set, Gridlock manages only these apps.
  var managedApps: [String]?
  /// The `ignored-apps` list. It applies only when `managedApps` is `nil`.
  var ignoredApps: [String] = []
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
  case showsWindowIDs(Bool)
  /// Turns management of one app on or off.
  case manages(bundleID: String, isOn: Bool)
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

  init(values: SettingsValues, perform: @escaping (SettingsCommand) -> Void) {
    self.values = values
    self.perform = perform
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
      contentRect: NSRect(x: 0, y: 0, width: 480, height: 400),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.title = "Gridlock Settings"
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: SettingsView(model: model))
    window.center()
  }

  func show() {
    // A menu-bar app is not active, so the window would open behind other windows.
    NSApp.activate()
    window.makeKeyAndOrderFront(nil)
  }
}

private struct SettingsView: View {
  let model: SettingsModel

  var body: some View {
    TabView {
      AppearanceTab(model: model).tabItem { Label("Appearance", systemImage: "paintbrush") }
      BehaviourTab(model: model).tabItem { Label("Behaviour", systemImage: "rectangle.split.2x1") }
      AdvancedTab(model: model).tabItem { Label("Advanced", systemImage: "wrench.and.screwdriver") }
    }
    .padding()
    .frame(width: 480, height: 400)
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
        Toggle(isOn: binding(model, \.splitsBrowserTabs, SettingsCommand.splitsBrowserTabs)) {
          Text("Split moves only the active browser tab")
          Text("Off: a split moves the whole browser window.")
        }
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
private func appName(_ bundleID: String) -> String {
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
