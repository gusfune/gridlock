import { runGridCommand } from "./gridlock.ts"

/** Runs `scratchpad:toggle`. Raycast loads the command from the default export. */
export default async () => runGridCommand("scratchpad:toggle")
