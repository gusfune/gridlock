import { runGridCommand } from "./gridlock.ts"

/** Runs `display:prev`. Raycast loads the command from the default export. */
export default async () => runGridCommand("display:prev")
