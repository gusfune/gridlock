import { runGridCommand } from "./gridlock.ts"

/** Runs `move:down`. Raycast loads the command from the default export. */
export default async () => runGridCommand("move:down")
