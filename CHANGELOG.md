# Changelog

All released versions of Gridlock, newest first. Downloads are on the [releases page](https://github.com/gusfune/gridlock/releases).

## 1.3.1 (2027-01-01)

### Fixed

- A display disconnect no longer resets the fixed grid and the layouts of the workspaces on that display. They come back when the display reconnects.

## 1.3.0 (2026-12-29)

### Added

- Border drag: drag the gap between two cells to resize them. The windows follow the cursor, and the other cells of that row or column share the change. No cell gets smaller than 10 % of its split. The sizes stay after a restart.

## 1.2.1 (2026-12-28)

### Added

- Apps remember where you put them. Move a window and leave it there for 10 seconds. New windows of that app then open in that cell, if its workspace shows. Rules still win.

### Fixed

- A window that you move to another display could go back to its old cell. Gridlock now repeats the move for up to 2 seconds.

## 1.2.0 (2026-12-28)

### Added

- Fixed grid: a lock button in each cell header keeps the grid of a workspace. New windows never split a cell.
- Snap mode: a new window joins the cell under the mouse cursor. Off by default (`snap-to-cursor`).
- Recently seen here: an empty cell of a fixed grid shows the apps you use there. Click an icon to open the app or move its window. Right-click an icon to pin or hide the app.
- iCloud sync for `gridlock.toml`.

### Changed

- A blueprint or a layout reset no longer turns the fixed grid off.

### Removed

- The cover over the macOS close, minimize, and zoom buttons. These buttons work again.

## 1.1.1 (2026-12-08)

### Added

- Install with Homebrew from `gusfune/tap`.

### Changed

- New bundle ID: `com.duckrubberduck.gridlock`. Install this version by hand once and grant Accessibility again. Settings from the old ID are not moved.

## 1.1.0 (2026-12-08)

### Added

- Software updates through Sparkle, with a switch in Settings > Behaviour and "Check for Updates…" in the menu.
- Anonymous crash reports. Off by default.

### Fixed

- The windows of an app that launched hidden now get a cell.
- A window that its app closes leaves the grid.
- A scratchpad window that you show comes back from its hidden position.
- Gridlock's own windows open in front of tiled windows.
- The control socket starts. In 1.0.0 it never started, because of the space in its path.
- Every blueprint card has the same height.

## 1.0.0 (2026-12-07)

First public release.

- Grid: a fixed grid of cells per workspace. A window that leaves its cell goes back.
- Rules: send each app to its home cell, float it, or keep it in the scratchpad.
- Tabs: more than one window in a cell shows tabs in the cell header. Tab previews are optional.
- Header controls: split, expand, tabs, remove cell, fit to a window that is too big, and header styles.
- Mouse: drag a header to swap cells, or drag a title bar to move a window.
- Hotkeys: Magnet-style defaults, with a recorder in Settings and key hints on the tabs.
- Workspaces: one per macOS Space, or parked in a display corner. Layouts are saved per display setup.
- Blueprints: Focus, Code, Comms, Columns, Quarters, and Wide, plus your own.
- Browser split: a split moves only the active browser tab to the new cell.
- Scratchpad: a floating set of windows on a hotkey.
- Focus border, rounded corners, and corner fill.
- Config: `gridlock.toml` reloads on save. A settings window writes to the same file.
- Control socket and Raycast commands.
- Recovery: "Restore all windows", "Re-place all windows", and window recovery after a crash.
