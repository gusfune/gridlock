<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="App/Assets.xcassets/AboutIcon.imageset/icon-dark.png">
    <img src="App/Assets.xcassets/AboutIcon.imageset/icon-light.png" alt="Gridlock icon: a blueprint grid with a window locked into its top-right cell" width="160" height="160">
  </picture>
</p>


# Gridlock

Tiling window manager for macOS 14+.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/hero-dark.png">
  <img src="docs/media/hero-light.png" alt="Gridlock Code blueprint: TextEdit with two tabs on the left, Safari top right, Terminal bottom right, each cell with a header" width="800">
</picture>

- Fixed grid of cells per workspace.
- Rules send each app to its home cell.
- More than one window in a cell shows tabs.
- A window that leaves its cell snaps back.
- Inspired by [Hyprland](https://hypr.land).
- Personal project of Gus. Features change without notice.
- Built in public. Fork it under the [license](#license).

## How it works

- New window, no rule: goes to the focused cell if it is empty or has tabs. Otherwise the cell splits.
- Snap mode: a new window joins the cell under the mouse, with no split. Rules, apps you moved, and blueprint slots come first. Off by default, `snap-to-cursor`.
- Moved apps: move a window and leave it there for 10 s. New windows of that app then open in that cell, if its workspace shows. A `[[rule]]` wins.
- Rule, restore, or drag: stacks as a tab.
- Every 10 s: puts back moved windows. An app that wins 3 times keeps its spot for 1 min.
- Browser split: moves only the active tab (Chrome, Brave, Safari, English menus). Off with `split-browser-tabs = false`.
- APIs: public Accessibility API, plus private calls for window IDs, Spaces, and the header cursor. No SIP changes.

## Install

- Needs macOS 14 or later on Apple silicon.
- Homebrew:

```sh
brew tap gusfune/tap
brew trust --cask gusfune/tap/gridlock
brew install --cask gusfune/tap/gridlock
```

- Or download `Gridlock-<version>.dmg` from GitHub releases. Drag `Gridlock.app` to `Applications`.
- Gridlock updates itself. See [Updates](#updates).
- From 1.0.0 or 1.1.0: install 1.1.1 or later by hand once. Gridlock 1.1.1 has a new bundle ID, so the old updater cannot install it. Then grant Accessibility again.
- Not on the Mac App Store. The sandbox blocks window control, and App Review rejects private APIs.
- From source (needs Xcode):

```sh
brew install xcodegen
make run
```

- Keep Accessibility across rebuilds: copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set your signing identity.

## First start

1. Open Gridlock. It runs in the menu bar.
2. Pick a layout, or "Keep my layout".
3. Choose whether to send anonymous crash reports (off by default). See [Telemetry](#telemetry).
4. Allow Accessibility. Screen Recording is optional (tab previews, corner fill).
5. Click "Start using Gridlock".
6. Fix any failed check in the Setup submenu.

<img src="docs/media/welcome.png" alt="Welcome window, Pick a starting layout page with the six blueprints" width="480">

Setup checks:

- Accessibility on.
- Mission Control "Move left/right a space" shortcuts on.
- One Space per workspace on each display.
- Stage Manager off.
- macOS edge tiling off.
- Parked mode only: "Displays have separate Spaces" off, and a free bottom corner per display.

<img src="docs/media/setup.png" alt="Gridlock menu with the control tiles and the Setup submenu, all checks passed" width="480">

## Workspaces and Spaces

- Workspace N is Space N of its display. Each Space has its own grid.
- "Send to workspace N" carries the window to that Space.
- A full-screen Space, or a Space with no workspace, pauses that display.
- `workspaces = "parked"`: hide inactive workspaces in a display corner. Applies at next start. Also the fallback when the Space calls fail.

## Use

Header, left to right:

- Tabs: click to show, drag to move.
- Orange alert: window too big. Click to grow the cell.
- Tabs toggle, lock, split, expand.
- Lock: a fixed grid. New windows join a cell as tabs, and empty cells stay. Only you split it. Per workspace. The tabs toggle hides.
- Remove cell (empty cells only).
- Header style: background and tint, per cell.

<img src="docs/media/header.png" alt="A cell header: two tabs, then the tabs toggle, split, expand, and style controls" width="800">

Mouse:

- Drag a header onto a cell: swap cells.
- Drag a title bar onto a cell: move the window.
- Drag the gap between two cells: resize them. The other cells of that row or column share the change.
- Click an empty cell: the next window goes there.
- "Recently seen here": an empty cell of a fixed grid shows the apps of that cell, then of that workspace. Apps you open most come first, then apps whose windows were there last. A click moves the app's front window there, or opens the app there. A window on another Space does not move: macOS shows its Space instead. Right-click an icon to pin or hide the app in that cell. "Pin" moves it to the front of the "Open <app>" buttons (at most three pins, right-click to unpin). "Hide" removes it until you right-click the empty cell and choose "Reset Hidden Apps".

Menu:

- "Apply blueprint…": Focus, Code, Comms, Columns, Quarters, Wide.
- "Re-place all windows": fix lost windows. Runs by itself after display changes.
- "Manage <app>": toggle the frontmost app. All regular apps are managed by default.
- Tiles: Focus Border, Tab Previews, Fade Tints, Random Tints, Rounded Corners, Fill Corners, Browser Tabs, Snap Mode, Control Socket.

<img src="docs/media/blueprints.png" alt="Apply blueprint window with the Code blueprint selected" width="480">

Other:

- Window buttons are covered. Click the lock to show them for 15 s.
- Never managed: always-on-top windows, apps with no bundle ID.
- Hold a shortcut's modifiers to see key hints on tabs.
- Scratchpad: not saved across restarts.
- Tab previews need Screen Recording.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/tabs-dark.png">
  <img src="docs/media/tabs-light.png" alt="Key hints on every tab while Control-Option is held" width="800">
</picture>

## Keys

- Defaults follow Magnet. Turn off Magnet shortcuts if both run.
- Change keys in Settings > Hotkeys. This rewrites `[keys]` and drops its comments.
- `tabs:toggle` and `cell:remove` have no default keys.

| Keys | Command |
|---|---|
| Ctrl-Opt-Arrow | Move the window to the next cell |
| Ctrl-Opt-Shift-Arrow | Focus the next cell |
| Ctrl-Opt-Shift-Cmd-Arrow | Swap with the next cell |
| Ctrl-Opt-Return | Zoom the cell |
| Ctrl-Opt-H, Ctrl-Opt-V | Expand the cell horizontally or vertically |
| Ctrl-Opt-\\, Ctrl-Opt-- | Split the cell horizontally or vertically |
| Ctrl-Opt-Tab, Ctrl-Opt-Shift-Tab | Next or previous tab |
| Ctrl-Opt-1 to 9 | Show tab 1 to 9 |
| Ctrl-Opt-Cmd-1 to 9 | Show workspace 1 to 9 |
| Ctrl-Opt-Shift-1 to 9 | Send the window to workspace 1 to 9 |
| Ctrl-Opt-Cmd-Left, Right | Send the window to the previous or next display |
| Ctrl-Opt-Space | Float the window, or tile it again |
| Ctrl-Opt-` | Show or hide the scratchpad |
| Ctrl-Opt-Shift-` | Move the window to the scratchpad, or tile it again |
| Ctrl-Opt-Shift-R | Reload the config |

## Control socket

- Turn on "Control socket" in the menu.
- Socket: `~/Library/Application Support/Gridlock/gridlock.sock`. Only your user can connect.
- Protocol: one JSON object per line. See [docs/ipc.md](docs/ipc.md).

```sh
printf '{"query":"state"}\n' | nc -U ~/Library/Application\ Support/Gridlock/gridlock.sock
```

## Raycast

- `raycast/` has a "Grid: …" command for each key.
- Load: `npm install` and `npm run dev` in `raycast/`.
- "Grid: Find Window" needs the control socket.

## Config

- File: `~/.config/gridlock/gridlock.toml`. Reloads on save.
- Settings > Advanced > "Open config" makes a template.
- An invalid file keeps the last valid config. The menu shows the error.
- Sync between Macs: Settings > Advanced > "Sync with iCloud Drive". The copy is in iCloud Drive > Gridlock. When both copies changed, Gridlock asks which one to keep. Layout edits (`state.json`) and settings outside the file stay on each Mac.

```toml
gap = 8                                   # points, 0 to 200
header-height = 24
rounded-corners = true
corner-fill = false                       # needs Screen Recording
split-browser-tabs = true
snap-to-cursor = false                    # true: a new window opens in the cell under the mouse
layout = "h(0.6, cell:main, cell:side)"   # h splits left to right, v top to bottom
workspaces-per-display = 3   # parked mode, or with no Space counts
workspaces = "spaces"         # or "parked"
# managed-apps = ["com.apple.TextEdit"]   # omit to manage all regular apps
# ignored-apps = ["net.whatsapp.WhatsApp"] # never manage these apps

[[workspace]]
name = "dev"
display = "main"                          # or 1, 2, ... from the left
layout = "h(0.6, cell:code, v(cell:web, cell:chat))"

[[rule]]
app = "com.tinyspeck.slackmacgap"
cell = "chat"                             # also: title (regex), workspace, scratchpad

[[rule]]
app = "com.apple.systempreferences"
float = true

[[blueprint]]
name = "Writing"                          # a built-in name replaces the built-in
summary = "Notes beside a browser"
layout = "h(0.6, cell:notes, cell:web)"
slots = ["notes = @notes", "web = @browser, com.apple.Preview"]

[keys]
"ctrl+alt+tab" = "none"                   # remove a binding
"ctrl+cmd+z" = "expand:zoom"
```

- Slots: bundle IDs or `@browser`, `@editor`, `@terminal`, `@chat`, `@mail`, `@calendar`, `@notes`.
- Settings window: Cmd-, in the menu. Settings with a TOML key write to the file.
- Display menu: "Split ratio" and "Fixed grid" (no auto splits) per visible workspace.
- Layout edits save to `~/Library/Application Support/Gridlock/state.json`, per display setup.
- A TOML layout change replaces the saved edits of that workspace.

<img src="docs/media/settings.png" alt="Settings window, Appearance tab" width="560">

## Telemetry

**Gridlock never puts personal data in a crash report. Reports hold no name, none of your file names or paths, no window titles, and no ID that links two reports to the same Mac. Sentry, which receives the reports, is set not to store IP addresses.**

Crash reports are off by default. Turn them on in the Welcome window or in Settings > Behaviour. Gridlock sends a report only when it crashes or stops on an uncaught exception.

Sent:

- Crash stack traces: code names, and the names of macOS and Gridlock code libraries such as AppKit. Other libraries show as `[image]`.
- The crash type, a code name such as `EXC_BAD_ACCESS`.
- macOS version, Gridlock version, and Mac model.

Never sent:

- Crash or error messages, file names, or paths.
- Window titles, or the contents of windows and apps.
- Your name, user name, or a device ID.
- What you do in Gridlock.

Turning it off stops new reports at once. Reports made before can still send until Gridlock quits; the next launch deletes them. Builds from source never send reports.

To turn reports off from the command line, quit Gridlock, run `defaults write com.duckrubberduck.gridlock telemetryEnabled -bool false`, then open Gridlock.

## Updates

Official releases update through [Sparkle](https://sparkle-project.org) from the GitHub releases of this repo. On the second launch, Gridlock asks whether to check automatically. Change the answer in Settings > Behaviour, or use "Check for Updates…" in the menu.

- Changes per version: [CHANGELOG.md](CHANGELOG.md).
- A check asks GitHub for `appcast.xml` once a day. GitHub sees your IP address and the Gridlock version. Nothing else is sent.
- Gridlock asks before it installs an update. The install quits Gridlock, which gives back hidden windows first.
- Each update has an EdDSA signature and the same Developer ID signature, so the Accessibility grant stays.
- Builds from source never check.
- Homebrew: the cask is marked `auto_updates`, so `brew upgrade` leaves Gridlock to Sparkle.

To turn checks off from the command line, quit Gridlock, run `defaults write com.duckrubberduck.gridlock SUEnableAutomaticChecks -bool false`, then open Gridlock.

## Recovery

- Parked windows go back on quit, or at next start after a crash.
- Stuck window: drag the 1-pixel sliver at a bottom corner, or use Window > Zoom.
- "Restore all windows": shows everything, stops tiling until next start.
- Log: `~/Library/Logs/Gridlock/gridlock.log`. "Dump state to log" is in Settings > Advanced.

## Limitations

- Hidden tabs still show in Mission Control and Cmd-Tab.
- Space switches play the macOS animation.
- "Send to workspace" can fail on custom title bars ("carry failed" in the log).
- Windows on unvisited Spaces join on first visit.
- Some apps confuse native tab tracking.
- Restore matches by title. Repeated titles can land in the wrong cell.
- Native full-screen windows are not tiled.

## Develop

| Command | Result |
|---|---|
| `make build` | Debug build to `/Applications` |
| `make run` | Build and start |
| `make test` | Unit tests |
| `make integration` | End-to-end checks. Do not touch the mouse. |
| `make format` | swift-format |
| `npm test` in `raycast/` | Raycast tests |
| `make release VERSION=x.y.z` | Signed, notarized zip, dmg, Sparkle `appcast.xml`, and cask. Needs `TEAM_ID`, `NOTARY_PROFILE`, and the Sparkle key in the keychain. Upload the zip, dmg, and `appcast.xml` to the release. |

Design notes: `PLAN.md`.

## License

- AGPL-3.0-only. See [LICENSE](LICENSE).
- Share changes under the same license, also for network use.
- `raycast/` is MIT. The Raycast Store accepts only MIT.
