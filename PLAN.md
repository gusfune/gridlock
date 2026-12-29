# Gridlock — concept and build plan

Status: plan agreed (Claude + Codex review, 4 rounds, cross-vendor). M0 done: 10 of 11 probes passed, 1 partial (native tabs, rest moved to M2). M1 done: `GridlockCore`. M2 done: `GridlockEngine`, the app wiring, 49 unit tests, and 7 end-to-end checks (`make integration`). M3 done: header overlay and global hotkeys. M4 done: mouse drops for windows, tabs, and headers. M5 done: workspaces, parking, display remap, and window recovery (82 unit tests, 15 end-to-end checks). M6 done: TOML config with hot reload, `state.json` layouts and restore hints, menu, and setup checks (104 unit tests, 18 end-to-end checks). M7 done: title-bar button block, CI, release script, cask template, README. M8 done: header close, minimize, and zoom (106 unit tests, 20 end-to-end checks). Publishing waits for a GitHub repo and notary credentials.

## Context

macOS has no window manager that combines all of these:

- Fixed, user-defined grids that do not change shape when a window opens or closes.
- Per-app home cells: an app always opens in its assigned cell.
- Tabbed cells with a visible header, like Hyprland groups.
- Mouse and keyboard control in one tool.

Gridlock fills that gap. The user defines a "bento" layout per workspace and display. Each cell has rules that pull named apps into it. A cell with more than one window becomes a tab group. Each cell has a header for tabs, split, expand, and swap. Windows that the user drags out of a cell snap back, or move to the cell they are dropped on.

Decisions from the user:

- Open source, personal use. Ships as a GitHub release and a Homebrew tap. No Mac App Store.
- Hybrid input: keyboard-first like Omarchy, with mouse drag-to-assign and clickable cell headers.
- An unassigned window opens as a new tab in the focused cell.
- v1 includes multi-display support and virtual workspaces.

## Prior art (researched 2026-10-03)

| Tool | Model | Takeaway for Gridlock |
|---|---|---|
| Magnet | Mouse snap to halves, thirds, quarters. Keyboard shortcuts. | Good drag UX. No app-to-zone rules (Rectangle has them, Magnet appears not to). No persistence of placement. |
| AeroSpace (OSS, Swift) | i3-like tree, `h_accordion`/`v_accordion`, own workspace emulation, one private API (`_AXUIElementGetWindow`), no SIP change | Main technical reference. Copy the workspace emulation and the "no dark magic" rule. |
| yabai | BSP plus stack layout | Advanced features need SIP partly disabled, and there are reports of AX problems on Tahoe. Gridlock does not go this way. |
| Omarchy / Hyprland | Super-key tiling, groups (`Super+G`), `Super+J` to toggle split, swap, scratchpad | Source for the keybinding vocabulary and group (tab) semantics. |
| FancyZones (Windows), Smart Layouts, MacsyZones, SnapZones | User-drawn zones, Shift-drag to snap | Zone editor UX. These tools snap windows only on request; they do not enforce placement. |
| BentoBox ($9, Friendly Ventures) | FancyZones-style zones for macOS | Name and concept collision. Do not use "Bento" in product naming. One search found no app called "Gridlock" (unverified beyond that). |
| Loop (OSS, Swift, GPL-3) | Radial menu, resize preview | Preview-before-commit idea for drag-to-assign. GPL: read it, do not copy code. |
| stackline (yabai add-on) | Draws tab indicators for stacked windows | Proves an overlay header over third-party windows is workable. |

Gap that Gridlock owns: **enforced, fixed-shape grids with per-app home cells and tabbed cells.** AeroSpace is tree-dynamic: its layout reshapes when windows come and go. Zone tools are passive: they do not keep windows in place.

Sources: [AeroSpace guide](https://www.igeeksblog.com/how-to-get-i3-like-tiling-windows-on-mac-with-aerospace/), [AeroSpace repo mirror](https://github.com/thuvasooriya/aerospace), [yabai notes](https://docsearch.algolia.com/mcp/docs/repo/asmvik/yabai), [Omarchy navigation](https://learn.omacom.io/2/the-omarchy-manual/51/navigation), [BentoBox](https://alternativeto.net/software/bentobox/about), [Smart Layouts et al.](https://alternativeto.net/software/smart-layouts/about), [Loop](https://github.com/mrkai77/loop), [Magnet vs Rectangle](https://sites.google.com/view/rectangle-app/rectangle-vs-magnet-mac-window-manager).

## Concept model

```
Display ─┬─ Workspace 1 ── Layout (fixed tree)
         │                   ├─ split(h, [0.6, 0.4])
         │                   │    ├─ Cell "code"   tabs: [Zed, Ghostty]  active: 0
         │                   │    └─ split(v, [0.5, 0.5])
         │                   │         ├─ Cell "web"  tabs: [Arc]
         │                   │         └─ Cell "chat" tabs: [Slack, Linear]
         └─ Workspace 2 ── …
Rules: bundleId (+ optional title regex) → workspace + cell
```

- **Layout** is a tree of `split(axis, ratios, children)` and `cell(id, name)` nodes. Its shape changes only on an explicit user action.
- **Cell** holds an ordered list of window IDs and one active tab. An empty cell shows a placeholder header with the names of its rule-bound apps. Click a name to launch that app.
- **Tabs**: inactive tabs keep the cell frame and sit behind the active window. Switching a tab raises the target window. The header shows the tab strip.
- **Expand**: Gridlock defines the result by tree position, so nested layouts get a predictable frame:
  - `expand-h`: the cell takes the x-range of its outermost ancestor `h` split, and keeps its own y-range.
  - `expand-v`: the cell takes the y-range of its outermost ancestor `v` split, and keeps its own x-range. With no ancestor of that axis, the command does nothing.
  - `zoom`: the cell takes the full display frame minus gaps.

  A cell whose frame intersects the expanded frame is "covered". Covered windows stay in place behind the expanded window. Covered headers hide and do not take input. Run the same command again to toggle back. Expand never changes the layout tree.
- **Split**: `split-h` / `split-v` divide the focused cell. The active tab moves into the new cell. This is a layout edit, and it persists.
- **Swap**: swaps the contents (all tabs) of two cells. Use the keyboard direction or drag one header onto another.
- **Move tab**: moves the active tab to a neighbouring cell. Drag a tab, or press a key.
- **Enforcement**: when a managed window moves or resizes by itself, Gridlock snaps it back. When the user drags a window and drops it over another cell, that becomes a reassignment (preview highlight first, like Loop).
- **Assignment precedence**: manual assignment (drag, move-tab, swap) beats a rule, and a rule beats the focused-cell default. Rules apply only when a window is first seen. Gridlock never moves a window back to its rule cell after a manual move.
- **Unmanaged windows** float and Gridlock leaves them alone: dialogs, sheets, `AXSystemDialog`/`AXFloatingWindow` subroles, native fullscreen windows, and apps matched by a `float` rule.
- **Unassigned window**: opens as a new tab in the focused cell.

## Architecture

Language: Swift 6, AppKit plus SwiftUI for the settings window. Constraint: TypeScript is the default, but TypeScript cannot reach `AXUIElement`, `AXObserver`, or `NSPanel` without a native bridge. A native bridge adds the same Swift code plus an IPC layer. Swift is the only sound choice here, and AeroSpace and Loop make the same choice.

Repo layout (XcodeGen `project.yml` keeps the Xcode project diffable):

```
gridlock/
  project.yml
  App/                      menu-bar app target (LSUIElement), Info.plist, entitlements
  Packages/GridlockKit/
    Sources/Core/           pure model: Layout tree, Cell, Rules, Command, reducer → frames. No AppKit.
    Sources/AX/             AXUIElement wrapper, AXObserver per app, window-ID private API, per-app serial executor
    Sources/Engine/         event loop: OS events + commands → Core reducer → diff → AX writes
    Sources/Overlay/        NSPanel per cell: header (tabs, split, expand, swap), drop-target highlight
    Sources/Config/         TOML load, validate, hot reload; state.json persistence
    Sources/Hotkeys/        global hotkeys
    Tests/CoreTests/        reducer and frame-math tests
  Fixtures/TestWindowApp/   tiny AppKit app that spawns N titled windows for integration tests
  docs/flow.md              one doc: event → reducer → AX write flow, end to end
```

Key design points:

- **Core is a pure reducer**: `(State, Event) -> (State, [Effect])`. Events cover OS events (window created, destroyed, moved, focused; app launched or terminated; screen changed) and commands (hotkey, header click, drag-drop). Effects are frame writes, raise, and hide/unhide. This gives full unit-test coverage without the AX API.
- **AX layer**: one `AXObserver` per running app for `kAXWindowCreated`, `kAXUIElementDestroyed`, `kAXFocusedWindowChanged`, `kAXMoved`, and `kAXResized`. `NSWorkspace` notifications report app launch and terminate. AX calls are synchronous IPC and block on a hung app. Each app gets its own serial executor so that one stuck app cannot freeze the engine (AeroSpace uses the same pattern).
- **Window identity**: `_AXUIElementGetWindow` → `CGWindowID`, behind one function.
- **Private API**: `_AXUIElementGetWindow`, `CGSSetConnectionProperty` (cursor over background headers), and the read-only Space calls `CGSMainConnectionID`, `CGSCopyManagedDisplaySpaces`, and `CGSCopySpacesForWindows`. All load with `dlsym` or `@_silgen_name` and need no SIP change. A missing Space call makes Gridlock fall back to parked workspaces.
- **Echo suppression**: Gridlock writes frames, and macOS then sends `kAXMoved`/`kAXResized` back. Tag expected frames per window with a short TTL. Treat only unexpected deltas as user moves.
- **Drag detection**: an `NSEvent` global monitor for `leftMouseDown`/`leftMouseDragged`/`leftMouseUp`, combined with `kAXMoved`, marks a "user drag in progress". While a drag is active, the overlay highlights the cell under the cursor. On mouse up, the window is reassigned or snapped back.
- **Workspaces**: `workspaces = "spaces"` (default) maps workspace N of a display to native Space N (see "Native Spaces"). `workspaces = "parked"` is AeroSpace-style emulation: a hidden workspace window moves so that only a 1-px sliver stays inside a "parking corner" of its display. Parked mode needs "Displays have separate Spaces" off. Both modes need Stage Manager and the built-in macOS tiling edge-drag off. Onboarding checks for these and warns.
- **Parking corner selection**: for each display, Gridlock tests the bottom-right corner, then the bottom-left corner. A corner is safe when the parked window rect (full window size) does not intersect any other display. The [AeroSpace guide](https://nikitabobko.github.io/AeroSpace/guide#proper-monitor-arrangement) has the same constraint. When no corner is safe, Gridlock warns "unsupported display arrangement" and minimizes the hidden windows of that display. Parking recalculates on every display change.
- **Hide records**: before Gridlock hides a window, it writes a hide record to `state.json` and flushes it (write-ahead). The record holds the window identity (see "Window identity"), the method (`parked` or `minimized`), the frame before hiding, and `wasMinimizedByUser`. Gridlock never hides a window that the user already minimized. It leaves that window minimized and tracks it as an inactive tab.
- **Unhide**: the reverse of the recorded method. For `parked`, move the window to its cell frame. For `minimized`, unminimize it (`kAXMinimizedAttribute = false`) and then set the frame. Gridlock unminimizes only windows with a `minimized` record that it created. On success, the record is deleted.
- **Restore and recovery**: hidden windows are offscreen or minimized, so every exit path must bring them back:
  - Workspace activation: unhide each window of that workspace.
  - Orderly quit: unhide every window with a hide record, then exit.
  - `Restore all windows` (menu bar item and `gridlock restore` CLI flag): unhide every window with a hide record and turn management off.
  - Startup reconciliation: `parked` records that pass the unpark rule in "Window identity" are unparked. `minimized` records go to the manual "Hidden by Gridlock before restart" menu. Other records are dropped, and Gridlock does not act on them.
  - Display change: windows with a `minimized` record on a display that now has a safe corner switch to `parked` when their workspace is next hidden.
  - If Gridlock cannot write through AX (permission revoked, crash loop): the README documents the manual recovery. Each parked window keeps a 1-px visible sliver. The user can grab the sliver, or use the app's "Window > Zoom" menu item, to pull the window back.
- **Multi-display**: layouts are keyed by display UUID (`CGDisplayCreateUUIDFromDisplayID`), with a fallback by resolution. On `NSApplication.didChangeScreenParametersNotification`, the engine re-maps workspaces. Workspaces from a display that disconnects move to the main display, and come back when that display reconnects.
- **Min-size conflicts**: some apps refuse sizes below a minimum, and AX cannot clip another app's window. Policy: accepted overflow.
  1. The engine writes the cell frame and reads back the result.
  2. If the result is bigger, the engine retries once, then anchors the window at the top-left of the cell at the size the app accepted.
  3. The engine records that accepted size for that window and cell size. It does not enforce the smaller size again until the cell geometry changes, which prevents a resize loop.
  4. The cell header shows an "overflow" badge. The window overlaps its neighbours.

  The badge menu offers "Float this window". Gridlock never resizes neighbouring cells to make room.
- **Overlay header**: a non-activating `NSPanel` about 24 pt high, inside the top edge of the cell. Only the header takes clicks. The window frame is inset by the header height, so the header never covers app content. Stacking and visibility policy:
  - Each header panel stays at normal window level. After every raise, the engine orders the panel directly above the active window of its cell (`orderWindow(.above, relativeTo:)` with the target CGWindowID). The M0 spike must confirm that cross-app ordering works. If it does not, the fallback is the floating level, with headers hidden while a floating or unmanaged window overlaps them.
  - Floating and unmanaged windows can cover headers.
  - Headers hide when their cell is covered by an expanded cell, and when the frontmost window is native fullscreen.
  - Native Spaces (spaces mode): workspace i of a display is user Space i of that display in `CGSCopyManagedDisplaySpaces` order. The position maps, not the Space ID, because IDs change across logins. `Engine.spacesChanged` runs on each Space notification, after a display change, and in the audit. It reads the layout and the Space of each owned window, pauses displays whose Space has no workspace, sends one `.spacesObserved` (shown workspaces plus windows that macOS moved to another Space), resumes and rewrites mapped displays, then rescans the managed apps, because AX lists only windows of shown Spaces. Hidden workspaces have the scene state `.away`: no park or minimize effects. One eligibility check gates every frame write and async callback: the window's last observed Space must be the Space its display shows. "Show workspace" posts the Mission Control "Move left/right a space" chords one step at a time and checks each step. "Send to workspace" is a carry transaction: a frame write onto the target display when needed, then a synthetic title-bar mouse press, the Space switch, and the mouse-up. A move to a workspace shown on another display is a transfer: the frame write moves the window to that display's Space. Gridlock writes the frame again every 100 ms until macOS reports the new Space or the step times out. Each transaction checks the real Space of its windows at the end, puts a failed window in the workspace of its real Space, and holds raises and focus until then. Timeouts: 2 s per step plus 2 s.
  - Native Spaces (parked mode, and the fallback): v1 manages one native desktop per display, which is the desktop where Gridlock starts. Each display gets a sentinel: a 1×1 transparent, click-through Gridlock window on that desktop at desktop level, with no `canJoinAllSpaces` behaviour. `NSWorkspace.activeSpaceDidChangeNotification` carries no destination, so on each notification Gridlock reads `sentinel.isOnActiveSpace` (public API). If it is false, Gridlock suspends that display: it hides headers, and it ignores window moves and new windows there. If it is true, Gridlock resumes and reconciles. This works when all cells are empty. The M0 spike confirms the probe.
  - A header click does not take focus. After the action, Gridlock focuses the active tab window of that cell.
- **Native tabs** (Finder, Terminal, Safari): AppKit native tabs can show up as separate AX windows ([AeroSpace issue #68](https://github.com/nikitabobko/AeroSpace/issues/68)). Default heuristic: Gridlock manages a new AX window only if `CGWindowListCopyWindowInfo` reports it onscreen. A background native tab is not onscreen, so it gets no phantom Gridlock tab. On focus change, the engine reconciles: a newly onscreen window of the same app, at the same frame as a managed window that went offscreen, replaces it in the same tab slot. The M0 spike tests this. Apps that still fail get a documented `native-tabs = "unmanaged"` rule option, which floats all of that app's windows.

Dependencies (check each against the library hygiene rules and use exact versions before adding):

- `sindresorhus/KeyboardShortcuts` for recordable global hotkeys in settings. The alternative is raw Carbon `RegisterEventHotKey`, which costs about 150 lines and gives no recorder UI.
- TOML: decided at M6. `LebJe/TOMLKit` fails the hygiene rules (last release January 2024), so `GridlockConfig` has a small parser for the subset the config uses. Dotted keys, inline tables, multi-line strings, and dates are errors.
- `Sparkle` is not needed for personal OSS. Updates come through `brew upgrade`.

## Config (sketch)

`~/.config/gridlock/gridlock.toml`, hot reloaded on change (a one-second poll). Without the file, the defaults apply. "Open config" in the menu writes a commented template when the file is missing.

```toml
gap = 8                          # 0 to 200
header-height = 24
layout = "h(0.6, cell:main, cell:side)"   # layout of generated workspaces
workspaces-per-display = 3       # used when there are no [[workspace]] tables
managed-apps = ["dev.zed.Zed"]   # omit for all regular apps; applies after a restart

[keys]
"ctrl+alt+tab" = "none"          # "none" removes a default binding
"ctrl+cmd+z" = "expand:zoom"

[[workspace]]
name = "dev"
display = "main"                 # or 1, 2, ... from the left; a missing display falls back to main
layout = "h(0.6, cell:code, v(0.5, cell:web, cell:chat))"

[[rule]]
app = "dev.zed.Zed"
workspace = "dev"
cell = "code"

[[rule]]
app = "com.tinyspeck.slackmacgap"
cell = "chat"

[[rule]]
app = "com.apple.systempreferences"
float = true
```

Unknown keys are errors. A rule needs `float = true` or a `cell` that exists, and its `workspace` must be a `[[workspace]]` when the config has any. The defaults key `managedApps` (for manual tests) wins over `managed-apps`.

A compact layout DSL keeps nested splits readable. A visual layout editor (FancyZones-style) comes after v1.

## State ownership

| Data | Owner | Notes |
|---|---|---|
| Base layout per workspace, rules, keys, gaps | `gridlock.toml` | Written by the user. Gridlock never writes this file. |
| Layout edits (split, ratio drag) | `state.json` → `layoutOverrides[workspace]` | The full edited tree as DSL, plus the TOML base layout as DSL (in place of a hash). Cell IDs equal their names, so the DSL round trip is lossless. |
| Manual window assignments | memory, plus restore hints in `state.json` | See "Window identity". |
| Hide records (parked or minimized) | `state.json` → `hidden[]` | Written before hiding. Used by unhide, restore, and startup reconciliation. |
| Session marker | `state.json` → `session` | Boot time (`kern.boottime`) and the login session ID. Used to validate window IDs. |

Precedence on start and on hot reload:

1. Gridlock validates the TOML. If validation fails, it keeps the last valid config and shows the error in the menu bar.
2. If the base-layout hash of a workspace still matches its override, the override wins. If the hash differs, the user edited the TOML layout. Gridlock drops the override for that workspace and shows a one-line notice.
3. Windows in a cell that no longer exists move as tabs to the first cell of the same workspace. Windows on a workspace that no longer exists move to the first workspace of the same display. Gridlock never drops a window.

**Window identity**: the live identity is `CGWindowID`, which is valid only while the window exists. The window server can reuse IDs ([AeroSpace issue #2234](https://github.com/nikitabobko/AeroSpace/issues/2234) shows the failure). For each assignment and hide record, `state.json` keeps:

- The `CGWindowID`.
- The owner pid and that process's start time (`proc_pidinfo`).
- The bundle ID, the title at save time, the creation order within the app, and the last frame.

Gridlock matches in this order:

1. Exact `CGWindowID`. While Gridlock runs, it sees every destroy event, so a live ID is trusted. After a Gridlock restart, continuity is broken: the same app can close a window and get a new window with the same ID. So after a restart, a persisted ID is only a hint. It matches only when all of these are true: the session marker matches, the owner pid is alive with the same process start time, the bundle ID matches, and the title matches the recorded title.
2. Bundle ID plus exact title, when exactly one candidate matches.
3. Bundle ID plus creation order.

All three steps can place a window in a cell. A wrong cell is cheap: the user drags the window out. Recovery actions use stricter rules after a restart:

- Unpark: Gridlock moves a window back only if step 1 matches and the window's current frame equals the recorded parking frame. A new window does not open at a 1-px offscreen sliver, so this frame is strong window-specific proof.
- Unminimize: Gridlock never unminimizes automatically after a restart. Minimized state alone cannot show that Gridlock minimized that window. Instead, the menu bar lists "Hidden by Gridlock before restart (N)", and the user restores each window with one click.

Remaining limitation (documented in the README): after a restart, a parked-window match can still be wrong if the same app reuses the ID, keeps the title, and puts the new window at the exact parking frame. This case is accepted as best-effort.

If two or more candidates remain, or none match, the window falls back to the normal rule or focused-cell placement. Gridlock keeps one record per window, so duplicate titles do not overwrite each other. Restore after an app relaunch is best-effort, and the README says so.

## Default keybindings (Magnet layout for now)

The defaults follow Magnet's `ctrl+alt` shortcuts. Magnet actions with a Gridlock equivalent keep their chord; the other Gridlock actions use free `ctrl+alt` chords. Magnet's quarters, thirds, two-thirds, center, and restore have no Gridlock equivalent and stay unbound. `ctrl+alt+cmd+←/→` keeps Magnet's next/previous display meaning.

| Action | Key | Magnet action on the same key |
|---|---|---|
| Move active tab to neighbour cell | `ctrl+alt+←↑→↓` | left/top/right/bottom half |
| Zoom | `ctrl+alt+return` | maximize |
| Focus cell | `ctrl+alt+shift+←↑→↓` | none |
| Swap cell contents | `ctrl+alt+shift+cmd+←↑→↓` | none |
| Next / previous tab | `ctrl+alt+tab` / `ctrl+alt+shift+tab` | none |
| Jump to tab N | `ctrl+alt+1..9` | none |
| Split focused cell horizontal / vertical | `ctrl+alt+\` / `ctrl+alt+-` | none |
| Expand horizontal / vertical | `ctrl+alt+h` / `ctrl+alt+v` | none |
| Move active tab to next / previous display | `ctrl+alt+cmd+→` / `ctrl+alt+cmd+←` | next / previous display |
| Show workspace N | `ctrl+alt+cmd+1..9` | none |
| Send active tab to workspace N | `ctrl+alt+shift+1..9` | none |
| Float toggle / reload config | `ctrl+alt+space` / `ctrl+alt+shift+r` | none |

Magnet and Gridlock cannot share these chords. Carbon does not report a chord that another app holds, so both apps act: Magnet moves the window to a half, and Gridlock snaps it back (at most 3 times per placement). Turn off Magnet's keyboard shortcuts, or quit Magnet, while Gridlock runs. Gridlock logs a warning when Magnet is running.

The first table (Omarchy vocabulary, `alt` as Super) was replaced because `alt` chords take word navigation (`alt+←/→`) and typed characters (`alt+e`, `alt+-`, `alt+\`) from every app.

## Title-bar buttons

Gridlock draws its own close, minimize, and zoom controls in the cell header (M8). Close sends `AXPress` to the AX close button. Minimize hides the window as an inactive tab. Zoom maps to the Gridlock zoom expansion.

The macOS buttons stay visible and usable. The M7 panel that covered them was removed in December 2026, because it is no longer needed. The M7 notes below are history. The engine still reads the button frames: "Send to workspace" grabs the title bar next to them.

A window minimized with the macOS button or `cmd+M` stays the open M5 gap (`wasMinimizedByUser`).

## Milestones

1. **M0 spike (2–3 days)**: request Accessibility permission, list windows, move and resize one, receive `kAXWindowCreated`. Also test: cross-app panel ordering with `orderWindow(.above, relativeTo:)`, the native-tab onscreen heuristic in Finder and Terminal, the min-size read-back, and the `isOnActiveSpace` sentinel when you leave and return to the managed desktop with empty cells. Sign with a stable development identity. The TCC Accessibility grant is tied to the code signature, so ad-hoc rebuilds lose the permission on every build.
2. **M1 Core**: layout tree, frame math (gaps, header inset, ratios), reducer, rules matching. Full unit tests.
3. **M2 Engine + AX**: per-app observers, executors, echo suppression, rule-based placement, snap-back enforcement, unmanaged-window detection.
4. **M3 Tabs + header overlay**: tab strip, click to switch, split, expand and zoom, swap. Hotkeys.
5. **M4 Mouse**: drag-to-assign with preview, drag tab between headers, drag header to swap.
6. **M5 Workspaces + multi-display**: parking-corner selection, per-display workspace sets, display hotplug remap, orderly-quit restore, `Restore all windows`, startup reconciliation.
7. **M6 Config + persistence**: TOML hot reload with last-valid fallback, `state.json` per "State ownership", restore-hint matching, menu-bar UI, onboarding checks.
8. **M7 Release**: GitHub Actions build, Developer ID signing and notarization (optional for personal use, but it avoids Gatekeeper friction), personal Homebrew tap cask, README, and a block on the macOS title-bar buttons (see "Title-bar buttons").
9. **M8 Gridlock window buttons**: Gridlock's own close, minimize, and zoom controls replace the blocked macOS buttons (see "Title-bar buttons").

## Risks

- **Fight with apps that move themselves** (some Electron apps restore their own frame on launch). Mitigation: echo suppression plus a short placement retry window after `kAXWindowCreated`.
- **macOS updates break AX behaviour** (the Tahoe reports for yabai). Mitigation: no SIP dependency, few private calls, and a parked-mode fallback when a Space call is missing. Pin a test matrix to the current and previous macOS.
- **Native tab windows** can appear as several AX windows. The onscreen heuristic can fail in some apps. The fallback is the `native-tabs = "unmanaged"` rule.
- **Parked windows left offscreen** after a crash or a permission loss. Mitigation: startup reconciliation, `gridlock restore`, and the 1-px sliver recovery documented in the README.
- **Hidden tabs show in Mission Control and Cmd-Tab.** This is accepted for v1. The alternative, minimize, is slow and animates.

## Verification

- `swift test` in `Packages/GridlockKit` covers the reducer, frame math, the layout DSL parser, and rule matching.
- `swift test` also covers expand frames in nested trees, parking-corner selection for side-by-side, stacked, and offset display arrangements (including oversized windows and the no-safe-corner case), restore-hint matching with duplicate and changed titles, rejection of an exact-ID match for a stale record (changed boot or login session, dead or restarted owner process, reused window ID with a different bundle ID), and reload precedence. A regression case: while Gridlock is stopped, a window closes and the same process creates a replacement with the same ID. The replacement can be at a normal frame or minimized by the user. Confirm that Gridlock neither unparks nor unminimizes it when a cell or workspace is removed.
- Integration: launch `Fixtures/TestWindowApp` with a test config, then assert window frames through the AX API after each scripted command. Cover these cases: open, close, tab switch, split, expand, zoom, swap, drag reassign, workspace switch. The fixture also has a mode with a minimum size bigger than its cell, to test the overflow policy and confirm there is no resize loop.
- Persistence: split, swap, and manually move a rule-bound window. Then restart Gridlock, hot-reload an unchanged TOML, and hot-reload an edited TOML layout. Confirm the precedence table each time.
- Recovery: hide a workspace, then do each of these and confirm every window comes back: normal quit, `kill -9` followed by restart, `gridlock restore`, display removal, and Accessibility permission revoked (manual sliver recovery). Repeat with a forced no-safe-corner arrangement so the minimize fallback runs. In both runs, minimize one window by hand first and confirm it is still minimized after every recovery path. After `kill -9` in the minimize run, confirm that the windows show in the "Hidden by Gridlock before restart" menu and are not unminimized automatically.
- Native Spaces: switch to a second desktop and back, with full cells and with empty cells. Confirm that headers hide and come back, and that Gridlock does not move windows on the unmanaged desktop.
- Manual matrix on a real setup (one laptop display plus one external): Zed, Ghostty, Arc, Slack (Electron), Finder and Terminal with native tabs (create, switch, detach, close), System Settings (float). Check header stacking with a floating window, a zoomed cell, native fullscreen, and a native Space change. Confirm that header clicks leave focus in the active tab app. Unplug and replug the display. Restart Gridlock and confirm that windows go back to their cells.
- Format and lint: `swift-format` with the repo config in CI.

## M0 spike: how to run and results

Build and launch with `make run`. Run the unit tests with `make test`. Run a probe from the command line with `swift scripts/probe.swift <dump|spaces|new-tab|new-tab:<bundle-id>>`. Probe results go to `~/Library/Logs/Gridlock/spike.log`. The menu-bar icon (a 2×2 grid) has one menu item per probe.

Signing: `Config/Local.xcconfig` (gitignored) sets a stable Apple Development identity. Without it, the build is ad-hoc signed.

| Probe | How | Result |
|---|---|---|
| Accessibility grant | Launch, then grant in System Settings > Privacy & Security > Accessibility | PASS. Observers attached to all running apps. |
| Grant survives rebuild | `make run` again, and check for `permission: granted` with no new prompt | PASS. Granted at once after a rebuild with changed code. |
| List windows | "Dump windows" | PASS. See findings 6 and 7. |
| Move and resize | "Tile frontmost window: left half": requested and accepted frames match | PASS. Slack on display 2, exact frame. |
| `kAXWindowCreated` | Open a new window in any app, then check for `event: windowCreated` | PASS. See findings 1 to 3. |
| Min-size read-back | "Min-size probe" on Slack or System Settings, then check for `OVERFLOW` | PASS. Slack asked for 200×150 and accepted 668×400. AX returns success, so only the read-back finds the overflow. |
| Cross-app header order | "Attach header to frontmost window", then move, resize, and click other apps; check `header: PASS` | PASS. 19 of 19 normal-layer checks. A FAIL from Notification Centre (a non-normal layer) was a probe error, now filtered. The floating-level fallback is not needed. |
| Header click keeps focus | Click the header button, then check `header click: PASS` | PASS. 3 of 3, focus stayed in Slack. |
| Native-tab onscreen heuristic | Finder and Terminal: open 3 tabs, "Dump windows", switch tabs, detach one, close one | PARTIAL. Finder create and close confirm the plan heuristic (finding 8). Tab switch, detach, and Terminal move to the M2 compatibility tests. |
| Header removed when its window closes | Attach a header, then quit the app and close the window | PASS after a fix. The first run left an orphan header. Fix: on destroy and app quit, check that the window ID still exists (`windowExists`). |
| Space sentinel | Switch to another desktop and back, with and without windows | PASS. Display 1 reported suspend and resume on each switch, including the empty desktop. |

### M0 findings (amend M2 when it starts)

1. `kAXWindowCreated` also fires for non-windows. Chrome sent 18 `AXHelpTag` elements (link-hover status bubbles) and one `AXWindow/AXUnknown` popup in 5 minutes. M2 manages only `role == AXWindow` with `subrole == AXStandardWindow`. Other subroles float.
2. A new window is not onscreen when `kAXWindowCreated` arrives (`onscreen@0ms=false` in every case), but it is onscreen 300 ms later. The native-tab onscreen heuristic must sample after a settle delay, not on the event.
3. Chrome reused window ID 27919 for 4 different elements within 30 s, in the same process. This confirms the plan rule that a persisted `CGWindowID` alone never proves identity.
4. A destroyed AX element has no readable window ID, so the destroy event cannot say which window closed. Anything bound to a window (headers, cell slots) must check `windowExists(id)` after every destroy event and every app quit. M2 and M3 use this pattern.
5. Real minimum sizes are large: Slack accepted 668×400. Cells smaller than that overflow, so the overflow policy is a main path, not an edge case.
6. WhatsApp (a Catalyst app) reports its main window as `AXWindow/AXDialog`. A strict `AXStandardWindow` filter (finding 1) would float it. M2 also accepts `AXDialog` windows that have a zoom or full-screen button. M2 tests this rule.
7. `kAXWindows` lists windows on other native desktops: Claude and WhatsApp showed `onscreen=false` while they were on another desktop of display 1. This is observed, but not yet proven. M2 must not place a window that is not onscreen on the managed desktop.
8. Finder native tabs: "New Tab" creates a new `CGWindowID` at the same frame, onscreen at once. The previous tab leaves the `kAXWindows` list with no destroy event. When the window closes, every tab sends a destroy event. This matches the plan rule: a same-app window at the same frame replaces the window that went offscreen, in the same tab slot.
9. During a native Space switch, the header order check failed twice, because the target window was offscreen. This agrees with the plan rule that headers hide while a display is suspended. Header ordering must not run while its display is suspended.

## Next steps (resume here)

Current state: M8 is done (see "M7 result" and "M8 result" at the end). Next: create the GitHub repo and the tap, store notary credentials, and tag `v0.1.0`. Open items: `wasMinimizedByUser`. The M1 notes below are history.

Repository state: local git only, branch `main`, no remote, no CI. `App/` holds the real app (M2). The M0 probes are removed. The section "M0 spike: how to run and results" describes the old spike commands and log path; use the M2 commands below.

Setup on a new machine or a fresh clone:

1. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set your signing identity. Without it, the Accessibility grant resets on every build.
2. Run `make run`, then grant Accessibility to Gridlock once.
3. Run `make test` to check the package builds.

M1 (next session): add a `Core` target to `Packages/GridlockKit` (`Sources/Core`, `Tests/CoreTests`). Core has no AppKit or AX imports. Scope:

1. Model types: layout tree (`split(axis, ratios, children)` and `cell(id, name)`), cell contents (ordered window IDs and the active tab), rules, workspaces, and displays as plain values.
2. Frame math: from a layout tree, a display frame, the gap, and the header height to one frame per cell and one header frame per cell. Include the `expand-h`, `expand-v`, and `zoom` frames, and the "covered" set (see "Concept model").
3. The layout DSL parser for `h(0.6, cell:code, v(0.5, cell:web, cell:chat))`, with clear errors for bad input.
4. Rule matching: bundle ID and optional title regex, giving a workspace and cell or `float`. Apply the "Assignment precedence" rules.
5. The reducer `(State, Event) -> (State, [Effect])` for these events: window appeared (with role and subrole per findings 1 and 6), window gone, focus cell, move tab, swap, split, expand, zoom. Effects are set frame, raise, and show or hide header.
6. Unit tests for each item above, including nested-tree expand frames and ratio rounding to whole points.

M1 ends when `make test` passes with Core covering items 1 to 6. No window moves happen in M1. M2 connects Core to `GridlockAX` and applies M0 findings 1 to 9.

M1 result (done): `Packages/GridlockKit/Sources/Core`, product `GridlockCore`. Decisions that M2 must know:

- Core uses `CGRect` in AX coordinates (top-left origin), so the header is at `minY` of its cell. A display frame is the visible frame (no menu bar, no Dock).
- `reduce` renders the visible scene before and after the event and emits the difference: frame writes, then header hides and shows, then raises. At start, the engine applies `initialEffects(for:)`. Windows on hidden workspaces get no effects until M5 adds parking.
- `Event.windowAppeared` carries an optional `restoreHint`. M6 restore-hint matching fills it. Precedence: hint, then rule, then focused cell. A float rule applies only when no valid hint exists.
- `WindowInfo.isManageable` applies M0 findings 1 and 6. The onscreen check (findings 2 and 7) stays in the engine, because it needs a settle delay.
- `split` replaces the focused cell with a 50/50 split. The new cell ID is `<cell>-<n>`. Focus follows the moved tab. Every command except `expand` collapses an expanded cell first.
- Not in Core yet: an OS focus-changed event, tab select and next/previous, float toggle, and workspace switching. M2 and M3 add them as reducer events.

Open decisions for later milestones: a GitHub remote and CI (M7).

M2 result (done): `Packages/GridlockKit/Sources/Engine`, product `GridlockEngine`, plus `AppExecutor` in `GridlockAX`. Decisions that M3 must know:

- `Engine` is a `@MainActor` state machine. It talks to windows only through `WindowBackend`. `AXWindowBackend` is the real backend; the unit tests use a fake backend that queues completions.
- `WindowTracker` holds one `AppObserver` per regular app. All AX reads and writes run on the serial `AppExecutor` of the app. It applies findings 2 (300 ms settle delay), 3 (ID reuse check with `CFEqual`), and 4 (existence check after a destroy event).
- Echo suppression: the engine ignores moves while a write to that window is in flight, and moves within 1 pt of the expected frame. Other moves snap back, at most `Engine.maxSnapBacks` (3) times per placement. During a mouse drag, snap-back waits for mouse up.
- Overflow: when the app keeps a bigger size, the engine retries once, then anchors the window at the cell top-left with the accepted size. It keeps that size for the same cell size, so it does not loop. M3 shows the overflow badge.
- Native tabs (finding 8): a new window at the frame of a managed window that went offscreen takes its tab slot (`Event.windowReplaced`). OS focus changes send `Event.windowFocused`.
- Space sentinels are keyed by display UUID. A display that shows another desktop is suspended; on resume, the engine reads every placed window and snaps back the ones that moved.
- Header effects are ignored until M3. Display changes are logged only; M5 remaps them.

Config stopgap until M6 (removed in M6, except `managedApps`): each display gets one workspace with the layout from `defaults write com.duckrubberduck.gridlock layout '<dsl>'` (default `h(0.6, cell:main, cell:side)`). Rules come from `defaults write com.duckrubberduck.gridlock rules -array 'bundle.id=cell' 'bundle.id=float'`.

Commands: `swift scripts/probe.swift <command>` posts `com.duckrubberduck.gridlock.command`. Commands are `dump`, `focus:<dir>`, `move:<dir>`, `swap:<dir>`, `split:<h|v>`, and `expand:<h|v|zoom>`, where `<dir>` is `left`, `right`, `up`, or `down`. The log is `~/Library/Logs/Gridlock/gridlock.log`.

Safe manual tests: `defaults write com.duckrubberduck.gridlock managedApps -array com.apple.TextEdit` limits Gridlock to the listed apps. Without the key, Gridlock manages every regular app.

Manual check (2026-10-05, TextEdit only, two 3008×1692 displays): PASS for placement at start, snap-back after a scripted move, `move:right`, `focus:left`, `expand:zoom` on and off, `split:v`, a new window in the focused cell, window close, and app quit. Window close failed at first and was fixed: the window server keeps a closing window for about 260 ms (close animation), so the existence check after a destroy event saw it as alive. The tracker now checks again after 600 ms. In the first run, both TextEdit windows closed with no Gridlock action in the log; Gridlock has no close code path, and three more runs did not repeat it.

End-to-end checks: `make integration` builds the app and runs `GridlockIntegration`. It drives TextEdit and Finder with AX, synthetic mouse events, and Control-Arrow Space switches, and checks real frames and the `dump` output. All 7 checks pass three runs in a row: placement at start, snap-back, drag waits for mouse up, move/focus/zoom commands, Space switch suspend and reconcile, window close, and native-tab replacement (Finder). It needs Accessibility for the terminal and no open TextEdit windows; it skips the Finder check when Finder has windows. A synthetic Space switch needs a separate Control key-down and the fn and numeric-pad flags on the arrow key.

Left for M5: new windows go to the focused cell even when they open on another display.

M3 slice 1 result (header overlay):

- Core: `Event.focus(CellRef)` focuses a cell and keeps an expansion. `Event.selectTab(CellRef, index:)` activates a tab and focuses its cell. `Event.cycleTab(offset)` moves the active tab of the focused cell, with wrap-around.
- Engine: applies `showHeader` and `hideHeader` into header frames and exposes `headers` (cell, name, frame, tabs with bundle ID and title, active index, focus, overflow). Headers on a suspended display are hidden. `onChange` fires after every change the overlay shows. After a command, the active window of the focused cell takes keyboard focus through `WindowBackend.focus` (AXMain, AXRaise, then the app AXFrontmost attribute).
- AX: each window is watched for title changes next to the destroy watch; the tracker sends `Engine.titleChanged`.
- App: `HeaderOverlay` holds one borderless nonactivating `NSPanel` per visible header at `.normal` level, ordered just above the active window of its cell (M0 header probe). The SwiftUI header shows the tabs (app icon and title), split h/v, expand h/v, and zoom buttons, and an overflow badge. A button sends `focus` for its cell first, because Core commands act on the focused cell. Swap stays a hotkey only.
- Commands: `tab:next` and `tab:prev`. `dump` also logs one `dump: header` line per visible header.
- End-to-end: the new check finds the Gridlock panel at the main header frame and above the active TextEdit window, reads both tab titles from the dump, clicks the first tab, and checks the active window changes and TextEdit stays frontmost. All 8 checks pass two runs in a row.

M3 slice 2 result (hotkeys, M3 done):

- New module `GridlockHotkeys` (`Sources/Hotkeys`). `parseChord` reads `alt+shift+left` (modifiers `alt`/`option`, `shift`, `ctrl`, `cmd`; ANSI key positions). `parseCommand` (moved from the app) is the one command grammar for hotkeys, the command notification, and overrides. It adds `tab:next`, `tab:prev`, and `tab:1..9`. `defaultKeymap` holds the PLAN.md table except float, workspaces, and reload (M4–M6). `HotkeyCenter` registers the chords with Carbon `RegisterEventHotKey`. That needs no extra permission, and the key does not reach the frontmost app.
- Core: `Event.jumpToTab(index)` for the focused cell. `Event` is now `Hashable`.
- App: registers 28 hotkeys at engine start and logs chords that another app holds. Stopgap overrides until M6: `defaults write com.duckrubberduck.gridlock hotkeys -dict 'alt+tab' none 'ctrl+cmd+z' expand:zoom`. `none` removes a binding. An invalid override set falls back to the defaults and is logged.
- The default table moved to Magnet's `ctrl+alt` layout (see "Default keybindings").
- End-to-end: the new hotkeys check posts real key events (separate modifier key-downs, and fn plus numeric-pad flags on arrows, the same as the Space switch shortcut) for focus, move tab, next tab, jump to tab, zoom, and swap, and checks frames and the dump. All 9 checks pass three runs in a row.
- Visual check (2026-10-05, screenshot): headers show the app icon and title per tab, the active tab highlight, the right-hand controls, the accent border on the focused cell, and a header per new cell after `split:v`. An empty cell shows its name.
- Header order fix: an AX raise or an app activation finishes after the engine reports a change and puts the window above its panel (seen in 2 of about 8 runs; the panel stayed below). The overlay now orders all panels again 150 ms after each change and after every app activation. That pass waits while a mouse button is down, because a reorder during a window drag cancelled the drag in the end-to-end check.
- Fixture hardening: the hotkeys check fails when a snap-back happens during it, because that means another app also acted on a chord. Finder joins `managedApps` only when it has no windows, so the fixture never tiles the user's Finder windows (one run tiled an open "Recents" window before this fix).
- With Magnet running, every check passes three runs in a row except the hotkeys check, which fails by design with 2–4 snap-backs from Magnet. The native-tab check skips while Finder has windows.

M4 result (mouse, M4 done):

- Core has two new events. `assign(window, to: cell)` moves one window into a cell, makes it the active tab, and focuses the cell. `moveTab` now uses it. `swapCells(a, to: b)` swaps all tabs of two cells, and `swap` uses it. Both collapse an expanded cell and act only on active workspaces. `visibleCells(of:)` gives the cells a user can see, with the expanded geometry, for hit tests.
- The engine has one drag model, `DragItem` (`window` or `cell`), with `dragMoved`, `dragEnded`, `cell(at:)`, `dropTarget`, and `dropFrame`. The drop goes to the visible cell under the cursor. A drop on the source cell, outside every cell, or on a suspended display does nothing.
- Window drags: a move event while the left button is down records the window and updates the preview from the cursor. A change of size marks the drag as a resize, and a resize always snaps back. At mouse up, a moved window drops on the cell under the cursor; otherwise it snaps back. The mouse-up position comes from the event, because the cursor can move before the handler runs.
- Header drags: a tab drag (after 6 pt) moves its window, and a drag on the header background swaps the cells. The tab gesture is simultaneous with the tab button, because a high-priority drag gesture blocked tab clicks.
- Preview: one click-through panel at `.floating` level outlines the target cell in the accent colour.
- End-to-end check "mouse drops": a title-bar drag from main to side (the preview panel must be on screen before mouse up), a tab drag back, then two header drags that swap and swap back. It passed 6 runs in a row.
- Open: the header tab-click check failed once in 6 runs ("tab click did not change the active window") and passed on rerun. The cause is not known. Watch it in M5. Tab reorder inside one header is not in M4.

M5 result (workspaces and multi-display, M5 done):

- Core: `Workspace` has a `home` display and remembers its last focused cell. New events: `activateWorkspace(name)`, `moveToWorkspace(name)` (focus stays), `moveToDisplay(offset)` (displays ordered left to right, with wrap-around), and `displaysChanged(displays, added:)`. Focusing a window of a hidden workspace (cmd-tab, Dock) shows that workspace.
- Parking: `parkingCorner` picks bottom-right, then bottom-left; a corner is safe when a display-sized window parked there misses every other display. With no safe corner, hidden windows minimize. The scene diff emits `park`, `minimize`, and `unminimize` effects. macOS lifts a parked window until its title bar is on screen (about 32 pt above the bottom), and the engine accepts and records that frame.
- Engine: hide records (window, pid, bundle ID, title, method, parked frame, restore frame) go to `onHide` before each hide and again after each unhide write completes. `restoreAll` unhides everything and turns management off.
- App: `workspacesPerDisplay` (default 3) workspaces per display, numbered from 1 across the displays. `state.json` in `~/Library/Application Support/Gridlock` holds the boot time and the hide records with each owner's process start time. Every orderly quit (menu, Apple event, logout, SIGTERM) restores hidden windows first, with a 3 s limit. `Restore all windows` (menu, `restore` command, `Gridlock --restore`) restores and stops management. At start, recovery unparks a window only when boot time, pid and process start, bundle ID, window ID, title, and the parked frame all match. Matching minimized windows stay minimized and show in "Hidden by Gridlock before restart (N)". A display change remaps workspaces and reinstalls the Space sentinels.
- Fix found by the end-to-end run: calling `NSApp.terminate` from the SIGTERM main-queue block deadlocked the quit, because the nested run loop of `.terminateLater` cannot drain the main queue from inside a main-queue block. The handler now goes through `RunLoop.main.perform`.
- End-to-end: five new checks (workspace switch, send to workspace, quit restore, `kill -9` then startup recovery, restore all). All pass; the hotkeys check still fails while Magnet runs, by design.
- Not done: `wasMinimizedByUser` (a window the user minimizes stays an unmanaged minimized window, it is not tracked as an inactive tab). Display hotplug is covered by unit tests only, because the fixture cannot unplug a display. The active workspace per display is not kept across restarts (M6 `state.json`).

M6 result (config and persistence, M6 done):

- New module `GridlockConfig` (`Sources/Config`): the TOML subset parser, `parseConfig` with validation (the message names the table and key), `planWorkspaces` (generated or configured workspaces, saved layout edits), the `state.json` model, and `matchHint`.
- Core: new events `toggleFloat` and `reconfigure(settings, workspaces:, rules:)`. Reconfigure keeps every window: an old cell merges into the same cell, else into the first cell of its workspace, else into the first workspace of its display. It keeps the active workspaces, expansions, and focus that still exist. Workspace commands take a position (`workspace:2`) when no workspace has that name. `Layout.dsl` writes a layout back as DSL.
- Engine: `restoreHint` is asked for each new window with its creation order (the rank of its ID among the app's managed windows). Floating windows get no placements and no snap-back. The tracker scans windows in ID order.
- App: `ConfigLoader` polls `gridlock.toml` once per second (an atomic-rename save replaces the file, which breaks an FSEvents file watch). An invalid file keeps the last valid config, logs the error, and the menu shows it. A reload sends `reconfigure` and registers the keymap again; changes to `managed-apps` apply after a restart. `StateStore` writes `state.json` only when it changes: hide records, layout overrides, restore hints, and the visible workspaces (focused last). Hints of windows whose app quit stay pending (at most 100), so an app relaunch places its windows by title or creation order.
- Kept cells: a window that the user moves and leaves in place for `Engine.keepDelay` (10 s) makes its cell the kept cell of the app. `state.json` stores it per display setup, by bundle ID, so it survives an app that closes its window before it quits. A new window takes the first match: an `openHere` cell, a rule, the kept cell when its workspace shows, the cursor cell in snap mode (an app with a blueprint slot skips it), a restore hint, a blueprint slot.
- Menu (rebuilt on open): status, config state or error, a dropped-edit notice, Workspaces (visible ones checked), Setup checks, Reload config, Open config, Restore all, Hidden before restart, Dump, Open log, Quit.
- Setup checks (menu and log): Accessibility, "Displays have separate Spaces" off with two or more displays, Stage Manager off, edge tiling off, and a safe parking corner per display. A failing check opens its System Settings pane.
- End-to-end: three new checks (hot reload of a ratio, an invalid file keeps the last valid config, and a split that survives a restart and an unchanged reload, returns its window through a restore hint, and drops after a TOML layout edit). The fixture writes its own `gridlock.toml` and starts with an empty `state.json`, and puts the user's files back. Gridlock now restores the visible workspaces at start, so the fixture shows workspace 1 after each launch. All pass; the hotkeys check still fails while Magnet runs, by design.
- Not done: the menu does not show the config path or the setup checks before the first open.

Divider drag:

- A divider is the gap between two adjacent children of one split. Its ID is the last cell before the gap and the first cell after it (`DividerID`). `moveDivider` gives the child before the gap the change, and the other children keep their proportions. No child gets smaller than 10 % of the split.
- `HeaderOverlay` keeps one strip panel per divider, ordered above the windows next to it. The reason is the resize edge of a window, which reaches about 4 pt into the gap. An unrelated window that covers the gap between two neighbours stays above the strip and gets its own clicks.
- During the drag, the engine keeps one write in flight per window and holds overflow retries. `resizeEnded` settles the windows that did not accept their size, and saves the ratios once. A paused display settles at resume.
- Limit: with a gap under 8 pt, the strip covers up to 4 pt of each neighbour, headers included.

M7 result (release and title-bar block, M7 done):

- Title-bar block: `AXElement.titleBarButtonsFrame` is the union of the close, minimize, zoom, and full-screen button frames. The engine reads it once per window through the backend (`readTitleBarButtons`, an offset from the window origin) and reports it in `Header.titleBarButtons`, at the placement frame. It is `nil` while a write is in flight, during a drag, and while the window is parked, so the block never sits at a stale position. `HeaderOverlay` keeps one block panel per header, ordered above the active window like the header. `BlockView` dims the buttons, swallows clicks (`acceptsFirstMouse`), and sets `operationNotAllowed` from an `.activeAlways` tracking area. Only the active tab of a cell gets a block, because the other tabs are behind it.
- Release: `scripts/release.sh <version>` (also `make release VERSION=`) builds Release with the Developer ID identity, hardened runtime, and a secure timestamp. It notarizes with a `NOTARY_PROFILE` keychain profile or an App Store Connect API key, staples, zips, and writes `.build/release/gridlock.rb` from `packaging/gridlock.rb` with the version and SHA-256. Tested locally with the Apple Development identity and no notarization. The Developer ID key needs a one-time keychain "Always Allow" for `codesign`; without it the script waits on a prompt.
- CI: `.github/workflows/ci.yml` runs `make test` and `make build` on `macos-26` for pushes and pull requests. A `v*` tag also imports the certificate from secrets, runs the release script, and publishes a GitHub release with the zip and the cask. The integration checks stay local, because they need Accessibility and a desktop.
- README: install, first start and setup checks, header and keys, config, recovery, limitations, and development commands.
- End-to-end: new check "title-bar buttons are blocked" (a panel is over the TextEdit zoom button, a click leaves the frame unchanged for 1.5 s, and the panel comes back after a workspace switch).
- Not done: no remote, so CI has not run and no release exists. The repo `gusfune/gridlock` and the tap `gusfune/homebrew-tap` in the cask and README are assumptions.

M8 result (Gridlock window buttons, M8 done):

- Each header starts with close, minimize, and zoom, in the macOS colours, with the symbol on hover. Close calls `Engine.close`, which presses the AX close button through the backend, so the app can still ask to save. Minimize shows the next tab, so the window stays in the cell as a background tab; it is off in a cell with one tab. Zoom sends `expand(.zoom)`, and a second click returns. The zoom control on the right of the header moved into this group.
- End-to-end: new check "header minimize and zoom buttons". The window-close check now closes the window with the header close button. The fixture tab coordinates moved right by the 68-pt control group.

Settings hotkeys result (branch `feat/settings-hotkeys`):

- Settings has a Hotkeys tab for next and previous tab, move tab left, right, up, and down, and split h and v. Each row has a recorder and a remove button. "Reset to defaults" removes `[keys]`.
- `chordText` writes a key press as canonical chord text. `rebinding` returns the new `[keys]` table: it unbinds the old chords of the command, drops overrides equal to the default, and throws `chordInUse` unless the caller names the owner to replace. `replacingTable` rewrites one TOML table. `editingKeys` validates the file before and after the edit.
- The app reads `gridlock.toml` from disk for each edit and writes nothing when the file is invalid or changed meanwhile. Hotkeys are off while a recorder listens, because Carbon takes a registered chord first. A reload during recording does not register them. The recorder stops on capture, Escape, a tab change, window close, and loss of focus.
- Unit tests: 9 new (144 total).

## M9 plan: blueprints and the empty-cell state (branch `feat/blueprints-empty-box`)

Status: planned, not started. Decisions from the user (2026-10-08): blueprint cells follow the existing empty-cell rules (no pinning); blueprints come built-in and from `gridlock.toml`; the entry points are the menu and onboarding.

### Feature 1: blueprints

A blueprint is a starting layout with app slots. The user applies it to the active workspace of one display. Gridlock replaces the layout and moves the open windows into the cells that match their apps. New users get a working grid without writing DSL.

Model (`Sources/Core/Blueprint.swift`, pure, no AppKit):

- `Blueprint` has `name`, `summary`, `layout: Layout`, and `slots: [CellID: [String]]`. A slot is an ordered list of bundle IDs.
- `AppGroup` holds named bundle ID lists, so blueprints share them: `browser` (Safari, Arc, Chrome, Firefox, Zen), `editor` (Zed, VS Code, Cursor, Xcode), `terminal` (Ghostty, iTerm2, Terminal, WezTerm), `chat` (Slack, Discord, Messages), `mail` (Mail), `calendar` (Calendar, Fantastical), `notes` (Notes, Obsidian). Each bundle ID is unverified until checked on a real install.
- Built-in set (first draft):
  - "Focus": `h(0.65, cell:editor, cell:browser)`.
  - "Code": `h(0.55, cell:editor, v(0.5, cell:browser, cell:terminal))`.
  - "Comms": `h(0.5, cell:chat, v(0.5, cell:mail, cell:calendar))`.
  - "Columns": three equal columns, no slots.
  - "Quarters": a 2×2 grid, no slots.
  - "Wide": `h(0.25, 0.5, cell:left, cell:center, cell:right)` for ultrawide displays.

Custom blueprints (`gridlock.toml`):

```toml
[[blueprint]]
name = "dev"
summary = "Editor, browser, and a terminal"   # optional
layout = "h(0.6, cell:code, v(0.5, cell:web, cell:term))"
slots = [
  "code = @editor",
  "web = company.thebrowser.Browser, @browser",
  "term = com.mitchellh.ghostty",
]
```

- The TOML subset has no inline tables, so a slot is one string: `<cell> = <app>, <app>, ...`. `@name` expands to an `AppGroup` list in place. Duplicates after expansion are dropped; the first position wins.
- Validation in `parseConfig` (the message names the table and key): `name` and `layout` are required, names are unique, each slot cell exists in the layout, a cell has at most one slot, `@name` is a known group, and unknown keys are errors.
- A custom blueprint with the name of a built-in replaces it. Custom blueprints come first in every list, in file order.
- `Config.blueprints` holds the merged list. A hot reload updates the menu on the next open.
- The config template (`createTemplateIfMissing`) gets one commented `[[blueprint]]` example. The README config section documents the table.

Apply flow:

1. The user picks a blueprint for a display (menu or onboarding).
2. The app resolves the target workspace: the active workspace of that display.
3. The engine builds the placement. It owns `infos`, so it knows the bundle ID of each window. For each window of the workspace, the first slot whose list holds its bundle ID takes it. Remaining windows fill empty cells in depth-first order. Windows left after that join the cell closest to their old centre as tabs (the same rule as `reconfigure`).
4. The engine sends a new event `applyLayout(workspace:, layout:, placements: [WindowID: CellID], slots:)`. The reducer stays pure: it replaces the layout, clears the expansion, moves each window, and focuses the first cell. A window with no placement goes to the first cell, so no window is dropped.
5. `saveState` stores the layout as a normal layout override. A later TOML layout edit drops it, by the existing precedence rule.

Slots after apply:

- `Workspace` gets `slots: [CellID: [String]]`. They act as session rules for new windows, below `[[rule]]` and above the focused-cell default. An app that launches later lands in its blueprint cell while that cell exists.
- `StoredLayout` gets an optional `slots`, next to `tabs`. Old `state.json` files decode with it empty.
- Cells keep the existing empty-cell rules. A blueprint cell that loses its last window goes away, and its slot goes with it. A blueprint cell that is still empty at the next start goes away with the startup `removeEmptyCells` pass, about 8 s after launch. The user re-applies the blueprint to get the full grid back. This is the accepted cost of no pinning.
- A split cell keeps its slot. A new half has no slot.

Entry points:

- Menu: each display section gets "Apply blueprint…", which opens a window centred on that display. The window shows a card per blueprint (custom first) with a preview, Apply, and "Reset to config layout". The choice applies to the workspace visible on that display. Reset is the undo.
- Onboarding: a fourth page after permissions, "Pick a starting layout", with a preview per blueprint and a "Skip" button. The choice applies to the main display after the engine starts and the first window scan is done.
- `BlueprintPreview` (SwiftUI) draws a `Layout` as rounded rectangles from `FrameMath`, with the icon of the first installed slot app in each cell. The onboarding page uses it. A settings pane can reuse it later.

Files: new `Core/Blueprint.swift` and `App/BlueprintPreview.swift`; edits in `Core/State.swift`, `Core/Reducer.swift` (event, slot step in `place`), `Config/Config.swift` (`[[blueprint]]`), `Config/StateFile.swift`, `Config/Workspaces.swift`, `Engine/Engine.swift` (`applyBlueprint`), `App/AppController.swift` (menu), `App/ConfigLoader.swift` (template), `App/WelcomeWindow.swift`, and `README.md`.

### Feature 2: the empty-cell state

Today an empty cell shows only its header with the cell name. The cell body shows whatever is behind it, so the user cannot see the cell. An empty cell stays on screen in these cases: the last cell of a workspace, the new half of a split, a split that left the source cell empty, and a blueprint cell that no window filled yet. A cell whose last window closed is removed and gets no empty state.

Engine:

- `Header` gets `bodyFrame: CGRect?`: the cell frame minus the header, in AX coordinates, only when the cell is empty. It is `nil` for a cell with tabs.
- `Header` gets `slotApps: [String]`: the installed apps of the cell slot, in order.

Overlay (`App/HeaderOverlay.swift`, plus a new `App/EmptyCellView.swift`):

- Each header entry gets a fourth panel, `placeholder`. It shows only when `bodyFrame` is set and hides with its header (covered by an expansion, suspended display, hidden workspace).
- The placeholder sits at the desktop-icon level plus one. It is above the desktop and below every app window, so it never covers an unmanaged or floating window. The header panels keep their current ordering.
- Content: a dashed outline that follows `isRounded`, a `square.dashed` symbol, the title "Drop a window here", and the line "Drag a window or tab in, or click to send the next new window here."
- A click focuses the cell (`.focus(ref)`). The reducer already places the next new window in a focused empty cell.
- With slot apps, the view shows up to three app buttons ("Open Zed"). A button launches the app through `NSWorkspace`. The slot rule places its new window in this cell.
- Small cells (under about 160 × 100 pt) show only the symbol. The text never overflows the cell.
- WCAG: the panel has an accessibility label ("Empty cell editor. Drop a window here."), each app button has a label, the buttons are at least 44 × 44 pt, and focus-visible rings show. No animation, so `prefers-reduced-motion` needs no branch.
- During a drag, the existing drop panel at floating level covers the placeholder. No change to drag handling.

### Tests

- Core: `applyLayout` moves windows to their placements, drops none, and clears the expansion. A new window of a slot app lands in its slot cell. A TOML rule beats a slot. A blueprint cell that loses its last window is removed with its slot.
- Config: `[[blueprint]]` parses, `@group` expands, and each validation error has a test (missing name, duplicate name, unknown cell, two slots for one cell, unknown group, unknown key, bad slot string). A custom blueprint replaces a built-in of the same name. Every built-in blueprint is valid. `StoredLayout` round trip with `slots`, and an old `state.json` without it decodes.
- Engine: `headers` reports `bodyFrame` for an empty cell and `nil` for a cell with tabs. `applyBlueprint` places windows by bundle ID, then fills empty cells, then tabs the rest.
- End-to-end (`make integration`): apply "Code" with three fixture windows and check each frame. Split a cell and check that the placeholder panel is in the CG window list at the body frame, below the fixture window.
- Run `make test`, `make build`, and `make integration`. Run `swift-format` on the changed files.

### Order of work

1. Empty-cell state (feature 2). It is small, it has no dependency, and feature 1 reuses it.
2. Core: blueprint model, built-ins, `applyLayout`, slots, persistence.
3. Config: `[[blueprint]]` parsing, validation, merge, template, README.
4. Engine `applyBlueprint` and the menu entry.
5. Preview view and the onboarding page.

### Later

- A Blueprints pane in Settings that reuses `BlueprintPreview`.
- A `blueprint:<name>` hotkey command.

## M10: config sync with iCloud Drive (release 1.2.0)

Status: built on 2026-12-08, not released. Request from the user: "create a reader for toml to iCloud, if they diverge, override with one (prompt the user which one to use)".

### Design

- Gridlock still reads only `~/.config/gridlock/gridlock.toml`. `ConfigLoader` does not change.
- With sync on, `CloudConfigSync` (`App/CloudConfigSync.swift`) mirrors the file to `~/Library/Mobile Documents/com~apple~CloudDocs/Gridlock/gridlock.toml` (iCloud Drive > Gridlock). Gridlock is not sandboxed, so this needs no entitlement and no provisioning profile.
- Sync runs at launch, at wake, after the loader sees a local change, and when the iCloud folder changes (a `DispatchSource` folder watch, no timer). A run that finds the same modification dates as the last run does nothing. `configSyncAction` (`Sources/Config/ConfigSync.swift`, pure) compares the two copies with the content of the last sync (UserDefaults `iCloudConfigSyncBase`):
  - The copies match: nothing.
  - One copy is missing: the other copy fills it.
  - Only one copy changed since the last sync: it replaces the other.
  - Both changed, or there is no last sync: an alert asks "Keep iCloud Copy" (default) or "Keep This Mac's Copy". The other copy is replaced.
- The loader sees a replaced local file on its next one-second poll and reloads.
- An evicted iCloud file (`.gridlock.toml.icloud`) starts a download and syncs nothing. Without this check, the local copy would replace the iCloud copy.
- iCloud reads and writes go through `NSFileCoordinator`.
- The choice is per Mac (UserDefaults `iCloudConfigSync`, off by default) in Settings > Advanced > "Sync with iCloud Drive". Turning sync off forgets the last sync, so turning it on again asks when the copies differ.
- The menu shows "iCloud: in sync", "downloading", "turn on iCloud Drive", or the sync error.
- `make integration` turns sync off while it runs, so the fixture config never reaches iCloud.
- Only `gridlock.toml` syncs. `state.json` and all UserDefaults stay on each Mac.

### Manual checks (two Macs, one Apple Account)

1. Turn sync on, on Mac A. The file appears in iCloud Drive > Gridlock.
2. Turn sync on, on Mac B with a different local file. The alert asks. Pick "Keep iCloud Copy": Mac B gets Mac A's layouts.
3. Edit on Mac A. Mac B reloads after the iCloud delay, with no alert.
4. Take both Macs offline, edit on each, reconnect. The alert shows on the Mac that syncs second.
5. Run `brctl evict` on the iCloud copy on Mac B and edit on Mac A. The menu shows "downloading", then the new config loads.

### Open points

- Unverified: `startDownloadingUbiquitousItem` with no entitlement. If it fails on a real Mac, run `/usr/bin/brctl download`.
- Risk: on a new Mac, iCloud can be slow to list the file. If the local file exists and the iCloud file and its placeholder do not exist yet, the local copy goes to iCloud. iCloud then keeps both versions as a conflict.
- The iCloud Drive path is not public API. It is defined once, in `CloudConfigSync`.
