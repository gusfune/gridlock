import { closeMainWindow, PopToRootType, showHUD } from "@raycast/api"
import { execFile } from "node:child_process"
import { promisify } from "node:util"

const execFileAsync = promisify(execFile)

/**
 * JXA script that posts `argv[0]` as the `com.duckrubberduck.gridlock.command` distributed notification, the
 * channel the app observes in `AppController`. Node cannot post a distributed notification, so the
 * ObjC bridge of `osascript` does it. The command goes in as an argument, never into the source.
 */
const postScript = `
ObjC.import("AppKit")
function run(argv) {
  const running = $.NSRunningApplication.runningApplicationsWithBundleIdentifier("com.duckrubberduck.gridlock")
  if (running.count === 0) {
    return "not-running"
  }
  $.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately(
    "com.duckrubberduck.gridlock.command", argv[0], $(), true)
  return "sent"
}
`

class GridlockNotRunningError extends Error {
  constructor() {
    super("Gridlock is not running")
    this.name = "GridlockNotRunningError"
  }
}

/**
 * Sends one command to the running Gridlock app.
 *
 * @param command - Command text such as `move:left`.
 * @throws GridlockNotRunningError when no Gridlock process runs.
 */
const sendCommand = async (command: string): Promise<void> => {
  const { stdout } = await execFileAsync("/usr/bin/osascript", ["-l", "JavaScript", "-e", postScript, command])
  if (stdout.trim() === "not-running") {
    throw new GridlockNotRunningError()
  }
}

/**
 * Entry point of every `Grid:` command. Raycast closes first, so the previous app is frontmost
 * again and Gridlock acts on its window. A failure shows as a HUD, because no-view commands have no
 * other surface.
 *
 * @param command - Command text such as `move:left`.
 */
const runGridCommand = async (command: string): Promise<void> => {
  await closeMainWindow({ popToRootType: PopToRootType.Immediate })
  try {
    await sendCommand(command)
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error)
    await showHUD(`Gridlock: ${message}`)
  }
}

export { runGridCommand }
