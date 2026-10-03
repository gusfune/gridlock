// AI-generated (Claude, Gridlock M0 spike): Accessibility permission check.
import ApplicationServices

/// Reports whether this process has the Accessibility grant.
///
/// - Parameter prompt: When `true` and the grant is missing, macOS shows its permission prompt.
/// - Returns: `true` when the process is trusted.
public func isAccessibilityTrusted(prompt: Bool) -> Bool {
  // Literal value of `kAXTrustedCheckOptionPrompt`. The imported global is a mutable C var,
  // which Swift 6 strict concurrency rejects.
  AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": prompt] as CFDictionary)
}
