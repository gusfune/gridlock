// AI-generated (Claude, OmniWM comparison follow-up): the local control socket. NDJSON over a Unix
// domain socket, for scripts, status bars, and the Raycast extension.
import Darwin
import Dispatch
import Foundation

/// Serves `IPCRequest`s on a Unix domain socket. All work runs on the main queue.
///
/// Security: the socket file has mode 0600, and the server drops a peer whose user ID differs from
/// the user that runs Gridlock (`getpeereid`). A write that blocks for more than one second drops
/// the client, so a stuck subscriber cannot stall the app.
@MainActor
public final class SocketServer {
  /// Answers one request. `subscribe` is handled by the server and never reaches the handler.
  public typealias Handler = @MainActor (IPCRequest) -> IPCResponse

  public let path: String
  private let handler: Handler
  private var listener: Int32 = -1
  private var acceptSource: DispatchSourceRead?
  private var clients: [Int32: Client] = [:]
  /// The snapshot of the last state event, so an unchanged state sends nothing.
  private var lastBroadcast: StateSnapshot?

  private final class Client {
    let source: DispatchSourceRead
    var buffer = Data()
    var isSubscribed = false

    init(source: DispatchSourceRead) {
      self.source = source
    }
  }

  /// - Parameters:
  ///   - path: The socket file. An existing file at the path is replaced.
  ///   - handler: Answers command and state requests.
  public init(path: String, handler: @escaping Handler) {
    self.path = path
    self.handler = handler
  }

  /// The number of connected clients.
  public var clientCount: Int { clients.count }

  /// Creates the socket and starts to accept clients.
  ///
  /// - Throws: `IPCFailure` with the failed call and `errno` text.
  public func start() throws(IPCFailure) {
    guard listener < 0 else {
      return
    }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let capacity = MemoryLayout.size(ofValue: address.sun_path)
    guard path.utf8.count < capacity else {
      throw IPCFailure("socket path is longer than \(capacity - 1) bytes")
    }
    withUnsafeMutableBytes(of: &address.sun_path) { buffer in
      buffer.copyBytes(from: path.utf8)
      buffer[path.utf8.count] = 0
    }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else {
      throw failure("socket")
    }
    unlink(path)
    let isBound = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
      }
    }
    guard isBound, chmod(path, 0o600) == 0, listen(fd, 8) == 0 else {
      let error = failure("bind")
      close(fd)
      unlink(path)
      throw error
    }
    _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
    listener = fd
    let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
    source.setEventHandler { [weak self] in
      MainActor.assumeIsolated { self?.acceptClients() }
    }
    source.setCancelHandler { close(fd) }
    source.resume()
    acceptSource = source
  }

  /// Closes every client and removes the socket file.
  public func stop() {
    for fd in Array(clients.keys) {
      drop(fd)
    }
    acceptSource?.cancel()
    acceptSource = nil
    if listener >= 0 {
      unlink(path)
    }
    listener = -1
    lastBroadcast = nil
  }

  /// Sends a state event to every subscriber when `snapshot` differs from the last one sent.
  public func broadcast(_ snapshot: StateSnapshot) {
    guard snapshot != lastBroadcast, clients.values.contains(where: \.isSubscribed) else {
      return
    }
    lastBroadcast = snapshot
    let line = IPCResponse.stateEvent(snapshot).encoded()
    for (fd, client) in clients where client.isSubscribed {
      send(line, to: fd)
    }
  }

  private func acceptClients() {
    while true {
      let fd = accept(listener, nil, nil)
      guard fd >= 0 else {
        return
      }
      var uid: uid_t = 0
      var gid: gid_t = 0
      guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else {
        close(fd)
        continue
      }
      var on: Int32 = 1
      setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
      var timeout = timeval(tv_sec: 1, tv_usec: 0)
      setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
      // The listener is non-blocking, and an accepted socket inherits that. Reads run only when data
      // waits, and writes block up to the send timeout.
      _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK)
      let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
      source.setEventHandler { [weak self] in
        MainActor.assumeIsolated { self?.read(fd) }
      }
      source.setCancelHandler { close(fd) }
      clients[fd] = Client(source: source)
      source.resume()
    }
  }

  private func read(_ fd: Int32) {
    guard let client = clients[fd] else {
      return
    }
    var chunk = [UInt8](repeating: 0, count: 4096)
    let count = Darwin.read(fd, &chunk, chunk.count)
    guard count > 0 else {
      drop(fd)
      return
    }
    client.buffer.append(contentsOf: chunk[0..<count])
    while let newline = client.buffer.firstIndex(of: 0x0A) {
      let line = client.buffer[client.buffer.startIndex..<newline]
      client.buffer = Data(client.buffer[(newline + 1)...])
      guard clients[fd] != nil else {
        return
      }
      if !line.isEmpty {
        respond(to: Data(line), from: fd, client: client)
      }
    }
    if client.buffer.count > maxRequestLength {
      drop(fd)
    }
  }

  private func respond(to line: Data, from fd: Int32, client: Client) {
    let response: IPCResponse
    switch parseRequest(line) {
    case .success(.subscribe):
      client.isSubscribed = true
      response = .success
    case .success(let request):
      response = handler(request)
    case .failure(let failure):
      response = .failure(failure)
    }
    send(response.encoded(), to: fd)
  }

  private func send(_ data: Data, to fd: Int32) {
    let isSent = data.withUnsafeBytes { buffer in
      var offset = 0
      while offset < buffer.count {
        let written = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
        guard written > 0 else {
          return false
        }
        offset += written
      }
      return true
    }
    if !isSent {
      drop(fd)
    }
  }

  private func drop(_ fd: Int32) {
    clients.removeValue(forKey: fd)?.source.cancel()
  }

  private func failure(_ call: String) -> IPCFailure {
    IPCFailure("\(call) failed: \(String(cString: strerror(errno)))")
  }
}
