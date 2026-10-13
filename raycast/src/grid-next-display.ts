import { runGridCommand } from "./gridlock.ts"

/** Runs `display:next`. Raycast loads the command from the default export. */
export default async () => runGridCommand("display:next")
