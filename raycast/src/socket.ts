/**
 * AI-generated (Claude, OmniWM comparison follow-up): a client for the Gridlock control socket.
 * The wire format is in docs/ipc.md: one JSON request line, one JSON response line.
 */
import { createConnection } from "node:net"
import { homedir } from "node:os"
import { join } from "node:path"

/** The socket path that `AppController.socketURL` listens on. */
const socketPath = join(homedir(), "Library", "Application Support", "Gridlock", "gridlock.sock")

/** The longest wait for a response. The app answers on its main thread, so a busy app is slow. */
const timeoutMs = 3000

interface SnapshotWindow {
  id: number
  app: string
  title: string
  location: "cell" | "floating" | "scratchpad"
  workspace?: string
  cell?: string
}

interface Snapshot {
  focusedWindow?: number
  windows: SnapshotWindow[]
}

interface Response {
  ok: boolean
  error?: string
  state?: Snapshot
}

class SocketError extends Error {
  constructor(message: string) {
    super(message)
    this.name = "SocketError"
  }
}

/**
 * Sends one request line and reads the first response line.
 *
 * @param request - The request object, such as `{ query: "state" }`.
 * @param path - The socket path. Tests pass a temporary socket.
 * @returns The parsed response.
 * @throws SocketError when the socket is off, times out, or answers with `ok: false`.
 */
const request = (request: object, path = socketPath): Promise<Response> =>
  new Promise((resolve, reject) => {
    const socket = createConnection(path)
    let buffer = ""
    const fail = (message: string) => {
      socket.destroy()
      reject(new SocketError(message))
    }
    socket.setTimeout(timeoutMs, () => fail("Gridlock did not answer"))
    socket.on("connect", () => socket.write(`${JSON.stringify(request)}\n`))
    socket.on("error", (error: NodeJS.ErrnoException) =>
      fail(
        error.code === "ENOENT" || error.code === "ECONNREFUSED"
          ? "Turn on the control socket in Gridlock Settings > Behaviour"
          : error.message
      )
    )
    socket.on("data", (chunk) => {
      buffer += chunk.toString("utf8")
      const end = buffer.indexOf("\n")
      if (end < 0) {
        return
      }
      socket.end()
      let response: Response
      try {
        response = JSON.parse(buffer.slice(0, end)) as Response
      } catch {
        reject(new SocketError("Gridlock sent a line that is not JSON"))
        return
      }
      if (!response.ok) {
        reject(new SocketError(response.error ?? "Gridlock refused the request"))
        return
      }
      resolve(response)
    })
  })

/** Reads the managed windows. */
const fetchSnapshot = async (path?: string): Promise<Snapshot> => {
  const { state } = await request({ query: "state" }, path)
  if (!state) {
    throw new SocketError("Gridlock sent no state")
  }
  return state
}

/** Focuses window `id`. A hidden scratchpad window shows the scratchpad first. */
const focusWindow = async (id: number, path?: string): Promise<void> => {
  await request({ command: `window:${id}` }, path)
}

export { fetchSnapshot, focusWindow, socketPath, SocketError }
export type { Snapshot, SnapshotWindow }
