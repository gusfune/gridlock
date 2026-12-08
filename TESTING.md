# Demo and screenshots in a VM

This plan makes the README screenshots and a short demo video in a clean macOS virtual machine (VM). The VM keeps the host desktop, accounts, and private windows out of every frame. Each run starts from the same base image, so a release can refresh all media with one command.

Status: Phase 0 is mostly done (2026-12-07). A manual pass took the first scene shots and found 5 bugs. The bugs are fixed, and the shots are in `docs/media/` and the README (see "Manual pass"). Phases 1 to 3 are not built yet.

## Outputs

| File | Content |
|---|---|
| `docs/media/hero-light.png`, `hero-dark.png` | Full desktop: 4 apps in a `Code` blueprint, headers visible |
| `docs/media/tabs-light.png`, `tabs-dark.png` | One cell with 3 tabs, key hints shown |
| `docs/media/header.png` | Close crop of one header: tabs, lock, split, expand, style |
| `docs/media/alert.png` | Orange "window too big" alert in a header. Not made yet |
| `docs/media/blueprints.png` | "Apply blueprint…" window |
| `docs/media/welcome.png` | First-start window with the layout picker |
| `docs/media/setup.png` | Menu with the Setup submenu, all checks passed |
| `docs/media/settings.png` | Settings window, Appearance tab. AX clicks do not select the Hotkeys tab |
| `docs/media/demo.mp4` | 30 to 45 s demo, 1080p, no audio. Not made yet |
| `docs/media/demo.gif` | First 10 s of the demo for the README, 800 px wide, less than 5 MB. Not made yet |

The light and dark pairs feed the `<picture>` element that the README already uses for the icon.

## Tools

On the host:

- Tart runs the VM on Apple Virtualization. Install it with `brew install openai/tools/tart`. The project moved from `cirruslabs/tart` to `openai/tart`, and the old `cirruslabs/cli` tap does not have it.
- `ffmpeg` converts the guest recording to MP4 and GIF.
- `sshpass` or an SSH key copies files into the guest and starts commands.

In the guest:

- The Gridlock release build: the notarized `Gridlock-<version>.dmg` from `make release`, or the Debug app from `make build` for a quick run.
- Built-in apps only: Safari, Terminal, TextEdit, Notes, Calendar, Finder. A VM cannot sign in with an Apple ID, so App Store apps are not available.[^3^]
- `screencapture` for stills and video.
- The control socket and `scripts/probe.swift` to drive Gridlock. These need no extra permission in the guest.

Limits of macOS VMs: macOS runs only 2 macOS VMs at the same time.[^3^] Drag and drop between host and guest does not work.[^4^] Copy files with SSH or a Tart shared directory.

## Phase 0: test the VM assumptions

Do this phase first. If a check fails, change the plan before you build the scripts.

1. Clone the base image: `tart clone ghcr.io/cirruslabs/macos-tahoe-base:latest gridlock-spike`. The Tart README uses this tag. The image is about 25 GB. A guide gives the login as `admin`, password `admin`.[^1^]
2. Run the VM with a fixed display: `tart set gridlock-spike --display 1440x900 --no-display-refit`, then `tart run gridlock-spike`. In the guest, set the matching HiDPI mode with `modes 1440x900` (see "Display" below).
3. Install Gridlock. Grant Accessibility in System Settings. Grant Screen Recording.
4. Check each item below and write the result in this file.

| Check | Why it matters | Fallback | Result (2026-12-07) |
|---|---|---|---|
| Accessibility and Screen Recording grants | Gridlock cannot move windows without Accessibility | Grant by hand | Pass. Scripted, see below. Onboarding shows both as "Granted" |
| Grants stay after a reboot | Each run starts from a clone | Grant again at each run | Pass |
| Private Spaces calls work | `workspaces = "spaces"` needs them | `workspaces = "parked"` | Pass for one Space. Log: `engine: spaces mode, shown ["1"]` |
| Mission Control can make 3 Spaces | Workspace shots | Show one workspace only | Not tested |
| Headers, tabs, empty cells, overflow alert draw | Hero and tabs shots | None. Stop and report | Pass |
| `screencapture -x` stills over SSH | All shots | Capture from the host | Pass, after one approval prompt |
| `screencapture -V 10 out.mov` records the screen | Demo video | Capture the VM window from the host | Not tested |
| `scripts/probe.swift` drives Gridlock | Scene scripts | Control socket | Pass. `split:h`, `move:right`, `split:v` work |
| Control socket answers | Stable-state waits | `probe.swift` and the log | Pass after the fix below. `state` and commands answer |
| `make integration` passes in the guest | Proves the VM behaves like a real Mac | Record the failures as VM limits | Not tested |

What the spike found:

- **Image:** `macos-tahoe-base` runs macOS 26.6.2. SIP and Gatekeeper are off. User `admin` has passwordless `sudo`. Command Line Tools are installed, so `swiftc` works in the guest.
- **Pre-granted permissions:** the image already grants Accessibility, Screen Recording, Post Event, and Apple Events to `/usr/libexec/sshd-keygen-wrapper` and `/usr/bin/osascript`. Commands sent over SSH can click and capture without more setup.
- **Gridlock grants:** SIP is off, so a script can write both grants into the system `TCC.db`. Use the app's designated requirement as the `csreq` blob (see "Grant script" below). Then `killall tccd`.
- **macOS 26 capture prompt:** the first `screencapture` from SSH, and the first capture by Gridlock, each open a "bypass the system private window picker" prompt. A click on Allow saves the approval in `~/Library/Group Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist`. Click both prompts once in the base image.
- **Network:** host commands that open SSH to the VM need the Claude Code sandbox off. `nc` reaches port 22 from inside the sandbox, but `ssh` gets "No route to host".
- **Display:** the default display is 1024x768 points. Notes cannot shrink to half that width and shows the overflow alert. `tart set --display 1920x1200` alone does not change the guest mode. Use `tart set --display 1440x900 --no-display-refit`, then pick the HiDPI mode in the guest with a small `CGConfigureDisplayWithDisplayMode` tool (`modes.swift`). Screenshots are then 2880x1800.
- **Image clutter:** Terminal restores old history from the image build. Two notification banners stay on screen ("App Background Activity" for Cirrus Labs, "Software Update Available"), and `killall NotificationCenter` does not clear them. The AX "Close" action on each banner group of the NotificationCenter window clears them (`clearbanners` in the helpers). Notes opens a welcome sheet and an iCloud dialog. Clean up all of these in Phase 1.
- **Setup check:** "macOS window tiling off" fails on a fresh image. Phase 1 turns it off.
- **Guest `/tmp`:** the guest clears `/tmp` at reboot. Keep helpers in `~/gl`.
- **Automation prompts:** the first AppleScript from SSH to Terminal opens an Automation prompt for `sshd-keygen-wrapper`, and the command times out. Click Allow once in the base image. `tell application "Gridlock"` hangs, because Gridlock has no scripting dictionary. Drive Gridlock through System Events or the socket.
- **Gridlock bug (fixed):** the control socket never starts. `AppController.setControlSocket` passes `socketURL.path()` to `bind`. `URL.path()` percent-encodes the space, so the path becomes `Application%20Support`, and the call fails with "No such file or directory". The failure also writes `controlSocketEnabled = false`. Fix: `socketURL.path(percentEncoded: false)` at `App/AppController.swift:729` and `:1085`.

Grant script (run in the guest):

```sh
req=$(codesign -d -r- /Applications/Gridlock.app 2>&1 | sed -n 's/^designated => //p')
echo "$req" | csreq -r- -b /tmp/gl.csreq
hex=$(xxd -p /tmp/gl.csreq | tr -d '\n')
db="/Library/Application Support/com.apple.TCC/TCC.db"
for s in kTCCServiceAccessibility kTCCServiceScreenCapture; do
  sudo sqlite3 "$db" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,flags) values ('$s','com.duckrubberduck.gridlock',0,2,4,1,X'$hex',0)"
done
sudo killall tccd
```

The `csreq` names the signing certificate. A build signed by another certificate needs the script to run again.

## Manual pass (2026-12-07)

A manual pass in the spike VM took the first shots and tested the main behaviours. The raw shots are in `~/media/` in the guest. The cropped and scaled shots are in `docs/media/`, from the Release build with the fixes below. Phase 2 retakes them from scripts.

| Scene or behaviour | Shot | Result |
|---|---|---|
| Onboarding pages 1 to 4 | `onboarding-1-welcome` to `onboarding-4-permissions` | Pass |
| Hero, Code blueprint, light and dark | `hero-light`, `hero-dark` | Pass. Terminal shows the overflow badge, because its size snaps to the character grid |
| Menu, light and dark | `menu`, `menu-dark` | Pass |
| Setup submenu | `setup-menu` | Pass. All checks pass after `clean.sh` |
| Apply blueprint window | `blueprints`, `blueprints-selected` | Pass. The Wide card was taller than the other cards in its row. Fixed: each summary reserves two lines |
| Settings, light and dark | `settings`, `settings-dark` | Pass. See finding 4 |
| Tabs | `tabs` | Pass |
| Zoom (`expand:zoom`) | `zoom` | Pass |
| Swap (`swap:right`) | `swap` | Pass. `swap:left` right after it did not swap back, because focus stays on the cell |
| Snap back | `snap-moved`, `snap-back` | Pass (`engine: snap back window 256`). The window snaps back before a still can catch it. Use the video |
| Float | `float` | Pass. The empty cell shows "Drop a window here" |
| Scratchpad | `scratchpad-hidden`, `scratchpad-shown` | Fail. See finding 3. Fixed |
| Split with stale windows | `bug-stale-tabs`, `bug-stale-split` | Evidence for finding 1 |

Findings:

1. **Closed windows stay in the grid. Fixed.** Repro: close a Safari or Terminal window. Its tab stays in the header. Since commit 5769d2a, `windowExists` asks `CGWindowListCreateDescriptionFromArray`, and Safari and Terminal keep a closed window known to the window server. A native background tab also has no Space there, so the window server cannot tell the two apart. Fix: on the destroy event of a window element, `WindowTracker` removes that window at once (`AXWindowBackend.removeWindow(of:)`). `scan` now also watches each window it finds, so a window found by a scan sends its destroy event. Log after the fix: `window 548 leaves the grid: destroyed`.
2. **Restore puts a window in the wrong cell. Fixed by finding 1.** After a restart, the saved state held dead windows. The restore hint matches by creation order, so a live window took the hint of a dead window and went to `editor` instead of `terminal`.
3. **A shown scratchpad stays parked. Fixed.** `Engine.isEligible` treated a window with no cell as off the active workspace, so a shown scratchpad window never moved from the parking spot. Fix: a shown scratchpad window counts as on the active workspace. Unit test: "a shown scratchpad window moves to its frame, though it has no cell". Not checked again in the VM.
4. **Settings, Welcome, and blueprint windows open behind tiled windows. Fixed.** A menu-bar app is not active, and activation from the status menu can fail. Fix: `NSWindow.showInFront()` activates Gridlock and also calls `orderFrontRegardless()`. Checked in the VM for Settings and Welcome. When AX clicks drive the menu, Settings opens in front but is not the key window. A real click is not checked.
5. **App that launches hidden is placed late. Fixed.** Gridlock tracked a hidden app's windows only when the app was activated. Fix: `appUnhidden` rescans the app.
6. **Dark mode headers. Intended.** The cell headers keep the light-blue tint in dark mode (see `hero-dark.png`).

Not tested yet: 3 Spaces, `screencapture -V` video, `make integration`, overflow alert crop, workspaces, and a TextEdit tab switch after fix 1.

## Phase 1: base image

Make the base image once, by hand. Save it as `gridlock-demo-base`. Each later run clones it, so the run never changes the base.

1. Clone `ghcr.io/cirruslabs/macos-tahoe-base:latest` to `gridlock-demo-base`. Set the display to 1920x1200.
2. Keep the `admin` user. Set the computer name to `demo` with `sudo scutil --set ComputerName demo` and the same for `LocalHostName` and `HostName`. The Terminal prompt shows `Manageds-Virtual-Machine` until you do. Clear the restored Terminal history.
3. Set System Settings:
   - Desktop & Dock: Stage Manager off. "Drag windows to screen edges to tile" off. Dock autohide on. Desktop icons hidden.
   - Mission Control: "Displays have separate Spaces" on. Keyboard shortcuts "Move left/right a space" on.
   - Make 3 Spaces on the display.
   - Wallpaper: one plain colour. Use the same colour in light and dark.
   - Control Center: hide the clock seconds, Wi-Fi, and battery items. Keep the menu bar short.
   - Notifications: Do Not Disturb on for all times.
4. Copy in `Gridlock.app`. Run the grant script from Phase 0. Start Gridlock and take one screenshot over SSH. Click Allow on both capture prompts.
5. Enable the control socket: `defaults write com.duckrubberduck.gridlock controlSocketEnabled -bool true`. This needs the socket path fix from Phase 0.
6. SSH is already on in the image. Add the host public key to `~/.ssh/authorized_keys`.
7. Open each demo app once. Close the first-start sheets and "What's new" windows.
8. Shut down the VM. Do not start the base image again except to update it.

Note: a signed Release build keeps the Accessibility grant across updates. An ad-hoc Debug build loses the grant at each rebuild. Use the Release build, or set `Config/Local.xcconfig` before `make build`.

## Phase 2: scene scripts

Add one script, `scripts/media.sh`, and one Make target, `make media VERSION=x.y.z`. The script runs on the host and does these steps:

1. Clone `gridlock-demo-base` to `gridlock-demo-run`. Delete the old run VM first, if it exists.
2. Start the VM headless with `tart run --no-graphics gridlock-demo-run &`. Wait for `tart ip`.
3. Copy `Gridlock.app` and the scene files into the guest with `scp`.
4. Write a fixed `~/.config/gridlock/gridlock.toml` in the guest. Remove `state.json`, so saved layouts do not change the shots.
5. For each scene: open the apps, put the windows in place, wait until the state is stable, then capture.
6. Switch to dark mode with `osascript -e 'tell app "System Events" to tell appearance preferences to set dark mode to true'`. Capture the dark shots.
7. Record the demo.
8. Copy `~/media/*` back to `docs/media/` on the host.
9. Stop and delete the run VM.

Each scene is one shell function in the guest. A scene uses only stable inputs:

- `open -a <App> <fixture file>` opens a window with known content. Keep fixtures in `docs/media/fixtures/` (a short Swift file for TextEdit, a local HTML page for Safari, a note text).
- `{"command":"..."}` on the control socket moves and focuses windows. Use the same commands as `[keys]`, for example `workspace:2`, `split:h`, `expand:zoom`.
- `{"query":"state"}` returns the state. Wait until two queries, 1 s apart, return the same state. Then capture. This replaces fixed `sleep` calls.
- `defaults write NSGlobalDomain AppleInterfaceStyle` and the `osascript` line above switch the appearance.

Key hints and the header hover state need a real key press or mouse move. Use `osascript` with System Events for these two shots only. That needs Accessibility for `sshd-keygen-wrapper` or Terminal, granted in Phase 1.

Scene list:

| Scene | Steps | Output |
|---|---|---|
| welcome | Delete `state.json` and Gridlock defaults except the socket key. Start Gridlock | `welcome.png` |
| hero | Apply blueprint `Code`. Open Terminal, Safari, TextEdit, Notes | `hero-*.png` |
| tabs | Open 3 TextEdit documents in one cell. Hold Ctrl-Opt | `tabs-*.png` |
| header | Crop the hero shot to the first header with `sips --cropToHeightWidth` | `header.png` |
| alert | Set a minimum-size window (Calendar) in a small cell | `alert.png` |
| blueprints | Open "Apply blueprint…" from the menu | `blueprints.png` |
| setup | Open the menu and the Setup submenu | `setup.png` |
| settings | Open Settings, Hotkeys tab | `settings.png` |

## Phase 3: demo video

The demo shows 5 actions. Each action lasts 5 to 8 s with a 1 s pause after it.

1. New windows fill an empty grid: open Terminal, Safari, Notes.
2. A dragged window snaps back to its cell.
3. Two windows in one cell show as tabs. Switch tabs with Ctrl-Opt-Tab.
4. Apply the `Quarters` blueprint. Windows move to the new cells.
5. Switch to workspace 2 and back with Ctrl-Opt-Cmd-2 and Ctrl-Opt-Cmd-1.

Record in the guest with `screencapture -V 45 -k ~/media/demo.mov`, and run the scene script at the same time. Check the `-V` and `-k` flags in Phase 0 (`man screencapture`). On the host, convert:

```sh
ffmpeg -i demo.mov -vf "scale=1920:-2,fps=30" -c:v libx264 -crf 23 -pix_fmt yuv420p -an docs/media/demo.mp4
ffmpeg -i demo.mov -t 10 -vf "fps=12,scale=800:-1:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse" docs/media/demo.gif
```

A drag (action 2) needs a mouse event. Post it with the same `CGEvent` code that `GridlockIntegration` uses. Do not write a second mouse driver.

## Review checklist

Check each output before you commit it:

- No real names, email addresses, host names, or account pictures in any frame.
- No notification banners. No "VM" or Tart text in the frame.
- The light and dark pairs show the same layout.
- PNG files are less than 1 MB each. The GIF is less than 5 MB. The MP4 is less than 10 MB.
- The README links work on GitHub in light and dark mode.

## Done when

- `make media VERSION=x.y.z` runs from a clean checkout and writes every file in the Outputs table.
- Two runs in a row give the same layout in each shot.
- The README shows the hero pair and the GIF.
- Phase 0 results are in this file.

## Open questions

- Does Tart keep the TCC grants in a cloned image? If not, Phase 2 needs a manual step, or SIP off in the guest to write `TCC.db`. SIP off changes the Gridlock behaviour that the shots show, so prefer the manual step.
- Does the macOS 27 guest need a macOS 27 host? The host runs macOS 27.2, so a macOS 26 or 27 guest is possible. Pick the guest that matches the minimum macOS the README claims (14), or the newest one for the look. Decide this in Phase 0.

[^1^]: https://www.starryhope.com/mac/tart-macos-linux-vms/
[^3^]: https://eclecticlight.co/2026/04/29/virtualisation-on-apple-silicon-macs-is-different/
[^4^]: https://kb.parallels.com/128867
