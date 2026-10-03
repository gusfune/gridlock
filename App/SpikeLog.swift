// AI-generated (Claude, Gridlock M0 spike): log sink for probe results.
import Foundation
import os

private let logger = Logger(subsystem: "dev.gridlock.Gridlock", category: "spike")

/// The spike log file. Probe results go here so they can be read after a manual session.
let spikeLogURL = FileManager.default.homeDirectoryForCurrentUser
  .appending(path: "Library/Logs/Gridlock/spike.log")

/// Writes one line to the unified log and to `spikeLogURL`.
@MainActor
func spikeLog(_ message: String) {
  logger.info("\(message, privacy: .public)")
  let line = "\(Date.now.formatted(.iso8601)) \(message)\n"
  let manager = FileManager.default
  if !manager.fileExists(atPath: spikeLogURL.path) {
    try? manager.createDirectory(
      at: spikeLogURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    manager.createFile(atPath: spikeLogURL.path, contents: nil)
  }
  guard let handle = try? FileHandle(forWritingTo: spikeLogURL) else {
    logger.error("cannot open \(spikeLogURL.path, privacy: .public)")
    return
  }
  defer { try? handle.close() }
  _ = try? handle.seekToEnd()
  try? handle.write(contentsOf: Data(line.utf8))
}
