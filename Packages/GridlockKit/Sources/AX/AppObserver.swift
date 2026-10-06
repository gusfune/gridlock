// AI-generated (Claude, Gridlock M0 spike): AXObserver per application.
import ApplicationServices

/// Window events that Gridlock receives from one application.
public enum WindowEvent: Sendable {
  case windowCreated
  case elementDestroyed
  case titleChanged
  case focusedWindowChanged
  case windowMoved
  case windowResized
}

/// Receives AX notifications for one application on the main run loop.
///
/// The owner keeps the instance alive and calls `stop()` before it releases it.
/// The C callback holds an unretained pointer to this object.
@MainActor
public final class AppObserver {
  /// The observed process.
  public let pid: pid_t

  private let observer: AXObserver
  private let app: AXElement
  private let onEvent: @MainActor (WindowEvent, AXElement) -> Void
  private var pending: Set<String> = [
    kAXWindowCreatedNotification,
    kAXFocusedWindowChangedNotification,
    kAXWindowMovedNotification,
    kAXWindowResizedNotification,
  ]

  /// Whether every app notification is registered. An app that is still launching refuses them
  /// (`cannotComplete`), so the owner calls `subscribe()` again until this is true.
  public var isSubscribed: Bool { pending.isEmpty }

  /// Starts observing `pid`. Returns `nil` when AX refuses the observer (no permission, or the
  /// process is not an AX client).
  public init?(pid: pid_t, onEvent: @escaping @MainActor (WindowEvent, AXElement) -> Void) {
    var created: AXObserver?
    guard AXObserverCreate(pid, appObserverCallback, &created) == .success, let created else {
      return nil
    }
    self.pid = pid
    self.observer = created
    self.app = AXElement.application(pid: pid)
    self.onEvent = onEvent
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
    subscribe()
  }

  /// Registers the app notifications that are not registered yet, and watches the current windows.
  ///
  /// - Returns: `isSubscribed` after the attempt.
  @discardableResult
  public func subscribe() -> Bool {
    for name in pending {
      let result = AXObserverAddNotification(observer, app.raw, name as CFString, refcon)
      if result == .success || result == .notificationAlreadyRegistered {
        pending.remove(name)
      }
    }
    for window in app.windows {
      watchWindow(window)
    }
    return isSubscribed
  }

  /// Subscribes to the destroy and title-change notifications of one window.
  /// AX sends both per element only. A repeated call for the same element is harmless.
  public func watchWindow(_ window: AXElement) {
    for name in [kAXUIElementDestroyedNotification, kAXTitleChangedNotification] {
      AXObserverAddNotification(observer, window.raw, name as CFString, refcon)
    }
  }

  /// Removes the run loop source. Call this before the owner releases the observer.
  public func stop() {
    CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
  }

  fileprivate func handle(_ notification: String, element: AXUIElement) {
    let event: WindowEvent
    switch notification {
    case kAXWindowCreatedNotification:
      event = .windowCreated
    case kAXUIElementDestroyedNotification:
      event = .elementDestroyed
    case kAXTitleChangedNotification:
      event = .titleChanged
    case kAXFocusedWindowChangedNotification:
      event = .focusedWindowChanged
    case kAXWindowMovedNotification:
      event = .windowMoved
    case kAXWindowResizedNotification:
      event = .windowResized
    default:
      return
    }
    onEvent(event, AXElement(element))
  }

  private var refcon: UnsafeMutableRawPointer {
    Unmanaged.passUnretained(self).toOpaque()
  }
}

/// C callback for all observers. The source is on the main run loop, so the call is on the main thread.
private func appObserverCallback(
  _: AXObserver,
  element: AXUIElement,
  notification: CFString,
  refcon: UnsafeMutableRawPointer?
) {
  guard let pointer = refcon else {
    return
  }
  let name = notification as String
  // The source runs on the main run loop, so these values never cross threads.
  nonisolated(unsafe) let element = element
  let owner = Unmanaged<AppObserver>.fromOpaque(pointer)
  MainActor.assumeIsolated {
    owner.takeUnretainedValue().handle(name, element: element)
  }
}
