// AI-generated (Claude, Gridlock M6): setup checks shown in the menu (PLAN.md "Onboarding").
import AppKit
import GridlockAX
import GridlockCore
import GridlockEngine

/// One system setting that Gridlock needs, and where the user fixes it.
struct SetupCheck {
  let title: String
  let isPassing: Bool
  /// What to change when the check fails.
  let advice: String
  let settingsURL: URL
}

private let desktopSettings = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!
private let accessibilitySettings = URL(
  string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

/// Reads the settings that break tiling.
///
/// - "Displays have separate Spaces" moves windows that cross a display edge, so the parking corner
///   is unsafe. It matters only with more than one display.
/// - Stage Manager and the macOS edge tiling move windows behind Gridlock.
/// - A display with no free bottom corner has nowhere to park hidden windows.
@MainActor
/// What the spaces-mode setup checks need: the state of the Mission Control shortcuts, and the
/// workspaces that have no Space on their display.
struct SpacesCheck {
  let hasShortcuts: Bool
  let workspacesWithoutSpace: [String]
}

/// `true` when the Mission Control "Move left/right a space" shortcuts (IDs 79 and 81) are on. A
/// missing entry means the macOS default, which is on.
func hasSpaceShortcuts() -> Bool {
  let keys =
    UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys") ?? [:]
  return ["79", "81"].allSatisfy { id in
    (keys[id] as? [String: Any]).map { ($0["enabled"] as? Bool) ?? false } ?? true
  }
}

/// - Parameter spaces: The spaces-mode inputs, or `nil` in parked mode. Spaces mode needs separate
///   Spaces and no parking corner, so it swaps those checks for its own.
func runSetupChecks(displays: [Display], cornerFill: Bool, spaces: SpacesCheck? = nil) -> [SetupCheck] {
  let spacesDefaults = UserDefaults(suiteName: "com.apple.spaces")
  let windowManager = UserDefaults(suiteName: "com.apple.WindowManager")
  // The key is missing until the user changes the setting; the default is on.
  let hasSeparateSpaces = !(spacesDefaults?.object(forKey: "spans-displays") as? Bool ?? false)
  let isStageManagerOn = windowManager?.bool(forKey: "GloballyEnabled") ?? false
  let isEdgeTilingOn = ["EnableTilingByEdgeDrag", "EnableTopTilingByEdgeDrag"].contains { key in
    windowManager?.object(forKey: key) as? Bool ?? true
  }
  let unparkable = displays.filter { parkingCorner(of: $0, among: displays) == nil }
  let screenRecording =
    cornerFill
    ? [
      SetupCheck(
        title: "Screen Recording permission (corner fill)", isPassing: hasScreenRecordingAccess(),
        advice:
          "Allow Gridlock in Privacy & Security > Screen & System Audio Recording, then restart Gridlock",
        settingsURL: URL(
          string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    ] : []
  let keyboardShortcuts = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!
  let spaceChecks =
    spaces.map { spaces in
      [
        SetupCheck(
          title: "Move left/right a space shortcuts are on", isPassing: spaces.hasShortcuts,
          advice:
            "Turn on Keyboard Shortcuts > Mission Control > \"Move left a space\" and \"Move right a space\"",
          settingsURL: keyboardShortcuts),
        SetupCheck(
          title: "Each display has a Space per workspace", isPassing: spaces.workspacesWithoutSpace.isEmpty,
          advice:
            "Add Spaces in Mission Control for workspace \(spaces.workspacesWithoutSpace.joined(separator: ", ")), or set workspaces = \"parked\"",
          settingsURL: desktopSettings),
      ]
    } ?? [
      SetupCheck(
        title: "Displays share one Space", isPassing: displays.count < 2 || !hasSeparateSpaces,
        advice: "Turn off \"Displays have separate Spaces\", then log out", settingsURL: desktopSettings)
    ]
  let parkingCheck =
    spaces == nil
    ? [
      SetupCheck(
        title: "A free corner to park hidden windows", isPassing: unparkable.isEmpty,
        advice: "Move a display so each one has a free bottom corner",
        settingsURL: URL(
          string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")!)
    ] : []
  return screenRecording + [
    SetupCheck(
      title: "Accessibility permission", isPassing: isAccessibilityTrusted(prompt: false),
      advice: "Allow Gridlock in Privacy & Security > Accessibility", settingsURL: accessibilitySettings)
  ] + spaceChecks + [
    SetupCheck(
      title: "Stage Manager off", isPassing: !isStageManagerOn, advice: "Turn off Stage Manager",
      settingsURL: desktopSettings),
    SetupCheck(
      title: "macOS window tiling off", isPassing: !isEdgeTilingOn,
      advice: "Turn off \"Drag windows to screen edges to tile\" and \"to menu bar to fill screen\"",
      settingsURL: desktopSettings),
  ] + parkingCheck
}
