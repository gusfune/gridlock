import Testing

@testable import GridlockCore

@Test(arguments: [
  ("open /Users/jane doe/a.txt", "open [path]"),
  ("~/Documents/x", "[path]"),
  ("/Volumes/Disk/x", "[path]"),
  ("/private/var/folders/x", "[path]"),
  ("mail jane@example.com now", "mail [email] now"),
  ("a@b.io /Users/x y z@c.io", "[email] [path]"),
  ("Gridlock.AppController.start()", "Gridlock.AppController.start()"),
  ("", ""),
])
func redactRemovesPathsAndEmails(input: String, expected: String) {
  #expect(redact(input) == expected)
}

@Test func safeCrashTypeKeepsOnlyKnownTypes() {
  #expect(safeCrashType("EXC_BAD_ACCESS") == "EXC_BAD_ACCESS")
  #expect(safeCrashType("nsexception") == "nsexception")
  for type in ["JaneDoe", "jane.doe", "FailureForJaneDoe", "NSJaneDoeException", ""] {
    #expect(safeCrashType(type) == "[redacted]")
  }
}

@Test(arguments: [
  ("/System/Library/Frameworks/AppKit.framework/AppKit", true),
  ("/usr/lib/libobjc.A.dylib", true),
  ("/Applications/Gridlock.app/Contents/MacOS/Gridlock", true),
  ("/Applications/Gridlock.app-JaneDoe/private.dylib", false),
  ("/Users/x/JaneDoeSentinel.dylib", false),
  ("/Applications/Gridlock.app/../x.dylib", false),
])
func isApprovedImageChecksContainment(path: String, isApproved: Bool) {
  #expect(isApprovedImage(path: path, bundlePath: "/Applications/Gridlock.app") == isApproved)
}
