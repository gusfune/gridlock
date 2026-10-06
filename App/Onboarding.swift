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
func runSetupChecks(displays: [Display], cornerFill: Bool) -> [SetupCheck] {
  let spaces = UserDefaults(suiteName: "com.apple.spaces")
  let windowManager = UserDefaults(suiteName: "com.apple.WindowManager")
  // The key is missing until the user changes the setting; the default is on.
  let hasSeparateSpaces = !(spaces?.object(forKey: "spans-displays") as? Bool ?? false)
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
  return screenRecording + [
    SetupCheck(
      title: "Accessibility permission", isPassing: isAccessibilityTrusted(prompt: false),
      advice: "Allow Gridlock in Privacy & Security > Accessibility", settingsURL: accessibilitySettings),
    SetupCheck(
      title: "Displays share one Space", isPassing: displays.count < 2 || !hasSeparateSpaces,
      advice: "Turn off \"Displays have separate Spaces\", then log out", settingsURL: desktopSettings),
    SetupCheck(
      title: "Stage Manager off", isPassing: !isStageManagerOn, advice: "Turn off Stage Manager",
      settingsURL: desktopSettings),
    SetupCheck(
      title: "macOS window tiling off", isPassing: !isEdgeTilingOn,
      advice: "Turn off \"Drag windows to screen edges to tile\" and \"to menu bar to fill screen\"",
      settingsURL: desktopSettings),
    SetupCheck(
      title: "A free corner to park hidden windows", isPassing: unparkable.isEmpty,
      advice: "Move a display so each one has a free bottom corner",
      settingsURL: URL(
        string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")!),
  ]
}
