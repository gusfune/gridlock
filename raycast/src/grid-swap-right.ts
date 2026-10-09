import { runGridCommand } from "./gridlock.ts"

/** Runs `swap:right`. Raycast loads the command from the default export. */
export default async () => runGridCommand("swap:right")
