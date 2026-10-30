/**
 * Runs the control socket client and the Find Window grouping against a temporary Unix socket that
 * plays the Gridlock side of docs/ipc.md.
 */
import assert from "node:assert/strict"
import { mkdtempSync, rmSync } from "node:fs"
import { createServer, type Server } from "node:net"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { after, before, beforeEach, test } from "node:test"

import { fetchSnapshot, focusWindow } from "../src/socket.ts"
import { groupWindows } from "../src/window-list.ts"

const directory = mkdtempSync(join(tmpdir(), "gridlock-socket-"))
const path = join(directory, "gridlock.sock")
const requests: unknown[] = []
let reply = (_request: unknown): string => "{}"
let server: Server

const windows = [
  { id: 1, app: "com.apple.Safari", title: "Docs", location: "cell", workspace: "1", cell: "a" },
  { id: 2, app: "com.mitchellh.ghostty", title: "zsh", location: "scratchpad" },
  { id: 3, app: "com.apple.Notes", title: "", location: "cell", workspace: "1", cell: "b" },
] as const

before(async () => {
  server = createServer((socket) => {
    socket.on("data", (chunk) => {
      const request = JSON.parse(chunk.toString("utf8").trim()) as unknown
      requests.push(request)
      socket.write(`${reply(request)}\n`)
    })
  })
  await new Promise<void>((resolve) => server.listen(path, resolve))
})

after(() => {
  server.close()
  rmSync(directory, { recursive: true, force: true })
})

beforeEach(() => {
  requests.length = 0
})

test("fetchSnapshot sends a state query and returns the state", async () => {
  reply = () => JSON.stringify({ ok: true, state: { focusedWindow: 1, windows } })
  const snapshot = await fetchSnapshot(path)
  assert.deepEqual(requests, [{ query: "state" }])
  assert.equal(snapshot.focusedWindow, 1)
  assert.equal(snapshot.windows.length, 3)
})

test("focusWindow sends a window command", async () => {
  reply = () => JSON.stringify({ ok: true })
  await focusWindow(42, path)
  assert.deepEqual(requests, [{ command: "window:42" }])
})

test("an error response rejects with the error text", async () => {
  reply = () => JSON.stringify({ ok: false, error: "Gridlock does not manage windows now" })
  await assert.rejects(fetchSnapshot(path), { name: "SocketError", message: "Gridlock does not manage windows now" })
})

test("a missing socket asks to turn on the control socket", async () => {
  await assert.rejects(fetchSnapshot(join(directory, "missing.sock")), /Turn on the control socket/)
})

test("windows group by workspace, then floating and scratchpad, in snapshot order", () => {
  const groups = groupWindows([...windows])
  assert.deepEqual(
    groups.map(([section, members]) => [section, members.map((window) => window.id)]),
    [
      ["Workspace 1", [1, 3]],
      ["Scratchpad", [2]],
    ]
  )
})
