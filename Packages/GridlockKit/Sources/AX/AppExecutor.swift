// AI-generated (Claude, Gridlock M2): one serial queue per app for blocking AX calls.
import Dispatch

/// Runs the AX calls for one app in order, off the main thread.
///
/// AX calls are synchronous IPC. A hung app blocks its own queue until the messaging timeout,
/// and other apps and the main thread keep running. AeroSpace uses the same pattern.
public final class AppExecutor: Sendable {
  private let queue: DispatchQueue

  /// - Parameter pid: The app process. Used only in the queue label.
  public init(pid: Int32) {
    queue = DispatchQueue(label: "com.duckrubberduck.gridlock.ax.\(pid)", qos: .userInteractive)
  }

  /// Runs `work` on the app queue, then `then` on the main thread with the result.
  ///
  /// Results reach the main thread in the order the work was submitted.
  public func run<T: Sendable>(
    _ work: @escaping @Sendable () -> T,
    then: @escaping @MainActor @Sendable (T) -> Void
  ) {
    queue.async {
      let result = work()
      DispatchQueue.main.async {
        MainActor.assumeIsolated { then(result) }
      }
    }
  }
}
