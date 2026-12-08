// AI-generated (Claude, Gridlock telemetry): string rules that keep personal data out of crash
// reports. Prompt: "waive all pii ... make sure you anonymise data so in case we receive anything we
// can at least waive it". The app's Sentry scrubber applies them to every string it keeps.
import Foundation

/// Replaces each email address with `[email]`, then everything from the first home, volume, or
/// temporary path prefix to the end with `[path]`. A path can hold spaces and has no reliable end,
/// so the rest of the string goes with it.
public func redact(_ text: String) -> String {
  let withoutEmails = text.replacingOccurrences(
    of: "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}", with: "[email]",
    options: .regularExpression)
  let prefixes = ["/Users/", "/Volumes/", "/private/var/", "~/"]
  let firstPath = prefixes.compactMap { withoutEmails.range(of: $0)?.lowerBound }.min()
  guard let firstPath else {
    return withoutEmails
  }
  return withoutEmails[..<firstPath] + "[path]"
}

/// Exception and mechanism types that name code, never people: mach exceptions, signals, the
/// Foundation and AppKit exception names, and the Sentry fallback labels.
private let knownCrashTypes: Set<String> = [
  "EXC_BAD_ACCESS", "EXC_BAD_INSTRUCTION", "EXC_ARITHMETIC", "EXC_BREAKPOINT", "EXC_CRASH",
  "EXC_GUARD", "EXC_RESOURCE", "SIGABRT", "SIGSEGV", "SIGBUS", "SIGILL", "SIGTRAP", "SIGFPE",
  "SIGKILL", "NSInvalidArgumentException", "NSRangeException", "NSGenericException",
  "NSInternalInconsistencyException", "NSMallocException", "NSObjectInaccessibleException",
  "NSObjectNotAvailableException", "NSUndefinedKeyException", "NSInvalidArchiveOperationException",
  "NSInvalidUnarchiveOperationException", "NSFileHandleOperationException", "NSImageCacheException",
  "NSWindowServerCommunicationException", "C++ Exception", "Mach Exception", "Signal Exception",
  "Unknown Exception", "mach", "signal", "nsexception", "cpp_exception",
]

/// Keeps a known exception or mechanism type. Any other value can be app-defined text, so it
/// becomes `[redacted]`.
public func safeCrashType(_ type: String) -> String {
  knownCrashTypes.contains(type) ? type : "[redacted]"
}

/// True for macOS images and images inside the app bundle. Their build UUIDs are the same on every
/// Mac with that build, so they cannot link reports to one Mac.
public func isApprovedImage(path: String, bundlePath: String) -> Bool {
  let image = (path as NSString).standardizingPath
  let bundle = (bundlePath as NSString).standardizingPath + "/"
  return image.hasPrefix("/System/") || image.hasPrefix("/usr/lib/") || image.hasPrefix(bundle)
}
