import { runGridCommand } from "./gridlock.ts"

/** Runs `float:toggle`. Raycast loads the command from the default export. */
export default async () => runGridCommand("float:toggle")
