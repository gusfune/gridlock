import { runGridCommand } from "./gridlock.ts"

/** Runs `focus:up`. Raycast loads the command from the default export. */
export default async () => runGridCommand("focus:up")
