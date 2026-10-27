// AI-generated (Claude, Gridlock M3): global hotkeys through Carbon `RegisterEventHotKey`.
import Carbon.HIToolbox
import GridlockCore

/// Registers system-wide hotkeys and sends their commands.
///
/// Carbon hotkeys need no Accessibility or Input Monitoring grant, and the key event does not
/// reach the frontmost app. Registration fails for a chord that another app already holds.
@MainActor
public final class HotkeyCenter {
  private var refs: [EventHotKeyRef] = []
  private var commands: [UInt32: Command] = [:]
  private var handler: EventHandlerRef?
  /// The chords that registered, for the key hints. Empty after `unregisterAll`.
  public private(set) var registered: [KeyChord: Command] = [:]
  private let send: (Command) -> Void

  /// - Parameter send: Receives the command of each pressed hotkey, on the main thread.
  public init(send: @escaping (Command) -> Void) {
    self.send = send
  }

  /// Replaces all registrations with `keymap`. Returns the chords that could not be registered.
  public func register(_ keymap: [KeyChord: Command]) -> [KeyChord] {
    unregisterAll()
    installHandler()
    var failed: [KeyChord] = []
    for (index, (chord, command)) in keymap.sorted(by: { $0.key.description < $1.key.description })
      .enumerated()
    {
      let id = UInt32(index + 1)
      var ref: EventHotKeyRef?
      let status = RegisterEventHotKey(
        chord.keyCode, chord.modifiers.carbonFlags, EventHotKeyID(signature: signature, id: id),
        GetApplicationEventTarget(), 0, &ref)
      guard status == noErr, let ref else {
        failed.append(chord)
        continue
      }
      refs.append(ref)
      commands[id] = command
      registered[chord] = command
    }
    return failed
  }

  /// Removes every hotkey.
  public func unregisterAll() {
    for ref in refs {
      UnregisterEventHotKey(ref)
    }
    refs = []
    commands = [:]
    registered = [:]
  }

  fileprivate func pressed(_ id: UInt32) {
    commands[id].map(send)
  }

  private func installHandler() {
    guard handler == nil else {
      return
    }
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(), hotkeyCallback, 1, &spec, Unmanaged.passUnretained(self).toOpaque(),
      &handler)
  }
}

/// `GRDL` as a four-character code. It marks Gridlock hotkeys in Carbon events.
private let signature: OSType = 0x4752_444C

/// Carbon calls this on the main thread for every hotkey press of the app.
private func hotkeyCallback(_: EventHandlerCallRef?, event: EventRef?, userData: UnsafeMutableRawPointer?)
  -> OSStatus
{
  var id = EventHotKeyID()
  let status = GetEventParameter(
    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
    MemoryLayout<EventHotKeyID>.size, nil, &id)
  guard status == noErr, id.signature == signature, let userData else {
    return OSStatus(eventNotHandledErr)
  }
  let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
  MainActor.assumeIsolated { center.pressed(id.id) }
  return noErr
}
