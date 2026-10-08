import type { LaunchProps } from "@raycast/api"
import { runGridCommand } from "./gridlock.ts"

/** Runs `tab:<target>`. Raycast loads the command from the default export. */
export default async ({ arguments: { target } }: LaunchProps<{ arguments: Arguments.GridShowTab }>) =>
  runGridCommand(`tab:${target.trim()}`)
