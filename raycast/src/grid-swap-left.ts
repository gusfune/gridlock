import { runGridCommand } from "./gridlock.ts"

/** Runs `swap:left`. Raycast loads the command from the default export. */
export default async () => runGridCommand("swap:left")
