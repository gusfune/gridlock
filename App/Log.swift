// AI-generated (Claude, Gridlock M2): log sink for engine decisions.
import Foundation
import os

private let logger = Logger(subsystem: "com.duckrubberduck.gridlock", category: "engine")

/// The log file. Engine decisions go here so they can be read after a manual session.
let logURL = FileManager.default.homeDirectoryForCurrentUser
  .appending(path: "Library/Logs/Gridlock/gridlock.log")

/// Writes one line to the unified log and to `logURL`.
@MainActor
func gridlockLog(_ message: String) {
  logger.info("\(message, privacy: .public)")
  let line = "\(Date.now.formatted(.iso8601)) \(message)\n"
  let manager = FileManager.default
  if !manager.fileExists(atPath: logURL.path) {
    try? manager.createDirectory(
      at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    manager.createFile(atPath: logURL.path, contents: nil)
  }
  guard let handle = try? FileHandle(forWritingTo: logURL) else {
    logger.error("cannot open \(logURL.path, privacy: .public)")
    return
  }
  defer { try? handle.close() }
  _ = try? handle.seekToEnd()
  try? handle.write(contentsOf: Data(line.utf8))
}
