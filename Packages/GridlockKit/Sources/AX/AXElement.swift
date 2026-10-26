// AI-generated (Claude, Gridlock M0 spike): typed wrapper over AXUIElement.
import ApplicationServices

/// Private API: returns the window-server ID of an AX window element.
/// This is the only private API Gridlock uses (see PLAN.md, "Window identity").
@_silgen_name("_AXUIElementGetWindow")
private func axUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

/// A typed wrapper around one `AXUIElement` (an application or a window).
///
/// Every call is a synchronous IPC round trip to the owning app. A hung app blocks the caller
/// until the messaging timeout expires, so callers set a short timeout on application elements.
///
/// `@unchecked Sendable`: an `AXUIElement` is an immutable CF reference, and the AX client API
/// can be called from any thread. `AppExecutor` runs the calls off the main thread.
public struct AXElement: @unchecked Sendable {
  /// The wrapped element.
  public let raw: AXUIElement

  /// Wraps an existing element.
  public init(_ raw: AXUIElement) {
    self.raw = raw
  }

  /// Returns the application element for `pid`, with a 1 s messaging timeout.
  public static func application(pid: pid_t) -> AXElement {
    let element = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(element, 1.0)
    return AXElement(element)
  }

  /// The `AXRole` value, such as `AXWindow`.
  public var role: String? { string(kAXRoleAttribute) }

  /// The `AXSubrole` value, such as `AXStandardWindow` or `AXDialog`.
  public var subrole: String? { string(kAXSubroleAttribute) }

  /// The window title.
  public var title: String? { string(kAXTitleAttribute) }

  /// The `AXIdentifier` value. Finder's copy window reports `Progress` in every UI language.
  public var identifier: String? { string(kAXIdentifierAttribute) }

  /// The windows of an application element, front to back.
  public var windows: [AXElement] {
    guard let array = value(kAXWindowsAttribute) as? [AXUIElement] else {
      return []
    }
    return array.map(AXElement.init)
  }

  /// The focused window of an application element.
  public var focusedWindow: AXElement? {
    guard let raw = value(kAXFocusedWindowAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else {
      return nil
    }
    // The type ID check above guarantees the cast.
    return AXElement(raw as! AXUIElement)
  }

  /// `true` when the window is in native full screen.
  public var isFullScreen: Bool { value("AXFullScreen") as? Bool ?? false }

  /// `true` when the window has a zoom or full-screen button (M0 finding 6).
  public var hasZoomButton: Bool {
    value(kAXZoomButtonAttribute) != nil || value(kAXFullScreenButtonAttribute) != nil
  }

  /// `true` when a menu item or control takes input. A menu item the app greys out reports `false`.
  public var isEnabled: Bool? { value(kAXEnabledAttribute) as? Bool }

  /// `true` when the window is minimized to the Dock.
  public var isMinimized: Bool? { value(kAXMinimizedAttribute) as? Bool }

  /// The window-server ID, or `nil` when the element is not a live window.
  public var windowID: CGWindowID? {
    var id: CGWindowID = 0
    guard axUIElementGetWindow(raw, &id) == .success, id != 0 else {
      return nil
    }
    return id
  }

  /// The frame in AX space (top-left origin on the primary display).
  public var frame: CGRect? {
    guard
      let position = axValue(kAXPositionAttribute, type: .cgPoint, as: CGPoint.zero),
      let size = axValue(kAXSizeAttribute, type: .cgSize, as: CGSize.zero)
    else {
      return nil
    }
    return CGRect(origin: position, size: size)
  }

  /// Writes a frame in AX space.
  ///
  /// The size is written before and after the position. A move onto a smaller display can clamp
  /// the size, and the second write fixes that.
  ///
  /// - Parameter rect: The target frame in AX space.
  /// - Returns: The first error, or `.success`.
  @discardableResult
  public func setFrame(_ rect: CGRect) -> AXError {
    var origin = rect.origin
    var size = rect.size
    guard
      let positionValue = AXValueCreate(.cgPoint, &origin),
      let sizeValue = AXValueCreate(.cgSize, &size)
    else {
      return .failure
    }
    let first = AXUIElementSetAttributeValue(raw, kAXSizeAttribute as CFString, sizeValue)
    let moved = AXUIElementSetAttributeValue(raw, kAXPositionAttribute as CFString, positionValue)
    let resized = AXUIElementSetAttributeValue(raw, kAXSizeAttribute as CFString, sizeValue)
    return [first, moved, resized].first { $0 != .success } ?? .success
  }

  /// The child elements, in AX order.
  public var children: [AXElement] {
    guard let array = value(kAXChildrenAttribute) as? [AXUIElement] else {
      return []
    }
    return array.map(AXElement.init)
  }

  /// The menu bar of an application element.
  public var menuBar: AXElement? {
    guard let raw = value(kAXMenuBarAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else {
      return nil
    }
    // The type ID check above guarantees the cast.
    return AXElement(raw as! AXUIElement)
  }

  /// Finds a menu item by its path of titles, such as `["File", "New Tab"]`, on an application element.
  public func menuItem(path: [String]) -> AXElement? {
    var current = menuBar
    for title in path {
      // A menu bar item holds one AXMenu child, which holds the items.
      let candidates = (current?.children ?? []).flatMap { $0.role == "AXMenu" ? $0.children : [$0] }
      current = candidates.first { $0.title == title }
      if current == nil {
        return nil
      }
    }
    return current
  }

  /// The union of the close, minimize, and zoom (or full-screen) button frames in AX space, or
  /// `nil` when the window has none of these buttons, for example an app that draws its own title bar.
  public var titleBarButtonsFrame: CGRect? {
    let attributes = [
      kAXCloseButtonAttribute, kAXMinimizeButtonAttribute, kAXZoomButtonAttribute,
      kAXFullScreenButtonAttribute,
    ]
    let frames = attributes.compactMap { element(for: $0)?.frame }.filter { !$0.isEmpty }
    return frames.dropFirst().reduce(frames.first) { $0?.union($1) }
  }

  /// Performs the press action (a click on a button or a menu item).
  @discardableResult
  public func press() -> AXError {
    AXUIElementPerformAction(raw, kAXPressAction as CFString)
  }

  /// Minimizes the window to the Dock, or brings it back.
  @discardableResult
  public func setMinimized(_ isMinimized: Bool) -> AXError {
    AXUIElementSetAttributeValue(
      raw, kAXMinimizedAttribute as CFString, isMinimized ? kCFBooleanTrue : kCFBooleanFalse)
  }

  /// Brings the window to the front of its app.
  public func raise() {
    AXUIElementPerformAction(raw, kAXRaiseAction as CFString)
  }

  /// Makes the window the main window of its app, raises it, and brings the app to the front.
  ///
  /// `NSRunningApplication.activate()` from a background app can be refused on macOS 14 and later.
  /// The AX frontmost attribute is not subject to that rule.
  public func focus(pid: pid_t) {
    AXUIElementSetAttributeValue(raw, kAXMainAttribute as CFString, kCFBooleanTrue)
    raise()
    AXUIElementSetAttributeValue(
      AXElement.application(pid: pid).raw, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
  }

  private func value(_ attribute: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(raw, attribute as CFString, &result) == .success else {
      return nil
    }
    return result
  }

  /// The element in an attribute, such as `kAXZoomButtonAttribute`, or `nil` when it has none.
  public func element(for attribute: String) -> AXElement? {
    guard let raw = value(attribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else {
      return nil
    }
    // The type ID check above guarantees the cast.
    return AXElement(raw as! AXUIElement)
  }

  private func string(_ attribute: String) -> String? {
    value(attribute) as? String
  }

  private func axValue<T: BitwiseCopyable>(_ attribute: String, type: AXValueType, as initial: T) -> T? {
    guard let raw = value(attribute), CFGetTypeID(raw) == AXValueGetTypeID() else {
      return nil
    }
    var result = initial
    // The type ID check above guarantees the cast.
    guard AXValueGetValue(raw as! AXValue, type, &result) else {
      return nil
    }
    return result
  }
}
