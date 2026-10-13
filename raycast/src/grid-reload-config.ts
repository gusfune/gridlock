import { runGridCommand } from "./gridlock.ts"

/** Runs `config:reload`. Raycast loads the command from the default export. */
export default async () => runGridCommand("config:reload")
