/** AI-generated (Claude, OmniWM comparison follow-up): the sections of the Find Window list. */
import type { SnapshotWindow } from "./socket.ts"

/** The section title of a window: its workspace, or Floating or Scratchpad. */
const sectionOf = (window: SnapshotWindow): string => {
  if (window.location === "cell") {
    return `Workspace ${window.workspace ?? "?"}`
  }
  return window.location === "floating" ? "Floating" : "Scratchpad"
}

/** Groups windows by section. Sections and the windows in them keep snapshot order. */
const groupWindows = (windows: SnapshotWindow[]): [string, SnapshotWindow[]][] => {
  const groups = windows.reduce((map, window) => {
    const section = sectionOf(window)
    map.set(section, [...(map.get(section) ?? []), window])
    return map
  }, new Map<string, SnapshotWindow[]>())
  return [...groups]
}

export { groupWindows }
