<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="App/Assets.xcassets/AboutIcon.imageset/icon-dark.png">
    <img src="App/Assets.xcassets/AboutIcon.imageset/icon-light.png" alt="Gridlock icon: a blueprint grid with a window locked into its top-right cell" width="160" height="160">
  </picture>
</p>

# Gridlock

Gridlock is a tiling window manager for macOS 14 and later. You define a fixed grid of cells for each workspace. Rules send each app to its home cell. A cell with more than one window shows its windows as tabs in a header above the cell. A window that moves out of its cell snaps back. Gridlock also checks every 10 seconds that each window is in its cell, and puts back any window that moved with no notice, for example an app that you show again after Cmd-H. An app that keeps moving its window wins after three tries, and Gridlock tries its cell again a minute later.

A new window with no rule goes to the focused cell when that cell is empty or has tabs on. Otherwise the focused cell splits in two along its longer side, and the new window takes the new half. A rule, a restore, or a drag always stacks the window as a tab.

A split of a browser window with more than one tab moves only the active tab. Gridlock presses the browser's own "Move tab to new window" menu item, so the page keeps its history and form state, and puts the new window in the new half. This works in Chrome, Brave, and Safari, and Gridlock also tries it in Chromium, Edge, Vivaldi, and Arc. The menu titles are English. In another UI language, or with one tab, the split moves the whole window. Set `split-browser-tabs = false` to always move the whole window.

Gridlock uses the public Accessibility API for windows. It also uses private macOS calls: one reads window IDs, three read Spaces, and one lets the header change the cursor while Gridlock is in the background. It does not need System Integrity Protection changes.

Gridlock is a personal tool that Gus builds for personal use. Features can come and go when those needs change, with no notice and no compatibility promise. The project is built in public: read it, fork it, and change it as you like, under the terms of the [license](#license).

## Install

Download `Gridlock-<version>.zip` from the GitHub releases, unzip it, and move `Gridlock.app` to `/Applications`.

Gridlock is not on the Mac App Store, and it cannot be. The Mac App Store requires the App Sandbox, which blocks the Accessibility control of other apps' windows. App Review also rejects the private macOS calls and the synthetic mouse events that Gridlock uses.

From source (Xcode and XcodeGen are necessary):

```sh
brew install xcodegen
make run
```

An ad-hoc build loses the Accessibility permission on each rebuild. To keep it, copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set your signing identity.

## First start

1. Open Gridlock. The Welcome window opens, and the menu bar shows the Gridlock icon: one tall cell and two small cells. Gridlock has no Dock icon.
2. Read the short tour, then click Allow for Accessibility and turn on Gridlock in System Settings. Screen Recording is optional. It gives the window button cover and the corner fill the title-bar colour.
3. Pick a starting layout, or click "Keep my layout". Gridlock applies the blueprint to your main display a few seconds after it starts.
4. Click "Start using Gridlock". The button stays off until Accessibility is on. Gridlock does not move windows before you click it.
5. Open the menu and look at the Setup submenu. Each failed check opens the setting that fixes it.

"Welcome to Gridlock…" in the menu opens the window again. When Accessibility is off at launch, the window opens at the permissions page.

The setup checks are:

- Accessibility permission is granted.
- The Mission Control shortcuts "Move left a space" and "Move right a space" are on. Gridlock uses them to show a Space.
- Each display has a Space for each of its workspaces. Add Spaces in Mission Control.
- Stage Manager is off.
- The macOS edge tiling ("Drag windows to screen edges to tile") is off, so macOS does not move windows behind Gridlock.

With `workspaces = "parked"`, two checks replace the Space checks: "Displays have separate Spaces" is off when you have more than one display (log out after you change it), and each display has a free bottom corner, where Gridlock hides the windows of inactive workspaces.

### Workspaces and Spaces

By default, workspace N of a display is macOS Space N of that display, in Mission Control order. Ctrl-arrow, a Mission Control click, and "Show workspace" all show the same thing. Each Space keeps its own grid. Without `[[workspace]]` tables, a display gets one workspace per Space. "Send the window to workspace N" holds the window's title bar with a simulated mouse press while Gridlock switches to Space N, as Amethyst does. The view follows the window. A window that you drag to another Space in Mission Control goes to a cell of that Space's workspace. A full-screen Space, or a Space with no workspace, pauses Gridlock on that display. Gridlock reads Space state with private, read-only window server calls and needs no SIP change. When those calls are missing, Gridlock falls back to parked workspaces and logs it. Set `workspaces = "parked"` to hide inactive workspaces in a display corner on one Space instead. A change to this key takes effect at the next start.

## Use

Each cell has a header. The header shows these controls from left to right:

- The tabs. Click a tab to show its window. Drag a tab onto another cell to move the window there.
- An orange alert when the window is bigger than its cell, because the app sets a minimum size. Click the alert to grow the cell to that size. The other cells on the same split give up the space. A cell takes at most 90% of a split.
- The tabs toggle, then split and expand controls for the cell. With tabs on, new windows stack in the cell as tabs.
- Remove cell, on an empty cell that is not the last cell of its workspace. The neighbouring cells take its space. A cell also goes away by itself when its last window closes or moves out, so the grid has no empty slots. A new split stays empty until a window goes in. A floated window keeps its cell. A few seconds after Gridlock starts, it also removes cells that no window of the last session came back to.
- Header style. Choose an opaque or a transparent background and a tint for this header: the colour of the active app icon, a colour, black, or a rainbow, gold, silver, sunset, aurora, or ocean band that moves along the header (it stands still when Reduce Motion is on). Gridlock keeps the choice per cell. With "Random tint for new cells" on in Settings > Appearance, each cell without a style gets a random colour that its workspace does not use yet. A header set to no tint keeps no tint. "Fade tints of unfocused cells" draws every tint faint except on the focused cell.

Hover over a control to see its label.

An empty cell shows "Drop a window here" in its body. Drag a window or a tab in, or click the cell so the next new window goes there. A cell from a blueprint also shows "Open <app>" buttons for the installed apps of its slot. When you hide every app of a cell with Cmd-H, the cell keeps a background that names the hidden apps. Click the background to show the active tab again.

To start from a ready grid, open the menu and choose "Apply blueprint…" in the section of a display. A window opens on that display. Pick a blueprint and click Apply. Gridlock replaces the layout of the visible workspace and moves each open window into the cell of its app. The built-in blueprints are Focus (editor and browser), Code (editor, browser, and terminal), Comms (chat, mail, and calendar), Columns, Quarters, and Wide. A new window of a slot app goes to its slot cell; a `[[rule]]` wins over a slot. Cells that no window fills stay empty until their first window. "Reset to config layout" in the same window brings back the TOML layout.

When a window is lost, for example off screen or out of its cell after the app fought Gridlock, choose "Re-place all windows" in the menu. Gridlock looks for managed windows it missed and writes every managed window to its cell again. Hidden workspaces stay hidden. Gridlock does the same 2 seconds after the last display change, so the windows of a removed display go to their cells or hide.

Drag the header background onto another cell to swap the two cells. While you drag, the cursor is a grabbing hand and the target cell shows "Lock App here" for a window or "Swap cells" for a header. Drag a window by its title bar onto another cell to move it there.

Gridlock covers the macOS close, minimize, and zoom buttons of managed windows. The cover has the colour of the window's title bar when Gridlock has the Screen Recording permission. Hover shows a lock. Click the lock to uncover the buttons for 15 seconds. Keyboard shortcuts such as Cmd-W and Cmd-M still work.

Gridlock manages all regular apps by default. To stop or start managing an app, make it the frontmost app, open the Gridlock menu, and click "Manage <app>". The change applies at once. Windows of a newly managed app go to the cell closest to where they are. An app that had windows off screen when Gridlock started joins the grid when you activate it. Windows that stay above other windows, such as Chrome picture-in-picture or an always-on-top window, are never managed. Windows of a program with no bundle ID, such as the game window of a Godot debug run, are never managed either, because rules and app lists cannot name them.

Hold all modifier keys of a tab or focus shortcut, for example Control-Option, to see key hints on every tab. After a moment, each tab of the focused cell shows its tab shortcut, such as ⌃⌥2. Each tab of a neighbour cell shows the focus shortcut for that cell and then the tab shortcut, such as ⌃⌥⇧→ then ⌃⌥2. Tabs of other cells show their number in grey. An empty neighbour cell shows its focus shortcut on the header. Hints show only shortcuts that Gridlock registered. Release the keys to hide them.

The default keys follow the Magnet chords. If Magnet runs at the same time, disable its shortcuts, because both apps react to the same keys.

To change a shortcut, open Settings > Hotkeys, click the shortcut, and press the new keys. Escape cancels and Delete removes the shortcut. The tab covers next and previous tab, move tab left, right, up, and down, and split side by side or top and bottom. Gridlock saves the change to the `[keys]` table of `gridlock.toml` and rewrites that table, so comments inside it go. A warning icon marks a shortcut that another app holds. For other commands, edit `[keys]` by hand.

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

The scratchpad holds windows that you call up over the grid, for example a terminal or a notes window. Ctrl-Opt-Shift-` moves the focused window to the scratchpad and hides it. The same keys on a scratchpad window tile it again. Ctrl-Opt-` shows the scratchpad windows in a centred frame on the focused display, and hides them again. A `[[rule]]` with `scratchpad = true` sends every window of the app to the scratchpad. The menu shows "Show scratchpad" or "Hide scratchpad" while the scratchpad has windows. Gridlock does not save the scratchpad across restarts; its windows tile again at the next launch.

The top of the menu shows the Gridlock state and version, then a grid of control tiles. A tile is blue while its setting is on. Click a tile to turn the setting on or off; the menu stays open. Point at a tile to read what it does in the card below the grid. The tiles are Focus Border, Tab Previews, Fade Tints, Random Tints, Rounded Corners, Fill Corners, Browser Tabs, Control Socket, and Manage <frontmost app>. "Focus Border" draws an accent outline around the focused cell, its header and its window. Windows in front of the focused cell cover the outline.

Rest the pointer on a background tab to see a small picture of its window above the title. Tab previews need the Screen Recording permission. Without it, the tooltip shows the title only. A minimized window or a window of a hidden app has no picture. Turn previews off with the Tab Previews tile or in Settings > Appearance.

### Control socket

Turn on "Control socket" in the menu or in Settings > Behaviour to let scripts read the layout and run commands. Gridlock then listens on `~/Library/Application Support/Gridlock/gridlock.sock`. Only your user can connect. The socket is off by default. The protocol is one JSON object per line, see [docs/ipc.md](docs/ipc.md):

```sh
printf '{"query":"state"}\n' | nc -U ~/Library/Application\ Support/Gridlock/gridlock.sock
```

### Raycast

The `raycast/` folder holds a Raycast extension. Each command in the table above is a Raycast command whose title starts with "Grid:", for example "Grid: Move Window Left". Type "grid" in Raycast to list them. You can give each one a Raycast hotkey or alias. "Grid: Show Tab", "Grid: Show Workspace", and "Grid: Send Window to Workspace" take a number or workspace name as an argument. Raycast closes, and Gridlock runs the command on the window that had focus. To load the extension, run `npm install` and `npm run dev` in `raycast/`. The extension posts the `dev.gridlock.command` notification through `osascript`, so it needs no permission. "Grid: Find Window" lists every managed window by workspace and cell, and focuses the one you pick. It reads the layout through the control socket, so turn the socket on first.

## Config

The config is `~/.config/gridlock/gridlock.toml`. "Open config" in Settings > Advanced makes a commented template when the file does not exist. Gridlock reloads the file when you save it. An invalid file keeps the last valid config, and the menu shows the error with its line.

```toml
gap = 8
header-height = 24
rounded-corners = true
corner-fill = false
split-browser-tabs = true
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
cell = "chat"

[[rule]]
app = "com.apple.systempreferences"
float = true

[[blueprint]]
name = "Writing"                          # the same name as a built-in replaces it
summary = "Notes beside a browser"
layout = "h(0.6, cell:notes, cell:web)"
slots = ["notes = @notes", "web = @browser, com.apple.Preview"]

[keys]
"ctrl+alt+tab" = "none"                   # remove a binding
"ctrl+cmd+z" = "expand:zoom"
```

A `[[blueprint]]` slot is `"cell = app, app"` with bundle IDs or the groups `@browser`, `@editor`, `@terminal`, `@chat`, `@mail`, `@calendar`, and `@notes`. Custom blueprints come first in the menu. A rule can also set `title` (a regular expression) and `workspace`. `gap` is the space in points between cells and around the display edge, from 0 to 200. `rounded-corners = false` draws headers and tabs with square corners. `corner-fill = true` puts the window's own colours behind its rounded corners, so the desktop does not show through. It needs the Screen Recording permission, and the colours follow the window content after a short delay. "Settings…" in the menu (Cmd-, while the menu is open) opens a window with three tabs. Appearance has the gap, the header height, Rounded corners, Fill window corners, and the two tint toggles. Appearance also has the Focus border and Tab previews toggles. Behaviour has the Open at login toggle, the browser tab split, the Control socket toggle, and the list of managed or ignored apps. macOS keeps the login item, and System Settings > General > Login Items shows it. Advanced has the window ID toggle and the config and log buttons. The settings that have a TOML key write that key to the file. "Show window IDs" puts the cell ID (`workspace/cell`) at the start of each header and the window ID before each tab title, the same number the log in `~/Library/Logs/Gridlock/gridlock.log` uses. Hover a tab to see its ID, app, and title. This toggle stays on the Mac, not in the file. The menu also has one section per display. Each section lists the workspaces of that display with the apps in them, and marks the visible one. Each workspace shows its Space number, or "Add a Space in Mission Control" when its display has too few Spaces. A display that shows a Space with no workspace is paused, and its section says so. With parked workspaces, a display that shows another macOS Space is paused. The Split ratio submenu of a section (1:3, 1:2, 2:3, 1:1, 3:2, 2:1, or 3:1, first part to second part) changes only the visible workspace of that display. The ratio is saved in the state file with your other layout edits. "Fixed layout" in a section locks the visible workspace of that display. With it on, Gridlock does not split a cell for a new window; the window joins the focused cell as a tab. A cell that loses its last window stays. The split, remove-cell, and ratio commands still change the layout. The setting is saved in the state file. The commands `tabs:toggle` and `cell:remove` have no default keys; bind them in `[keys]`. Splits, removed cells, and tab toggles that you make with the keys or the header are saved in `~/Library/Application Support/Gridlock/state.json`. Gridlock saves them, and the cell of each window, for each display setup. Laptop only, monitor only, and laptop with monitor are three setups, and each display in a setup keeps its own layouts. When you connect or disconnect a display, Gridlock waits 2 seconds for the displays to settle, loads the layouts of the new setup, and moves each window back to the cell it had there. A different main display makes a different setup. A saved split stays until you change the layout of that workspace in the TOML file.

## Recovery

With parked workspaces, Gridlock hides the windows of inactive workspaces in a bottom corner of the display. When Gridlock quits, it puts these windows back. After a crash, the next start puts them back.

If Gridlock cannot start, or the Accessibility permission was removed:

1. Look for a 1-pixel sliver of the window at a bottom corner of the display. Drag it back.
2. Or click the app in the Dock and use Window > Zoom from its menu bar.

The menu item "Restore all windows" puts every hidden window back and stops tiling until the next start. The Hidden submenu lists windows from an earlier run that Gridlock could not put back.

The log is `~/Library/Logs/Gridlock/gridlock.log`. "Dump state to log" in Settings > Advanced writes the cells and their windows to it.

## Limitations

- Hidden tabs and the windows of inactive workspaces still show in Mission Control and in Cmd-Tab.
- Each Space switch plays the macOS animation. Reduce Motion makes it shorter.
- "Send the window to workspace N" holds the title bar. It can fail on apps with a custom title bar. Gridlock then logs "carry failed" and the window stays.
- A window on a Space that Gridlock has not shown yet joins its grid on the first visit to that Space, because macOS lists only the windows of the shown Spaces.
- Some apps show native tabs as separate windows. Gridlock follows the tab that is onscreen, but some apps confuse this.
- Restore after an app relaunch matches windows by title and creation order. It is best effort. A window can go to the wrong cell when titles repeat. When the saved cell no longer exists, the window goes to the cell closest to where that cell was. A config reload does the same for windows of removed cells.
- Apps that draw their own title bar get no button block, because they have no macOS buttons for Gridlock to find.
- Native full-screen windows are not tiled.

## Develop

| Command | Result |
|---|---|
| `make build` | Debug build in `.build/xcode`, copied to `/Applications/Gridlock.app` |
| `make run` | Build and start the copy in `/Applications` |
| `make test` | Unit tests of `Packages/GridlockKit` |
| `make integration` | End-to-end checks with TextEdit and Finder. Do not touch the mouse while they run. |
| `make format` | swift-format |
| `npm test` in `raycast/` | Tests of the Raycast extension |
| `make release VERSION=x.y.z` | Signed and notarized zip, and the cask, in `.build/release`. A pre-release such as `1.0.0-beta.1` shows as "1.0.0 Beta 1" in About. |

`make release` needs `TEAM_ID` and `NOTARY_PROFILE` (a `xcrun notarytool store-credentials` profile).

`PLAN.md` has the design and the milestone notes.

## License

Gridlock is free software under the GNU Affero General Public License, version 3 only (AGPL-3.0-only). The full text is in [LICENSE](LICENSE). You can use, change, and share Gridlock. When you share a changed copy, or let users use it over a network, you must give them its source under the same license.

The Raycast extension in `raycast/` stays under the MIT license, because the Raycast Store accepts only MIT extensions.
