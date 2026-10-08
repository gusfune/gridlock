import { runGridCommand } from "./gridlock.ts"

/** Runs `move:left`. Raycast loads the command from the default export. */
export default async () => runGridCommand("move:left")
