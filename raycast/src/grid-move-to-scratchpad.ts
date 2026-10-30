import { runGridCommand } from "./gridlock.ts"

/** Runs `scratchpad:move`. Raycast loads the command from the default export. */
export default async () => runGridCommand("scratchpad:move")
