import Testing

@testable import GridlockConfig

@Suite("iCloud config sync")
struct ConfigSyncTests {
  @Test("equal copies or no copies need nothing")
  func nothing() {
    #expect(configSyncAction(local: nil, cloud: nil, base: nil) == .none)
    #expect(configSyncAction(local: "a", cloud: "a", base: nil) == .none)
    #expect(configSyncAction(local: "a", cloud: "a", base: "b") == .none)
  }

  @Test("a missing copy comes from the other one")
  func missing() {
    #expect(configSyncAction(local: "a", cloud: nil, base: nil) == .copyToCloud)
    #expect(configSyncAction(local: nil, cloud: "a", base: "a") == .copyToLocal)
  }

  @Test("the copy that changed since the last sync wins")
  func oneSideChanged() {
    #expect(configSyncAction(local: "new", cloud: "old", base: "old") == .copyToCloud)
    #expect(configSyncAction(local: "old", cloud: "new", base: "old") == .copyToLocal)
  }

  @Test("both copies changed, or no sync yet, asks the user")
  func diverged() {
    #expect(configSyncAction(local: "a", cloud: "b", base: "old") == .ask)
    #expect(configSyncAction(local: "a", cloud: "b", base: nil) == .ask)
  }
}
