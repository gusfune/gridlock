import CoreGraphics
import Darwin
import Foundation
import Testing

@testable import GridlockCore
@testable import GridlockIPC

@Suite("IPC protocol")
struct ProtocolTests {
  @Test("parses the three request forms and rejects the rest")
  func requests() {
    let parse = { (text: String) in parseRequest(Data(text.utf8)) }
    #expect(parse(#"{"command":"move:left"}"#) == .success(.command("move:left")))
    #expect(parse(#"{"query":"state"}"#) == .success(.state))
    #expect(parse(#"{"subscribe":true}"#) == .success(.subscribe))
    #expect(parse(#"{"query":"windows"}"#) == .failure(IPCFailure("unknown query \"windows\"")))
    #expect(parse("nope") == .failure(IPCFailure("request is not a JSON object")))
    #expect(
      parse(#"{"command":"x","subscribe":true}"#)
        == .failure(IPCFailure("a request has one of \"command\", \"query\", or \"subscribe\": true")))
  }

  @Test("a response is one line of compact JSON without null fields")
  func encoding() {
    #expect(String(decoding: IPCResponse.success.encoded(), as: UTF8.self) == "{\"ok\":true}\n")
    #expect(
      String(decoding: IPCResponse.failure(IPCFailure("bad")).encoded(), as: UTF8.self)
        == "{\"error\":\"bad\",\"ok\":false}\n")
  }

  @Test("the snapshot lists cells, then floating and scratchpad windows")
  func snapshot() throws {
    var state = State(
      settings: FrameSettings(gap: 0, headerHeight: 0),
      displays: [Display(id: "main", frame: CGRect(x: 0, y: 0, width: 100, height: 100))],
      workspaces: [
        Workspace(
          name: "dev", display: "main", layout: try parseLayout("h(cell:a, cell:b)"), tabbedCells: ["a"])
      ],
      rules: [])
    let info = { (id: WindowID) in
      WindowInfo(
        id: id, bundleID: "app\(id)", title: "w\(id)", role: "AXWindow", subrole: "AXStandardWindow",
        hasZoomButton: true)
    }
    for event: Event in [
      .windowAppeared(info(1)), .windowAppeared(info(2)), .windowFocused(2), .moveToScratchpad,
    ] {
      state = reduce(state, event).0
    }
    let snapshot = StateSnapshot(state, info: { $0 == 9 ? nil : info($0) })
    #expect(snapshot.workspaces.map(\.cells.count) == [2])
    #expect(snapshot.windows.map(\.id) == [1, 2])
    #expect(snapshot.windows.map(\.location) == ["cell", "scratchpad"])
    #expect(snapshot.windows[0].workspace == "dev")
    #expect(snapshot.scratchpad == [2])
    #expect(!snapshot.isScratchpadShown)
  }
}

@Suite("IPC socket")
@MainActor
struct SocketTests {
  /// A short path: `sun_path` holds 104 bytes.
  private let path = "/tmp/gridlock-test-\(getpid())-\(UInt32.random(in: 0...UInt32.max)).sock"

  /// Connects a blocking client socket to `path`.
  private func connectClient() throws -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { buffer in
      buffer.copyBytes(from: path.utf8)
      buffer[path.utf8.count] = 0
    }
    let result = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    try #require(result == 0)
    return fd
  }

  /// Writes `text`, lets the main queue serve it, and reads one line.
  private func exchange(_ fd: Int32, _ text: String?) async throws -> String {
    if let text {
      _ = text.withCString { write(fd, $0, strlen($0)) }
    }
    var line = Data()
    var byte: UInt8 = 0
    for _ in 0..<200 where !line.contains(0x0A) {
      try await Task.sleep(for: .milliseconds(5))
      var ready = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
      while poll(&ready, 1, 0) > 0, Darwin.read(fd, &byte, 1) == 1 {
        line.append(byte)
        if byte == 0x0A {
          break
        }
      }
    }
    return String(decoding: line, as: UTF8.self)
  }

  @Test("serves commands, errors, and state events, and removes the socket file on stop")
  func roundTrip() async throws {
    var commands: [String] = []
    let server = SocketServer(path: path) { request in
      if case .command(let text) = request {
        commands.append(text)
        return text == "bad" ? .failure(IPCFailure("unknown command")) : .success
      }
      return .success
    }
    try server.start()
    var info = stat()
    #expect(stat(path, &info) == 0)
    #expect(info.st_mode & 0o777 == 0o600)

    let fd = try connectClient()
    defer { close(fd) }
    #expect(try await exchange(fd, "{\"command\":\"move:left\"}\n") == "{\"ok\":true}\n")
    #expect(
      try await exchange(fd, "{\"command\":\"bad\"}\n") == "{\"error\":\"unknown command\",\"ok\":false}\n")
    #expect(commands == ["move:left", "bad"])

    #expect(try await exchange(fd, "{\"subscribe\":true}\n") == "{\"ok\":true}\n")
    let snapshot = StateSnapshot(
      focusedWindow: 7, focusedWorkspace: nil, focusedCell: nil, workspaces: [], windows: [], scratchpad: [],
      isScratchpadShown: false)
    server.broadcast(snapshot)
    let event = try await exchange(fd, nil)
    #expect(event.hasPrefix("{\"event\":\"state\",\"ok\":true,\"state\":{"))
    #expect(event.contains("\"focusedWindow\":7"))

    server.stop()
    #expect(access(path, F_OK) != 0)
  }
}
