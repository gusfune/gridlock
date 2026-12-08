/**
 * Runs every `Grid:` command with `@raycast/api` and `node:child_process` mocked, and checks the
 * command text that reaches `osascript`. `GridlockKit` `RaycastCommandTests` checks that the same
 * texts parse in the app.
 */
import assert from "node:assert/strict"
import { readdirSync, readFileSync } from "node:fs"
import { beforeEach, mock, test } from "node:test"

interface ManifestCommand {
  name: string
  mode: string
  arguments?: { name: string; required: boolean }[]
}

interface ExecFileCall {
  file: string
  args: string[]
}

type ExecFileCallback = (error: Error | null, result: { stdout: string; stderr: string }) => void

/** Each manifest command and the Gridlock command text it sends. Argument commands get `3`. */
const expectedCommands: Record<string, string> = {
  "grid-move-left": "move:left",
  "grid-move-right": "move:right",
  "grid-move-up": "move:up",
  "grid-move-down": "move:down",
  "grid-focus-left": "focus:left",
  "grid-focus-right": "focus:right",
  "grid-focus-up": "focus:up",
  "grid-focus-down": "focus:down",
  "grid-swap-left": "swap:left",
  "grid-swap-right": "swap:right",
  "grid-swap-up": "swap:up",
  "grid-swap-down": "swap:down",
  "grid-zoom": "expand:zoom",
  "grid-expand-horizontal": "expand:h",
  "grid-expand-vertical": "expand:v",
  "grid-split-horizontal": "split:h",
  "grid-split-vertical": "split:v",
  "grid-float": "float:toggle",
  "grid-scratchpad": "scratchpad:toggle",
  "grid-move-to-scratchpad": "scratchpad:move",
  "grid-next-tab": "tab:next",
  "grid-previous-tab": "tab:prev",
  "grid-next-display": "display:next",
  "grid-previous-display": "display:prev",
  "grid-reload-config": "config:reload",
  "grid-show-tab": "tab:3",
  "grid-show-workspace": "workspace:3",
  "grid-send-to-workspace": "send:3",
}

const sourceDirectory = new URL("../src/", import.meta.url)
const manifest = JSON.parse(readFileSync(new URL("../package.json", import.meta.url), "utf8")) as {
  commands: ManifestCommand[]
}
/** The `Grid:` no-view commands. The view commands, such as `find-window`, have their own tests. */
const gridCommands = manifest.commands.filter((command) => command.name.startsWith("grid-"))

const events: string[] = []
const execFileCalls: ExecFileCall[] = []
const hudMessages: string[] = []
let osascriptStdout = "sent\n"

mock.module("@raycast/api", {
  namedExports: {
    PopToRootType: { Immediate: "immediate" },
    closeMainWindow: async () => {
      events.push("close")
    },
    showHUD: async (message: string) => {
      hudMessages.push(message)
    },
  },
})

mock.module("node:child_process", {
  namedExports: {
    execFile: (file: string, args: string[], callback: ExecFileCallback) => {
      events.push("exec")
      execFileCalls.push({ file, args })
      callback(null, { stdout: osascriptStdout, stderr: "" })
    },
  },
})

/** Imports a command module and runs its default export with `target` as the argument. */
const runCommand = async (name: string, target = "3"): Promise<void> => {
  const module = (await import(new URL(`${name}.ts`, sourceDirectory).href)) as {
    default: (props: { arguments: { target: string } }) => Promise<void>
  }
  await module.default({ arguments: { target } })
}

beforeEach(() => {
  events.length = 0
  execFileCalls.length = 0
  hudMessages.length = 0
  osascriptStdout = "sent\n"
})

test("the manifest, the source files, and the expected table list the same commands", () => {
  const manifestNames = gridCommands.map((command) => command.name).sort()
  const sourceNames = readdirSync(sourceDirectory)
    .filter((file) => file.startsWith("grid-") && file.endsWith(".ts"))
    .map((file) => file.replace(/\.ts$/, ""))
    .sort()
  assert.deepEqual(sourceNames, manifestNames)
  assert.deepEqual(Object.keys(expectedCommands).sort(), manifestNames)
})

test("only commands with a target placeholder take a required argument", () => {
  for (const command of gridCommands) {
    assert.equal(command.mode, "no-view", command.name)
    const takesTarget = expectedCommands[command.name].endsWith(":3")
    assert.deepEqual(
      command.arguments?.map(({ name, required }) => ({ name, required })),
      takesTarget ? [{ name: "target", required: true }] : undefined,
      command.name
    )
  }
})

for (const [name, command] of Object.entries(expectedCommands)) {
  test(`${name} closes Raycast, then sends ${command}`, async () => {
    await runCommand(name)
    assert.deepEqual(events, ["close", "exec"])
    assert.equal(execFileCalls.length, 1)
    const [{ file, args }] = execFileCalls
    assert.equal(file, "/usr/bin/osascript")
    assert.deepEqual(args.slice(0, 3), ["-l", "JavaScript", "-e"])
    // The command is the last argument, so it never enters the script source.
    assert.equal(args[4], command)
    assert.equal(args.length, 5)
    assert.deepEqual(hudMessages, [])
  })
}

test("an argument command trims its target and keeps workspace names", async () => {
  await runCommand("grid-show-workspace", "  dev ")
  assert.equal(execFileCalls[0].args[4], "workspace:dev")
})

test("a stopped Gridlock shows a HUD", async () => {
  osascriptStdout = "not-running\n"
  await runCommand("grid-zoom")
  assert.deepEqual(hudMessages, ["Gridlock: Gridlock is not running"])
})

test("the script posts com.duckrubberduck.gridlock.command to the Gridlock bundle", async () => {
  await runCommand("grid-zoom")
  const script = execFileCalls[0].args[3]
  assert.match(script, /"com\.duckrubberduck\.gridlock"/)
  assert.match(script, /"com\.duckrubberduck\.gridlock\.command", argv\[0\]/)
})
