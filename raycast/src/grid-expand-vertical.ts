import { runGridCommand } from "./gridlock.ts"

/** Runs `expand:v`. Raycast loads the command from the default export. */
export default async () => runGridCommand("expand:v")
