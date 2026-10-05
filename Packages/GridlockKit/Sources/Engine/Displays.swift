// AI-generated (Claude, Gridlock M2): connected displays as Core values.
import AppKit
import GridlockAX
import GridlockCore

/// Returns the connected displays with their visible frames in AX coordinates.
@MainActor
public func currentDisplays() -> [Display] {
  guard let primary = NSScreen.screens.first else {
    return []
  }
  return NSScreen.screens.map { screen in
    Display(
      id: displayID(of: screen), frame: flipVertical(screen.visibleFrame, primaryHeight: primary.frame.height)
    )
  }
}

/// Returns the display UUID of `screen`. The UUID stays the same across reconnects.
@MainActor
public func displayID(of screen: NSScreen) -> DisplayID {
  let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
  guard let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else {
    return "display-\(number)"
  }
  return CFUUIDCreateString(nil, uuid) as String
}
