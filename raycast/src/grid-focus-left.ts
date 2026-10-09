import { runGridCommand } from "./gridlock.ts"

/** Runs `focus:left`. Raycast loads the command from the default export. */
export default async () => runGridCommand("focus:left")
