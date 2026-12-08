# OmniWM compared with Gridlock

Researched 2026-10-27 from the OmniWM site and README, version v0.7.6 [^1^][^2^]. Feature claims come from the OmniWM marketing page and README. They are not tested on a Mac.

## Summary

OmniWM is a dynamic tiler. It has a Niri-style scrolling strip and a Hyprland-style Dwindle BSP layout, plus many extras: an Overview, scratchpads, a command palette, a Quake terminal, a workspace bar, and a menu-bar icon hider [^1^]. Gridlock is a fixed-grid enforcer with per-app home cells and tabbed cells. The two tools solve different problems, and they cannot run together. OmniWM requires "Displays have separate Spaces" on and pauses when it is off [^2^]. Gridlock requires the same setting off. OmniWM also needs macOS 26 and Apple Silicon [^1^]. Gridlock supports macOS 14 and later.

OmniWM is GPL-2.0-only [^1^]. Gridlock has no license file yet. Do not copy OmniWM code into Gridlock unless Gridlock ships under a GPL-compatible license. Read it for ideas only, the same rule PLAN.md sets for Loop.

## Feature comparison

| Area | OmniWM | Gridlock |
|---|---|---|
| Layout model | Scrolling columns (Niri) and Dwindle BSP, per workspace | Fixed TOML tree, changes only on user action |
| App placement | `[[appRules]]` route to workspace, float, or size | `[[rule]]` to workspace and cell, title regex, blueprint slots |
| Tabs | Dwindle tab groups, native macOS tabs | Every cell is a tab group with a clickable header |
| Enforcement | Not described | Snap-back, 10-second audit, give-up after three fights |
| Workspaces | Numbered, per display | Numbered, per display, parked in a bottom corner |
| Overview | Searchable, zoomable view of all windows, Screen Recording for thumbnails | None |
| Scratchpads | Ten slots, one key each, follow across workspaces | None (float only) |
| Command palette | Windows, menu items, clipboard, commands, apps, files | Raycast extension with "Grid:" commands |
| Multi-monitor | Edge-crossing move and focus, mouse warp, own routing map | Send to previous or next display, per-setup layouts |
| Focus border | Coloured outline on focused window | Header tint, faded tints for unfocused cells |
| Gestures | 2, 3, or 4-finger swipes, momentum | None |
| Animations | Display-synced, 60 to 144 Hz | None |
| Workspace bar | Notch-aware floating island | Menu bar sections per display |
| IPC | `omniwmctl`, NDJSON over a local socket, query and subscribe, off by default | One-way `com.duckrubberduck.gridlock.command` distributed notification |
| Hyper key | One key or mouse button acts as Ctrl-Opt-Shift-Cmd | None |
| Extras | Quake terminal (libghostty), Hidden Bar, system stats, Menu Anywhere, Keep Awake | Browser tab split, minimum-size alert, title-bar button cover |
| Permissions | Accessibility, Input Monitoring, Screen Recording optional | Accessibility, Screen Recording optional |
| Config | `settings.toml`, live reload, Nix Home Manager module | `gridlock.toml`, live reload, `state.json` |
| Restore | Dwindle tree and tab groups; scratchpads not persisted [^2^] | Per-setup layouts and window cells, crash recovery |

## Recommendations

### Build in Gridlock

1. Scratchpad. Add a `scratchpad` rule target and a toggle key. Gridlock already parks windows in a corner, so a scratchpad is a parked window that shows over the grid in a centred floating frame. This is the most useful OmniWM feature that fits the fixed-grid model. Start with one slot. Add more slots only on request.
2. Query and event IPC. The Raycast extension can only send commands. A Unix socket with NDJSON gives `gridlock-ctl state` and an event stream for Raycast, SketchyBar, and scripts. Keep it off by default, as OmniWM does. Cost: one new module, plus a socket permission check.
3. Window search in Raycast. Add a "Grid: Find Window" command that lists managed windows by workspace and cell, then focuses the selection. This needs the query IPC from item 2. It covers the command-palette use case without a palette inside Gridlock.
4. Focus border option. The header tint marks the focused cell, but only at the top. An optional outline around the focused cell helps on large displays. Draw it in the existing overlay window, so it costs no new permission.

Status: items 1 to 4 are built on this branch. The scratchpad has one slot and the keys Ctrl-Opt-` and Ctrl-Opt-Shift-`. The control socket protocol is in [ipc.md](ipc.md). "Grid: Find Window" is a Raycast view command that reads the socket. The focus border is a click-through panel at normal window level. The menu also has OmniWM-style rows with an SF Symbol and a switch for the display settings.

### Consider later

5. Overview. A view of every workspace and cell, with drag to move windows between workspaces. Gridlock already has the layout tree, so a schematic view (cells and app icons, no thumbnails) needs no Screen Recording. It is a big UI piece. Build it only if workspace switching by number is not enough.
6. Hyper key. Gridlock chords use Ctrl-Opt and need three or four modifiers for some commands. A hyper key needs Input Monitoring, a new permission. Users who want it can use Karabiner-Elements or Hyperkey. Document that, and do not build it.

### Use OmniWM or other tools instead

7. Scrolling and BSP layouts. These contradict Gridlock's fixed-shape model. A user who wants them should use OmniWM or AeroSpace.
8. Quake terminal, Hidden Bar, system stats, Keep Awake, Menu Anywhere, and clipboard history. These are separate products (Ghostty quick terminal, Ice, Stats, Amphetamine, Raycast). They do not depend on window layout. Running them beside Gridlock is cheaper than building them.
9. Gestures and animations. Gridlock snaps windows into fixed cells. Animated moves fight the Accessibility API on third-party windows and add latency to snap-back. Skip them.
10. Edge-crossing moves and mouse warp. Gridlock already has explicit display commands. Edge crossing makes sense on a scrolling strip, not on a fixed grid where the edge cell is a fixed target.

## What Gridlock has that OmniWM lacks

Gridlock enforces placement. It snaps windows back, audits every 10 seconds, and backs off from apps that fight it. OmniWM documents nothing similar [^1^][^2^]. Gridlock also has blueprints with app-group slots, the browser tab split, the minimum-size alert, per-display-setup layouts, and key hints on held modifiers. It runs on macOS 14 and later, and it does not need Input Monitoring. Intel support depends on the release build: `project.yml` sets no `ARCHS`, so the Xcode default applies (not tested on Intel). These are the points to state in the README when someone asks "why not OmniWM".

[^1^]: https://omniwm.app/
[^2^]: https://github.com/OmniNull/OmniWM
