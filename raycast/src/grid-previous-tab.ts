import { runGridCommand } from "./gridlock.ts"

/** Runs `tab:prev`. Raycast loads the command from the default export. */
export default async () => runGridCommand("tab:prev")
