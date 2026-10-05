# Gridlock

Gridlock is a tiling window manager for macOS 14 and later. You define a fixed grid of cells for each workspace. Rules send each app to its home cell. A cell with more than one window shows its windows as tabs in a header above the cell. The grid keeps its shape when windows open and close, and a window that moves out of its cell snaps back.

Gridlock uses only the public Accessibility API and one private call to read window IDs. It does not need System Integrity Protection changes.

## Install

With Homebrew:

```sh
brew tap gusfune/tap
brew install --cask gridlock
```

Without Homebrew, download `Gridlock-<version>.zip` from the GitHub releases, unzip it, and move `Gridlock.app` to `/Applications`.

From source (Xcode and XcodeGen are necessary):

```sh
brew install xcodegen
make run
```

An ad-hoc build loses the Accessibility permission on each rebuild. To keep it, copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set your signing identity.

## First start

1. Open Gridlock. It shows a grid icon in the menu bar and no Dock icon.
2. Allow Gridlock in System Settings > Privacy & Security > Accessibility.
3. Open the menu and look at the Setup submenu. Each failed check opens the setting that fixes it.

The setup checks are:

- Accessibility permission is granted.
- "Displays have separate Spaces" is off when you have more than one display. A window that crosses a display edge moves to another Space when this setting is on, so Gridlock cannot hide windows safely. Log out after you change it.
- Stage Manager is off.
- The macOS edge tiling ("Drag windows to screen edges to tile") is off, so macOS does not move windows behind Gridlock.
- Each display has a free bottom corner. Gridlock hides the windows of inactive workspaces there.

## Use

Each cell has a header. The header shows these controls from left to right:

- Close, minimize, and zoom for the active window. Minimize shows the next tab and keeps the window in the cell as a background tab. It is off when the cell has one tab. Zoom expands the cell to the full display, and a second click returns it.
- The tabs. Click a tab to show its window. Drag a tab onto another cell to move the window there.
- Split and expand controls for the cell.

Drag the header background onto another cell to swap the two cells. Drag a window by its title bar onto another cell to move it there.

Gridlock covers the macOS close, minimize, and zoom buttons of managed windows. A click on them does nothing, and the pointer shows "not allowed". Use the header controls. Keyboard shortcuts such as Cmd-W still work.

The default keys follow the Magnet chords. If Magnet runs at the same time, disable its shortcuts, because both apps react to the same keys.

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
| Ctrl-Opt-Shift-R | Reload the config |

## Config

The config is `~/.config/gridlock/gridlock.toml`. "Open config" in the menu makes a commented template when the file does not exist. Gridlock reloads the file when you save it. An invalid file keeps the last valid config, and the menu shows the error with its line.

```toml
gap = 8
header-height = 24
layout = "h(0.6, cell:main, cell:side)"   # h splits left to right, v top to bottom
workspaces-per-display = 3
# managed-apps = ["com.apple.TextEdit"]   # omit to manage all regular apps; restart to apply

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

[keys]
"ctrl+alt+tab" = "none"                   # remove a binding
"ctrl+cmd+z" = "expand:zoom"
```

A rule can also set `title` (a regular expression) and `workspace`. Splits that you make with the keys or the header are saved in `~/Library/Application Support/Gridlock/state.json`. A saved split stays until you change the layout of that workspace in the TOML file.

## Recovery

Gridlock hides the windows of inactive workspaces in a bottom corner of the display. When Gridlock quits, it puts these windows back. After a crash, the next start puts them back.

If Gridlock cannot start, or the Accessibility permission was removed:

1. Look for a 1-pixel sliver of the window at a bottom corner of the display. Drag it back.
2. Or click the app in the Dock and use Window > Zoom from its menu bar.

The menu item "Restore all windows" puts every hidden window back and stops tiling until the next start. The Hidden submenu lists windows from an earlier run that Gridlock could not put back.

The log is `~/Library/Logs/Gridlock/gridlock.log`. "Dump state to log" in the menu writes the cells and their windows to it.

## Limitations

- Hidden tabs and the windows of inactive workspaces still show in Mission Control and in Cmd-Tab.
- Some apps show native tabs as separate windows. Gridlock follows the tab that is onscreen, but some apps confuse this.
- Restore after an app relaunch matches windows by title and creation order. It is best effort. A window can go to the wrong cell when titles repeat.
- Apps that draw their own title bar get no button block, because they have no macOS buttons for Gridlock to find.
- Native full-screen windows are not tiled.

## Develop

| Command | Result |
|---|---|
| `make build` | Debug build in `.build/xcode` |
| `make run` | Build and start the app |
| `make test` | Unit tests of `Packages/GridlockKit` |
| `make integration` | End-to-end checks with TextEdit and Finder. Do not touch the mouse while they run. |
| `make format` | swift-format |
| `make release VERSION=x.y.z` | Signed and notarized zip, and the cask, in `.build/release` |

`make release` needs `TEAM_ID` and `NOTARY_PROFILE` (a `xcrun notarytool store-credentials` profile). A `v*` tag on GitHub runs the same release in CI. `.github/workflows/ci.yml` lists the secrets.

`PLAN.md` has the design and the milestone notes.
