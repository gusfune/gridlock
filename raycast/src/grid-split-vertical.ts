import { runGridCommand } from "./gridlock.ts"

/** Runs `split:v`. Raycast loads the command from the default export. */
export default async () => runGridCommand("split:v")
