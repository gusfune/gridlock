// AI-generated (Claude, Gridlock M0 spike): CGWindowList queries.
import CoreGraphics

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
