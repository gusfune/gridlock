import { runGridCommand } from "./gridlock.ts"

/** Runs `expand:h`. Raycast loads the command from the default export. */
export default async () => runGridCommand("expand:zoom")
