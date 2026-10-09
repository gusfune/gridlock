import { runGridCommand } from "./gridlock.ts"

/** Runs `tab:next`. Raycast loads the command from the default export. */
export default async () => runGridCommand("tab:next")
