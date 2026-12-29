# Control socket protocol

Gridlock listens on a Unix socket while "Control socket" is on in the menu or in Settings > Behaviour. The socket is off by default. The path is `~/Library/Application Support/Gridlock/gridlock.sock`. The file has mode 0600, and the server closes every connection from another user (`getpeereid`).

The flow crosses three parts. `GridlockIPC` (`Packages/GridlockKit/Sources/IPC`) parses request lines, encodes response lines, and owns the socket. `AppController` starts and stops the server, answers each request, and sends a state event after every engine change. The Raycast extension (`raycast/src/socket.ts`) is one client.

## Lines

Each request and each response is one JSON object on one line, ended by `\n`. A connection can send many requests. The server answers them in order. A request line longer than 64 KB closes the connection.

| Request | Response |
|---|---|
| `{"command":"move:left"}` | `{"ok":true}`, or `{"ok":false,"error":"..."}` for an unknown command |
| `{"query":"state"}` | `{"ok":true,"state":{...}}` |
| `{"subscribe":true}` | `{"ok":true}`, then one `{"event":"state","ok":true,"state":{...}}` line after each change |

A command uses the same grammar as `[keys]` and the `com.duckrubberduck.gridlock.command` notification, for example `focus:left`, `workspace:2`, or `scratchpad:toggle`. `window:<id>` focuses the managed window with that ID and shows its workspace or the scratchpad. The server sends `{"ok":false,"error":"Gridlock does not manage windows now"}` while management is off, for example after "Restore all windows".

A subscriber gets an event only when the snapshot changed. During a divider drag Gridlock sends no event, and it compares the snapshot at the end. A snapshot has no ratios, so a resize alone sends no event. The subscribe response carries no state, so send `{"query":"state"}` on the same connection for the start state. Writes run on the main thread of Gridlock. When a write to a client blocks for more than one second, for example because the client stops reading, Gridlock closes that connection.

## State

```json
{
  "focusedCell": "main",
  "focusedWindow": 1234,
  "focusedWorkspace": "1",
  "isScratchpadShown": false,
  "scratchpad": [5678],
  "windows": [
    {"app": "com.apple.Safari", "cell": "main", "id": 1234, "location": "cell", "title": "Docs", "workspace": "1"},
    {"app": "com.mitchellh.ghostty", "id": 5678, "location": "scratchpad", "title": "zsh"}
  ],
  "workspaces": [
    {"cells": [{"activeWindow": 1234, "id": "main", "windows": [1234]}], "display": "37D8832A", "isVisible": true, "name": "1"}
  ]
}
```

`location` is `cell`, `floating`, or `scratchpad`. Only `cell` windows have `workspace` and `cell`. The last ID in `scratchpad` is the top window. Keys are sorted, and a missing value has no key. Window IDs are the `CGWindowID` numbers that the log and "Show window IDs" use.
