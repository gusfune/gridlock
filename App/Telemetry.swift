// AI-generated (Claude, Gridlock telemetry): opt-in, anonymous Sentry crash reports. Prompt: "add a
// screen during onboard to opt in for telemetry, no private information will be sent ... waive all
// pii, make that clear ... make sure you anonymise data so in case we receive anything we can at
// least waive it". Only crashes and uncaught exceptions are sent, and `scrub` keeps an allowlist of
// fields from each one.
import Foundation
import GridlockCore
import Sentry

/// UserDefaults key. Off by default; the Welcome page and Settings > Behaviour write it.
private let telemetryKey = "telemetryEnabled"

/// Client DSNs are public: they only allow sending events to the project.
private let sentryDSN =
  "https://04e33104a6949cdf5c58c9e8e43cc177@o4512565796536320.ingest.de.sentry.io/4512565802172496"

private let sentryCacheURL = FileManager.default.homeDirectoryForCurrentUser
  .appending(path: "Library/Caches/com.duckrubberduck.gridlock/sentry")

extension Notification.Name {
  /// Posted after the telemetry setting changes, so every window that shows it can follow.
  static let telemetryChanged = Notification.Name("com.duckrubberduck.gridlock.telemetryChanged")
}

/// True only in builds made by `scripts/release.sh`. Their binary UUIDs are the same for every user,
/// so they cannot link reports to one Mac. Builds from source never send reports.
let isOfficialBuild = Bundle.main.object(forInfoDictionaryKey: "GridlockOfficialBuild") as? String == "YES"

var isTelemetryEnabled: Bool {
  UserDefaults.standard.bool(forKey: telemetryKey)
}

/// Starts Sentry when the user opted in. Otherwise deletes reports left from before an opt out.
@MainActor
func startTelemetry() {
  guard isOfficialBuild else {
    return
  }
  if isTelemetryEnabled {
    startSentry()
  } else {
    _ = deleteSentryCache()
  }
}

/// Writes the setting. An opt out takes full effect at the next launch: the SDK stays loaded, and
/// `scrub` drops every new event. `SentrySDK.close()` would flush queued envelopes without calling
/// `beforeSend`, and deleting the cache under a running transport can send them, so neither happens.
@MainActor
func setTelemetry(_ isOn: Bool) {
  defer { NotificationCenter.default.post(name: .telemetryChanged, object: nil) }
  guard isOn, isOfficialBuild, !SentrySDK.isEnabled else {
    UserDefaults.standard.set(isOn, forKey: telemetryKey)
    return
  }
  // The key was off at launch, so anything in the cache predates an opt out.
  guard deleteSentryCache() else {
    return
  }
  UserDefaults.standard.set(true, forKey: telemetryKey)
  startSentry()
}

@MainActor
private func startSentry() {
  SentrySDK.start { options in
    options.dsn = sentryDSN
    #if DEBUG
      options.debug = true
    #endif
    options.sendDefaultPii = false
    options.enableAutoSessionTracking = false
    options.enableAppHangTracking = false
    options.enableCaptureFailedRequests = false
    options.enableAutoBreadcrumbTracking = false
    options.enableNetworkBreadcrumbs = false
    options.sendClientReports = false
    // Off by default on macOS; without it an uncaught exception in an AppKit callback is lost.
    options.enableUncaughtNSExceptionReporting = true
    options.cacheDirectoryPath = sentryCacheURL.path(percentEncoded: false)
    options.beforeSend = scrub
  }
}

/// Returns false when the directory exists and cannot be deleted. A missing directory is normal.
@MainActor
private func deleteSentryCache() -> Bool {
  let path = sentryCacheURL.path(percentEncoded: false)
  guard FileManager.default.fileExists(atPath: path) else {
    return true
  }
  do {
    try FileManager.default.removeItem(at: sentryCacheURL)
    return true
  } catch {
    gridlockLog("gridlock: cannot delete the crash report cache: \(error.localizedDescription)")
    return false
  }
}

private let keptContext: [String: Set<String>] = [
  "os": ["name", "version", "build"],
  "device": ["model", "arch", "family"],
  "app": ["app_identifier", "app_version", "app_build"],
]

private let bundlePath = Bundle.main.bundlePath

/// The `beforeSend` hook. Sentry calls it synchronously, possibly off the main thread, so it
/// touches no main-actor state. It changes the event in place, because the SDK reads internal crash
/// state from the same object after the hook.
func scrub(_ event: Sentry.Event) -> Sentry.Event? {
  guard isTelemetryEnabled else {
    return nil
  }
  // No identifier: `user` holds the installation ID by default.
  event.user = nil
  event.serverName = nil
  event.message = nil
  event.error = nil
  event.logger = nil
  event.breadcrumbs = nil
  event.extra = nil
  event.tags = nil
  event.request = nil
  event.fingerprint = nil
  event.transaction = nil
  event.modules = nil
  event.stacktrace = nil
  event.context = event.context.map { context in
    keptContext.reduce(into: [String: [String: Any]]()) { kept, entry in
      let values = (context[entry.key] ?? [:]).filter { entry.value.contains($0.key) }
        .mapValues { value -> Any in (value as? String).map(redact) ?? value }
      if !values.isEmpty {
        kept[entry.key] = values
      }
    }
  }
  for exception in event.exceptions ?? [] {
    exception.value = nil
    exception.type = safeCrashType(exception.type ?? "")
    exception.module = nil
    if let mechanism = exception.mechanism {
      let kept = Mechanism(type: safeCrashType(mechanism.type))
      kept.handled = mechanism.handled
      kept.synthetic = mechanism.synthetic
      exception.mechanism = kept
    }
    exception.stacktrace = exception.stacktrace.map(scrubStacktrace)
  }
  for thread in event.threads ?? [] {
    thread.name = nil
    thread.isMain = nil
    thread.stacktrace = thread.stacktrace.map(scrubStacktrace)
  }
  event.debugMeta = event.debugMeta?.compactMap { image in
    guard let path = image.codeFile, isApprovedImage(path: path, bundlePath: bundlePath) else {
      return nil
    }
    let kept = DebugMeta()
    kept.debugID = image.debugID
    kept.type = image.type
    kept.imageAddress = image.imageAddress
    kept.imageSize = image.imageSize
    kept.imageVmAddress = image.imageVmAddress
    kept.codeFile = redact((path as NSString).lastPathComponent)
    return kept
  }
  return event
}

/// Keeps only the frames, without registers. Frames of images outside macOS and the app bundle keep
/// only the instruction address, which ASLR changes on every launch.
private func scrubStacktrace(_ stacktrace: SentryStacktrace) -> SentryStacktrace {
  let frames = stacktrace.frames.map { frame -> Frame in
    let kept = Frame()
    kept.instructionAddress = frame.instructionAddress
    kept.inApp = frame.inApp
    guard let path = frame.package, isApprovedImage(path: path, bundlePath: bundlePath) else {
      kept.package = "[image]"
      return kept
    }
    kept.package = redact((path as NSString).lastPathComponent)
    kept.symbolAddress = frame.symbolAddress
    kept.imageAddress = frame.imageAddress
    kept.function = frame.function.map(redact)
    return kept
  }
  return SentryStacktrace(frames: frames, registers: [:])
}

/// The privacy statement. The Welcome page and the README use the same words.
let telemetryPromise =
  "Gridlock never puts personal data in a crash report. Reports hold no name, none of your file "
  + "names or paths, no window titles, and no ID that links two reports to the same Mac. Sentry, "
  + "which receives the reports, is set not to store IP addresses."

let telemetryTiming =
  "Turning it off stops new reports at once. Reports made before can still send until Gridlock "
  + "quits; the next launch deletes them."

let officialBuildsOnly = "Only official releases send crash reports."
