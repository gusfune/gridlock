// AI-generated (Claude, Gridlock M0 spike): CGWindowList queries.
import CoreGraphics

/// Returns the IDs of all onscreen windows at the normal layer and above.
///
/// A background native tab and a window on another Space are not in this set.
/// Window names need Screen Recording permission, but IDs, bounds, and owners do not.
public func onscreenWindowIDs() -> Set<CGWindowID> {
  Set(windowInfo(options: [.optionOnScreenOnly, .excludeDesktopElements], relativeTo: kCGNullWindowID))
}

/// Returns the IDs of all normal-layer onscreen windows, front to back.
public func frontToBackWindows() -> [CGWindowID] {
  windowInfo(
    options: [.optionOnScreenOnly, .excludeDesktopElements], relativeTo: kCGNullWindowID,
    normalLayerOnly: true)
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
///
/// `CGWindowListCopyWindowInfo(.optionIncludingWindow)` returns nothing for an offscreen window,
/// such as a background native tab or a window on another Space, so it cannot answer this.
public func windowExists(_ id: CGWindowID) -> Bool {
  var value = UnsafeRawPointer(bitPattern: UInt(id))
  guard let ids = CFArrayCreate(nil, &value, 1, nil),
    let list = CGWindowListCreateDescriptionFromArray(ids) as? [[String: Any]]
  else {
    return false
  }
  return !list.isEmpty
}

/// Returns `true` when the window sits above the normal window layer: picture-in-picture, a
/// floating panel, or an always-on-top window. `false` when the window server does not know it.
public func isAboveNormalLayer(_ id: CGWindowID) -> Bool {
  let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]] ?? []
  return list.contains { ($0[kCGWindowLayer as String] as? Int ?? 0) > 0 }
}

/// Returns the highest window ID that the window server knows, onscreen or not.
public func highestWindowID() -> CGWindowID {
  windowInfo(options: .optionAll, relativeTo: kCGNullWindowID).max() ?? kCGNullWindowID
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
