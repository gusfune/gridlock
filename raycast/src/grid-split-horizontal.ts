import { runGridCommand } from "./gridlock.ts"

/** Runs `split:h`. Raycast loads the command from the default export. */
export default async () => runGridCommand("split:h")
