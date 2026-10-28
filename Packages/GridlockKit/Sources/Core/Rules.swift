// AI-generated (Claude, Gridlock M1 Core): app rules that pick a home cell or float.
import Foundation

/// Where a rule sends a matching window.
public enum RuleTarget: Sendable, Hashable {
  /// A home cell. With no workspace, the first workspace that has the cell is used,
  /// starting with the focused workspace.
  case cell(workspace: String?, cell: CellID)
  /// Gridlock leaves the window alone.
  case float
  /// The window goes to the scratchpad, hidden.
  case scratchpad
}

/// A rule error, raised when the config is loaded.
public enum RuleError: Error, Equatable {
  case invalidTitlePattern(String)
}

/// Matches windows by bundle ID and an optional title regular expression.
public struct Rule: Sendable, Hashable {
  public let app: String
  public let titlePattern: String?
  public let target: RuleTarget
  private let titleRegex: NSRegularExpression?

  /// - Parameters:
  ///   - app: The bundle ID, matched exactly.
  ///   - title: A regular expression searched anywhere in the window title. Anchor it with `^`/`$`.
  ///   - target: The home cell or `float`.
  /// - Throws: `RuleError.invalidTitlePattern` when `title` does not compile.
  public init(app: String, title: String? = nil, target: RuleTarget) throws(RuleError) {
    self.app = app
    self.titlePattern = title
    self.target = target
    guard let title else {
      titleRegex = nil
      return
    }
    do {
      titleRegex = try NSRegularExpression(pattern: title)
    } catch {
      throw .invalidTitlePattern(title)
    }
  }

  /// Returns `true` when the rule applies to a window of `bundleID` with `title`.
  public func matches(bundleID: String, title: String) -> Bool {
    guard bundleID == app else {
      return false
    }
    guard let titleRegex else {
      return true
    }
    return titleRegex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)) != nil
  }

  public static func == (lhs: Rule, rhs: Rule) -> Bool {
    lhs.app == rhs.app && lhs.titlePattern == rhs.titlePattern && lhs.target == rhs.target
  }

  /// The compiled regular expression follows from `titlePattern`, so it is left out.
  public func hash(into hasher: inout Hasher) {
    hasher.combine(app)
    hasher.combine(titlePattern)
    hasher.combine(target)
  }
}

/// Returns the target of the first rule that matches, in config order.
public func matchRule(_ rules: [Rule], bundleID: String, title: String) -> RuleTarget? {
  rules.first { $0.matches(bundleID: bundleID, title: title) }?.target
}
