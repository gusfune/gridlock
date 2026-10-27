// AI-generated (Claude, Gridlock M0 spike): CGWindowList queries.
import CoreGraphics
import Foundation

/// Returns the IDs of all onscreen windows at the normal layer and above.
///
/// A background native tab and a window on another Space are not in this set.
/// Window names need Screen Recording permission, but IDs, bounds, and owners do not.
public func onscreenWindowIDs() -> Set<CGWindowID> {
  Set(windowInfo(options: [.optionOnScreenOnly, .excludeDesktopElements], relativeTo: kCGNullWindowID))
}

/// Returns the IDs of the normal-layer onscreen windows above `id`, front to back.
///
/// The last element is the window directly above `id`. System windows on other layers
/// (Notification Centre, the menu bar, the Dock) are excluded, because they do not take part
/// in app window order.
public func windowIDsAbove(_ id: CGWindowID) -> [CGWindowID] {
  windowInfo(
    options: [.optionOnScreenAboveWindow, .excludeDesktopElements], relativeTo: id, normalLayerOnly: true)
}

/// Returns `true` while the window server still knows the window, onscreen or not.
public func windowExists(_ id: CGWindowID) -> Bool {
  !windowInfo(options: [.optionIncludingWindow], relativeTo: id).isEmpty
}

/// Returns `true` when the window sits above the normal window layer: picture-in-picture, a
/// floating panel, or an always-on-top window. `false` when the window server does not know it.
public func isAboveNormalLayer(_ id: CGWindowID) -> Bool {
  let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]] ?? []
  return list.contains { ($0[kCGWindowLayer as String] as? Int ?? 0) > 0 }
}

private func windowInfo(
  options: CGWindowListOption,
  relativeTo id: CGWindowID,
  normalLayerOnly: Bool = false
) -> [CGWindowID] {
  guard let list = CGWindowListCopyWindowInfo(options, id) as? [[String: Any]] else {
    return []
  }
  return list.compactMap { info in
    if normalLayerOnly, info[kCGWindowLayer as String] as? Int != 0 {
      return nil
    }
    return info[kCGWindowNumber as String] as? CGWindowID
  }
}

/// Returns `true` when an onscreen normal-layer window covers all of `bounds` (a display in CG
/// coordinates, menu bar area included). Only a full-screen app does that, so the display shows a
/// full-screen Space.
public func isFullScreenWindowOnscreen(covering bounds: CGRect) -> Bool {
  let list =
    CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    as? [[String: Any]] ?? []
  return list.contains { info in
    guard info[kCGWindowLayer as String] as? Int == 0,
      let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
      let frame = CGRect(dictionaryRepresentation: dictionary as CFDictionary)
    else {
      return false
    }
    return frame.contains(bounds)
  }
}
