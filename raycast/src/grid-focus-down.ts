import { runGridCommand } from "./gridlock.ts"

/** Runs `focus:down`. Raycast loads the command from the default export. */
export default async () => runGridCommand("focus:down")
