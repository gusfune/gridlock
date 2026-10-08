import { runGridCommand } from "./gridlock.ts"

/** Runs `focus:right`. Raycast loads the command from the default export. */
export default async () => runGridCommand("focus:right")
