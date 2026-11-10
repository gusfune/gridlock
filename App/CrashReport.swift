// AI-generated (Claude): logs the crashes of earlier runs at launch. Prompt context: a Space count
// change recursed until the stack overflowed, and nothing in gridlock.log showed it.
import Foundation

/// Exists while Gridlock runs. A launch that finds it knows the last run did not quit in order.
private let runMarkerURL = logURL.deletingLastPathComponent().appending(path: "running")
/// Where macOS writes the crash reports of the user's apps.
private let reportsURL = FileManager.default.homeDirectoryForCurrentUser
  .appending(path: "Library/Logs/DiagnosticReports")
/// The time of the last scan. Reports from before it were logged already.
private let lastScanKey = "lastCrashReportScan"
/// The first scan looks back this far, so the log shows the crashes from before this feature.
private let firstScanWindow: TimeInterval = 7 * 24 * 60 * 60

/// Logs an unclean end of the last run and one line per new Gridlock crash report, then marks this
/// run as started. Call once at launch, before anything that can crash.
@MainActor
func logPreviousCrashes() {
  let manager = FileManager.default
  if manager.fileExists(atPath: runMarkerURL.path) {
    gridlockLog("crash: the last run did not quit in order (crash, force quit, or power loss)")
  }
  manager.createFile(atPath: runMarkerURL.path, contents: nil)

  let defaults = UserDefaults.standard
  let since =
    defaults.object(forKey: lastScanKey) as? Date ?? Date.now.addingTimeInterval(-firstScanWindow)
  defaults.set(Date.now, forKey: lastScanKey)
  for report in crashReports(since: since) {
    gridlockLog("crash: \(report.lastPathComponent): \(summary(of: report))")
  }
}

/// Removes the run marker. Call when Gridlock quits in order.
func markCleanQuit() {
  try? FileManager.default.removeItem(at: runMarkerURL)
}

/// The Gridlock crash reports written after `date`, oldest first.
private func crashReports(since date: Date) -> [URL] {
  let files =
    (try? FileManager.default.contentsOfDirectory(
      at: reportsURL, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
  let dated: [(url: URL, date: Date)] = files.compactMap { url in
    guard url.lastPathComponent.hasPrefix("Gridlock-"), url.pathExtension == "ips",
      let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        .contentModificationDate,
      modified > date
    else {
      return nil
    }
    return (url, modified)
  }
  return dated.sorted { $0.date < $1.date }.map(\.url)
}

/// The parts of an `.ips` crash report body that name the cause.
private struct CrashBody: Decodable {
  struct Exception: Decodable {
    let type: String?
    let signal: String?
    let message: String?
  }

  struct Frame: Decodable {
    let imageIndex: Int
    let symbol: String?
    let sourceFile: String?
    let sourceLine: Int?
  }

  struct Recursion: Decodable {
    let depth: Int
    let keyFrame: Frame
  }

  struct Thread: Decodable {
    let frames: [Frame]
    let recursionInfoArray: [Recursion]?
  }

  struct Image: Decodable {
    let name: String?
  }

  let exception: Exception?
  let faultingThread: Int?
  let threads: [Thread]
  let usedImages: [Image]
}

/// One line with the exception, the recursion if any, and the top Gridlock frame of the crashed
/// thread.
private func summary(of report: URL) -> String {
  // An `.ips` file is one JSON header line, then the JSON body.
  guard let text = try? String(contentsOf: report, encoding: .utf8),
    let newline = text.firstIndex(of: "\n"),
    let body = try? JSONDecoder().decode(CrashBody.self, from: Data(text[newline...].utf8))
  else {
    return "unreadable report"
  }
  let exception = [body.exception?.type, body.exception?.signal, body.exception?.message]
    .compactMap { $0 }.joined(separator: " ")
  var parts = [exception.isEmpty ? "unknown exception" : exception]
  let index = body.faultingThread ?? 0
  guard body.threads.indices.contains(index) else {
    return parts.joined(separator: "; ")
  }
  let thread = body.threads[index]
  let describe = { (frame: CrashBody.Frame) -> String in
    let place = frame.sourceFile.map { file in "\(file):\(frame.sourceLine ?? 0)" } ?? "?"
    return "\(frame.symbol ?? "?") (\(place))"
  }
  for recursion in thread.recursionInfoArray ?? [] {
    parts.append("recursion \(recursion.depth) deep at \(describe(recursion.keyFrame))")
  }
  let isOwn = { (frame: CrashBody.Frame) in
    body.usedImages.indices.contains(frame.imageIndex)
      && body.usedImages[frame.imageIndex].name == "Gridlock"
  }
  if let frame = thread.frames.first(where: isOwn) {
    parts.append("top Gridlock frame \(describe(frame))")
  }
  return parts.joined(separator: "; ")
}
