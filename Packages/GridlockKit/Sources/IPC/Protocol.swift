// AI-generated (Claude, OmniWM comparison follow-up): the NDJSON protocol of the local control socket.
// See docs/ipc.md for the wire format.
import Foundation
import GridlockCore

/// One request line from a socket client.
public enum IPCRequest: Sendable, Equatable {
  /// Runs a command text, such as `move:left`.
  case command(String)
  /// Returns the current state snapshot.
  case state
  /// Sends a state event line after every change, until the client disconnects.
  case subscribe
}

/// The longest request line the server reads. A longer line closes the connection.
public let maxRequestLength = 64 * 1024

/// The JSON shape of a request line. Exactly one key is set.
private struct RequestLine: Decodable {
  let command: String?
  let query: String?
  let subscribe: Bool?
}

/// Parses one request line (without the newline).
///
/// - Parameter line: UTF-8 JSON such as `{"command":"move:left"}`, `{"query":"state"}`, or
///   `{"subscribe":true}`.
/// - Returns: The request, or the error text for the response.
public func parseRequest(_ line: Data) -> Result<IPCRequest, IPCFailure> {
  guard let request = try? JSONDecoder().decode(RequestLine.self, from: line) else {
    return .failure(IPCFailure("request is not a JSON object"))
  }
  switch (request.command, request.query, request.subscribe) {
  case (let command?, nil, nil):
    return .success(.command(command))
  case (nil, "state"?, nil):
    return .success(.state)
  case (nil, let query?, nil):
    return .failure(IPCFailure("unknown query \"\(query)\""))
  case (nil, nil, true?):
    return .success(.subscribe)
  default:
    return .failure(IPCFailure("a request has one of \"command\", \"query\", or \"subscribe\": true"))
  }
}

/// An error that goes back to the client as `{"ok":false,"error":...}`.
public struct IPCFailure: Error, Sendable, Equatable {
  public let message: String

  public init(_ message: String) {
    self.message = message
  }
}

/// One response or event line.
public struct IPCResponse: Sendable, Equatable, Encodable {
  public let ok: Bool
  public let error: String?
  /// `state` on a state event line, else `nil`.
  public let event: String?
  public let state: StateSnapshot?

  public static let success = IPCResponse(ok: true, error: nil, event: nil, state: nil)

  public static func failure(_ failure: IPCFailure) -> IPCResponse {
    IPCResponse(ok: false, error: failure.message, event: nil, state: nil)
  }

  public static func state(_ snapshot: StateSnapshot) -> IPCResponse {
    IPCResponse(ok: true, error: nil, event: nil, state: snapshot)
  }

  public static func stateEvent(_ snapshot: StateSnapshot) -> IPCResponse {
    IPCResponse(ok: true, error: nil, event: "state", state: snapshot)
  }

  /// The line to write: compact JSON with sorted keys and a final newline.
  public func encoded() -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    // Every field is a plain value, so encoding cannot fail.
    var data = (try? encoder.encode(self)) ?? Data(#"{"ok":false}"#.utf8)
    data.append(0x0A)
    return data
  }
}

/// What a client sees of the state: workspaces, cells, and every managed window.
public struct StateSnapshot: Sendable, Equatable, Codable {
  public struct Cell: Sendable, Equatable, Codable {
    public let id: String
    public let windows: [WindowID]
    public let activeWindow: WindowID?
  }

  public struct Workspace: Sendable, Equatable, Codable {
    public let name: String
    public let display: DisplayID
    public let isVisible: Bool
    public let cells: [Cell]
  }

  public struct Window: Sendable, Equatable, Codable {
    public let id: WindowID
    public let app: String
    public let title: String
    /// `cell`, `floating`, or `scratchpad`.
    public let location: String
    public let workspace: String?
    public let cell: String?
  }

  public let focusedWindow: WindowID?
  public let focusedWorkspace: String?
  public let focusedCell: String?
  public let workspaces: [Workspace]
  public let windows: [Window]
  public let scratchpad: [WindowID]
  public let isScratchpadShown: Bool
}

extension StateSnapshot {
  /// Builds the snapshot of `state`, in stable order.
  ///
  /// - Parameters:
  ///   - state: The Core state.
  ///   - info: The app and title of a window. Windows it returns `nil` for are left out of `windows`.
  public init(_ state: State, info: (WindowID) -> WindowInfo?) {
    let workspaces = state.workspaces.map { workspace in
      Workspace(
        name: workspace.name, display: workspace.display,
        isVisible: state.activeWorkspaces[workspace.display] == workspace.name,
        cells: workspace.layout.cellIDs.compactMap { id in
          workspace.cells[id].map { Cell(id: id, windows: $0.windows, activeWindow: $0.active) }
        })
    }
    let cellWindows = workspaces.flatMap { workspace in
      workspace.cells.flatMap { cell in
        cell.windows.map {
          (id: $0, location: "cell", workspace: Optional(workspace.name), cell: Optional(cell.id))
        }
      }
    }
    let others =
      state.floating.sorted().map {
        (id: $0, location: "floating", workspace: String?.none, cell: String?.none)
      }
      + state.scratchpad.map { (id: $0, location: "scratchpad", workspace: String?.none, cell: String?.none) }
    let windows = (cellWindows + others).compactMap { entry in
      info(entry.id).map {
        Window(
          id: entry.id, app: $0.bundleID, title: $0.title, location: entry.location,
          workspace: entry.workspace,
          cell: entry.cell)
      }
    }
    self.init(
      focusedWindow: state.focusedWindow, focusedWorkspace: state.focus?.workspace,
      focusedCell: state.focus?.cell,
      workspaces: workspaces, windows: windows, scratchpad: state.scratchpad,
      isScratchpadShown: state.scratchpadDisplay != nil)
  }
}
