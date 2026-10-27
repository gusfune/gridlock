// AI-generated (Claude, Gridlock): reports held modifier keys, so the headers can show key hints.
import AppKit
import GridlockHotkeys

/// Calls `onChange` with the held modifiers once they stay down for `holdDelay`, then with each
/// change of them, and with `[]` when the last one is released.
///
/// The delay keeps hints from flashing while a chord is typed fast. A global monitor sees the keys
/// while another app is frontmost; it needs the Accessibility grant that Gridlock already has. A
/// local monitor covers Gridlock's own windows. Secure input (password fields) hides key events, so
/// a check every `recheckInterval` hides hints whose release the monitors missed. The overlay owns
/// one watcher for the life of the app, so the monitors are never removed.
@MainActor
final class ModifierWatcher {
  private static let holdDelay = Duration.milliseconds(350)
  private static let recheckInterval = Duration.milliseconds(400)
  private var task: Task<Void, Never>?
  /// The modifiers last reported to `onChange`.
  private var reported: Modifiers = []
  private let onChange: (Modifiers) -> Void

  init(onChange: @escaping (Modifiers) -> Void) {
    self.onChange = onChange
    let handle: (NSEvent) -> Void = { [weak self] event in
      MainActor.assumeIsolated { self?.flagsChanged(modifiers(of: event.modifierFlags)) }
    }
    NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handle)
    NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
      handle(event)
      return event
    }
  }

  /// Starts the hold delay on the first modifier. Once reported, a change of modifiers reports at
  /// once, so a second modifier shows or hides hints without a new delay.
  private func flagsChanged(_ held: Modifiers) {
    task?.cancel()
    guard !held.isEmpty else {
      report([])
      return
    }
    let isShowing = !reported.isEmpty
    if isShowing {
      report(held)
    }
    task = Task { [weak self] in
      if !isShowing {
        try? await Task.sleep(for: Self.holdDelay)
      }
      while !Task.isCancelled {
        let current = modifiers(of: NSEvent.modifierFlags)
        self?.report(current)
        guard !current.isEmpty else {
          return
        }
        try? await Task.sleep(for: Self.recheckInterval)
      }
    }
  }

  private func report(_ modifiers: Modifiers) {
    guard modifiers != reported else {
      return
    }
    reported = modifiers
    onChange(modifiers)
  }
}

/// The chord modifiers in `flags`. Caps Lock, Fn, and the keypad flag are not chord modifiers.
private func modifiers(of flags: NSEvent.ModifierFlags) -> Modifiers {
  let pairs: [(NSEvent.ModifierFlags, Modifiers)] = [
    (.control, .control), (.option, .option), (.shift, .shift), (.command, .command),
  ]
  return pairs.reduce(into: []) { result, pair in
    if flags.contains(pair.0) {
      result.insert(pair.1)
    }
  }
}
