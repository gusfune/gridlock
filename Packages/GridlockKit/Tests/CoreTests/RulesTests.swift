import Testing

@testable import GridlockCore

@Suite("Rules")
struct RulesTests {
  @Test("the first matching rule wins")
  func firstMatch() throws {
    let rules = [
      try Rule(app: "com.apple.Terminal", title: "^ssh ", target: .cell(workspace: "ops", cell: "remote")),
      try Rule(app: "com.apple.Terminal", target: .cell(workspace: nil, cell: "code")),
    ]
    #expect(
      matchRule(rules, bundleID: "com.apple.Terminal", title: "ssh prod-1")
        == .cell(workspace: "ops", cell: "remote"))
    #expect(
      matchRule(rules, bundleID: "com.apple.Terminal", title: "zsh") == .cell(workspace: nil, cell: "code"))
    #expect(matchRule(rules, bundleID: "com.apple.Safari", title: "ssh prod-1") == nil)
  }

  @Test("the title pattern matches anywhere unless anchored")
  func unanchored() throws {
    let rule = try Rule(app: "x", title: "Inbox", target: .float)
    #expect(rule.matches(bundleID: "x", title: "Mail — Inbox (3)"))
    #expect(!rule.matches(bundleID: "x", title: "Mail — Sent"))
  }

  @Test("an invalid title pattern throws")
  func invalidPattern() {
    #expect(throws: RuleError.invalidTitlePattern("([")) {
      try Rule(app: "x", title: "([", target: .float)
    }
  }
}
