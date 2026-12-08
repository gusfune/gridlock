// AI-generated (Claude, Gridlock updates): Sparkle updates from the GitHub releases. Prompt: "adding
// sparkle and software updates based on the github repo, which is public and has releases there".
// Only official builds check. `scripts/release.sh` uploads the appcast with each release.
import Foundation
import Sparkle

/// The updater of an official build. Gridlock is a menu-bar app, so a scheduled update that would
/// open behind other windows shows as a menu row instead (a Sparkle gentle reminder).
@MainActor
final class Updater: NSObject, SPUStandardUserDriverDelegate {
  /// `true` while a scheduled update waits for the user to open it from the menu.
  private(set) var isUpdateWaiting = false
  private var controller: SPUStandardUpdaterController?

  /// `nil` in builds from source, so they never replace themselves with a release.
  static func makeIfOfficial() -> Updater? {
    guard isOfficialBuild else {
      return nil
    }
    let updater = Updater()
    updater.controller = SPUStandardUpdaterController(
      startingUpdater: true, updaterDelegate: nil, userDriverDelegate: updater)
    return updater
  }

  var automaticallyChecks: Bool {
    get { controller?.updater.automaticallyChecksForUpdates ?? false }
    set { controller?.updater.automaticallyChecksForUpdates = newValue }
  }

  /// Also shows a waiting update.
  func checkForUpdates() {
    controller?.checkForUpdates(nil)
  }

  // MARK: SPUStandardUserDriverDelegate

  nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

  /// Sparkle shows the update itself only when Gridlock is in front. Otherwise the menu row does.
  nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
    _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
  ) -> Bool {
    immediateFocus
  }

  nonisolated func standardUserDriverWillHandleShowingUpdate(
    _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
  ) {
    MainActor.assumeIsolated { isUpdateWaiting = !handleShowingUpdate && !state.userInitiated }
  }

  nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
    MainActor.assumeIsolated { isUpdateWaiting = false }
  }

  nonisolated func standardUserDriverWillFinishUpdateSession() {
    MainActor.assumeIsolated { isUpdateWaiting = false }
  }
}
