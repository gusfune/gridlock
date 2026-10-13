import { runGridCommand } from "./gridlock.ts"

/** Runs `swap:down`. Raycast loads the command from the default export. */
export default async () => runGridCommand("swap:down")
