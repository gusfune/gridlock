// AI-generated (Claude, Gridlock M10): keeps `gridlock.toml` and its iCloud Drive copy the same.
// Prompt: "create a reader for toml to iCloud, if they diverge, override with one (prompt the user
// which one to use)".
import AppKit
import GridlockConfig

/// Syncs `~/.config/gridlock/gridlock.toml` with `iCloud Drive/Gridlock/gridlock.toml` (PLAN.md "M10").
///
/// Gridlock reads only the local file, so `ConfigLoader` does not change. At launch, at wake, after a
/// local change, and when the iCloud folder changes, this class copies the copy that changed to the
/// other side, and asks the user when both changed. Gridlock is not sandboxed, so iCloud Drive needs
/// no entitlement.
@MainActor
final class CloudConfigSync {
  enum Status: Equatable {
    case off
    case synced
    /// iCloud has the file, but this Mac does not have its content yet.
    case downloading
    /// iCloud Drive is off on this Mac.
    case unavailable
    case failed(String)
  }

  /// UserDefaults key. Per Mac: a synced choice cannot tell a Mac where to find it.
  static let enabledKey = "iCloudConfigSync"
  /// UserDefaults key: the content of the last sync. The copy that still equals it did not change.
  private static let baseKey = "iCloudConfigSyncBase"
  private static let driveURL = FileManager.default.homeDirectoryForCurrentUser.appending(
    path: "Library/Mobile Documents/com~apple~CloudDocs")
  static let cloudURL = driveURL.appending(path: "Gridlock/gridlock.toml")
  /// iCloud Drive puts this file in place of one whose content is not on this Mac.
  private static let placeholderURL = cloudURL.deletingLastPathComponent().appending(
    path: ".gridlock.toml.icloud")

  private(set) var status = Status.off
  private var localDate: Date?
  private var cloudDate: Date?
  /// Watches the iCloud folder. iCloud replaces a file with a rename, which is a write to the folder.
  private var folderWatch: DispatchSourceFileSystemObject?

  var isEnabled: Bool {
    UserDefaults.standard.bool(forKey: Self.enabledKey)
  }

  /// `true` when iCloud Drive is on. Its folder exists only then.
  static var isAvailable: Bool {
    FileManager.default.fileExists(atPath: driveURL.path)
  }

  /// Syncs now and at each wake. The caller calls `sync()` after a local change.
  func start() {
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.sync(force: true) }
    }
    sync(force: true)
  }

  /// Turning sync off forgets the last sync, so turning it on again asks when the copies differ.
  func setEnabled(_ isOn: Bool) {
    UserDefaults.standard.set(isOn, forKey: Self.enabledKey)
    if !isOn {
      UserDefaults.standard.removeObject(forKey: Self.baseKey)
    }
    gridlockLog("config: iCloud sync \(isOn ? "on" : "off")")
    sync(force: true)
  }

  /// Compares the copies when a modification date changed, or always with `force`. `ConfigLoader`
  /// sees a new local file on its next poll.
  func sync(force: Bool = false) {
    guard isEnabled else {
      stopWatching()
      status = .off
      return
    }
    guard Self.isAvailable else {
      stopWatching()
      status = .unavailable
      return
    }
    watchFolder()
    let localDate = modificationDate(of: ConfigLoader.url)
    let cloudDate = modificationDate(of: Self.cloudURL)
    guard force || status != .synced || localDate != self.localDate || cloudDate != self.cloudDate else {
      return
    }
    // A missing iCloud file would otherwise look deleted, and the local copy would replace it.
    if FileManager.default.fileExists(atPath: Self.placeholderURL.path) {
      status = .downloading
      do {
        try FileManager.default.startDownloadingUbiquitousItem(at: Self.cloudURL)
      } catch {
        gridlockLog("config: cannot download the iCloud copy: \(error)")
      }
      return
    }
    do {
      try reconcile(localDate: localDate, cloudDate: cloudDate)
      status = .synced
    } catch {
      status = .failed("\(error)")
      gridlockLog("config: iCloud sync failed: \(error)")
    }
    self.localDate = modificationDate(of: ConfigLoader.url)
    self.cloudDate = modificationDate(of: Self.cloudURL)
  }

  /// Starts the folder watch when it is not running. The folder must exist to be watched.
  private func watchFolder() {
    guard folderWatch == nil else {
      return
    }
    let folder = Self.cloudURL.deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let descriptor = open(folder.path, O_EVTONLY)
    guard descriptor >= 0 else {
      gridlockLog("config: cannot watch \(folder.path)")
      return
    }
    let source = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
    source.setEventHandler { [weak self] in
      MainActor.assumeIsolated {
        // A moved or deleted folder ends this watch. The next sync watches the new folder.
        if source.data.contains(.rename) || source.data.contains(.delete) {
          self?.stopWatching()
        }
        self?.sync()
      }
    }
    source.setCancelHandler {
      close(descriptor)
    }
    source.resume()
    folderWatch = source
  }

  private func stopWatching() {
    folderWatch?.cancel()
    folderWatch = nil
  }

  private func reconcile(localDate: Date?, cloudDate: Date?) throws {
    let local = try? String(contentsOf: ConfigLoader.url, encoding: .utf8)
    let cloud = try readCloud()
    let defaults = UserDefaults.standard
    let winner: String?
    switch configSyncAction(local: local, cloud: cloud, base: defaults.string(forKey: Self.baseKey)) {
    case .none:
      winner = local ?? cloud
    case .copyToCloud:
      winner = local
    case .copyToLocal:
      winner = cloud
    case .ask:
      winner = keepsLocal(localDate: localDate, cloudDate: cloudDate) ? local : cloud
    }
    guard let winner else {
      defaults.removeObject(forKey: Self.baseKey)
      return
    }
    if local != winner {
      try FileManager.default.createDirectory(
        at: ConfigLoader.url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try winner.write(to: ConfigLoader.url, atomically: true, encoding: .utf8)
      gridlockLog("config: iCloud copy replaced \(ConfigLoader.url.path)")
    }
    if cloud != winner {
      try writeCloud(winner)
      gridlockLog("config: this Mac's copy replaced \(Self.cloudURL.path)")
    }
    defaults.set(winner, forKey: Self.baseKey)
  }

  /// Asks which copy wins. Returns `true` for this Mac's copy.
  private func keepsLocal(localDate: Date?, cloudDate: Date?) -> Bool {
    let changed = { (date: Date?) in date?.formatted(date: .abbreviated, time: .shortened) ?? "unknown" }
    let alert = NSAlert()
    alert.messageText = "gridlock.toml is different on this Mac and in iCloud"
    alert.informativeText = """
      Both copies changed since the last sync. Gridlock keeps the copy you pick and replaces the \
      other one. The iCloud copy goes to every Mac that syncs.

      This Mac: changed \(changed(localDate))
      iCloud: changed \(changed(cloudDate))
      """
    alert.addButton(withTitle: "Keep iCloud Copy")
    alert.addButton(withTitle: "Keep This Mac's Copy")
    NSApp.activate()
    let keepsLocal = alert.runModal() == .alertSecondButtonReturn
    gridlockLog("config: copies differed, user kept \(keepsLocal ? "this Mac's" : "the iCloud") copy")
    return keepsLocal
  }

  // Coordinated access, so iCloud never uploads or replaces a half-written file.

  private func readCloud() throws -> String? {
    var text: String?
    var coordinationError: NSError?
    NSFileCoordinator().coordinate(readingItemAt: Self.cloudURL, options: [], error: &coordinationError) {
      text = try? String(contentsOf: $0, encoding: .utf8)
    }
    if let coordinationError {
      throw coordinationError
    }
    return text
  }

  private func writeCloud(_ text: String) throws {
    try FileManager.default.createDirectory(
      at: Self.cloudURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    var writeError: Error?
    var coordinationError: NSError?
    NSFileCoordinator().coordinate(
      writingItemAt: Self.cloudURL, options: .forReplacing, error: &coordinationError
    ) { url in
      do {
        try text.write(to: url, atomically: true, encoding: .utf8)
      } catch {
        writeError = error
      }
    }
    if let error = coordinationError ?? writeError {
      throw error
    }
  }
}
