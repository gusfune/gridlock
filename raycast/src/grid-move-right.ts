import { runGridCommand } from "./gridlock.ts"

/** Runs `move:right`. Raycast loads the command from the default export. */
export default async () => runGridCommand("move:right")
