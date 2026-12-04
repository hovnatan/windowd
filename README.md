# windowd

A headless macOS daemon that lists every app's windows across all Spaces, in the
order they were last used, and brings any one of them forward. It has no window,
no shortcut and no settings: a client (a Hammerspoon script, say) asks it over a
Mach message port and draws its own switcher. The same binary is the command
line that asks it.

It is [AltTab](https://github.com/lwouis/alt-tab-macos) without its switcher:
the code that tracks the windows is AltTab's own, built unchanged from a pinned
copy of its source, and the daemon answers from it what AltTab's command line
answers with `--detailed-list` and `--focus`.
[Acknowledgements](#acknowledgements) says what is whose. The licence is the
same.

## Status (2026-12-03)

Early. Built on macOS 27.2 only, on one machine, against AltTab v11.11.0.

| Part | State |
| --- | --- |
| The order, with and without a dwell; messages | unit-tested |
| AltTab's tracking without its switcher: every window found | checked live, 13 of 13 |
| A window opening, and going when its app quits | checked live |
| Focus of a fullscreen window on another Space | checked live |
| The dwell on top of AltTab's focus | checked live |
| A window's tabs as one row | checked live, on a Finder window with two |
| Focus of a minimized window, of a hidden app's | **not yet checked live** |
| A list under a locked screen | **not yet checked live** |

## The order, and the dwell

By default the order is plain most-recently-used, as AltTab's: every focus counts
at once.

With `--dwell <seconds>` a window counts as used only once it has kept the focus
that long. A glance at one window on the way to another then does not displace
the window before it. With `--dwell 2`:

```text
focus A (stays) -> B (0.5 s) -> C      order seen from C:  C, A, ..., B
focus A (stays) -> B (0.5 s) -> A      order seen from A:  A, <before A>, ..., B
```

The window in front is always first, dwelled or not, so a flick from a window
just glanced at still goes back to the one before. The order is, in turn: the
window in front, the windows that dwelled, those only glanced at, the rest
(in AltTab's order, the most recently focused first). The dwelled part survives
a restart of the daemon; it is in
`~/Library/Application Support/windowd/mru.json`, dropped once the WindowServer
has restarted (a logout, a crash of it, a reboot), since window ids start over
then.

A window with tabs is one row, and each tab is a window to the WindowServer: the
row is placed as the most recently used of its tabs, so a tab just opened does
not take its window to the end of the list.

A panel over the window (the client's own switcher, Spotlight) or the lock screen
pauses the dwell: the window stays the current one and its time starts over when
the focus is back on it.

## Install

```bash
git clone https://github.com/hovnatan/windowd && windowd/install.sh
```

`install.sh --dwell 2` sets the dwell; run it again to change it.

It needs Xcode's command line tools (`swift`, `git`). It fetches AltTab's source
(the submodule `Vendor/alt-tab-macos`, about 40 MB, at the commit this checkout
pins), builds, signs, copies the
binary to `~/.local/bin/windowd`, writes
`~/Library/LaunchAgents/com.hovnatan.windowd.plist` and starts the job, which
runs `windowd serve`. The first
run on a machine ends with macOS asking for the Accessibility permission (System
Settings > Privacy & Security > Accessibility). The daemon waits for it; until
then every request is answered with an error saying so.

Re-run it after editing the sources. The permission survives, because the binary
is signed with a certificate made on the first run and kept in
`~/Library/Keychains/windowd-signing.keychain-db`; the script's header has the
reasoning.

That keychain has a passphrase of its own: the first run has you choose it, every
later run asks for it, and the script locks the keychain again when it ends. So
`install.sh` runs in a terminal, not from a script or an agent's shell. Whoever
can sign as that certificate gets the Accessibility permission with no prompt from
macOS, which is why the key is not left open to every program that runs as you.
What the passphrase does not cover: a program that can edit these sources gets
what it wrote signed by you at the next install. AltTab's source is part of
them: it is fetched from GitHub, and git takes nothing but the commit pinned
here, so moving that pin is the moment to read what changed. A lost passphrase costs one more
visit to Settings: delete the keychain (below), install again, and switch windowd
on in Accessibility again.

The daemon keeps no log unless asked to. `install.sh --log` has it write each
action (ids and bundle ids, never a title) to
`~/Library/Logs/windowd/<UTC day>.log`, about 1 KB a minute of switching windows.
Each new day starts a new file and removes those older than 30 days. What goes
wrong is written to `~/Library/Logs/windowd.stderr.log` either way. AltTab's
tracking writes lines of its own, with window titles in them: its warnings and
errors are in the log as `alttab ...`, and `install.sh --log --verbose` has all
of them there, for when a window is missing.

To remove it:

```bash
launchctl bootout gui/$(id -u)/com.hovnatan.windowd
rm ~/Library/LaunchAgents/com.hovnatan.windowd.plist ~/.local/bin/windowd
security delete-keychain ~/Library/Keychains/windowd-signing.keychain-db
```

## Command line

With `~/.local/bin` on `PATH`:

```console
$ windowd list
   ID  APP      STATE  TITLE
37705  Chrome   full   Inbox
21300  Ghostty         ~/work
  111  Mail     min    Drafts
$ windowd focus 21300
$ windowd status
pid: 80880
accessibility permission: held
dwell: 2.0 s
apps: 12
windows: 26
still finding windows: no
app in front: pid 85669
current window: 21300
order kept: 21300 37705 111
log: off
$ windowd rescan
$ windowd surfaces
  ID  APP     SIZE      LEVEL  VERDICT              TITLE
  76  Chrome  1920x992  0      listed               Inbox
  88  Chrome  1920x124  0      not tracked
 801  Finder  1072x707  0      tracked: tab behind  Downloads
```

`list` is what AltTab's switcher would show, in the daemon's order, the window
in front first. `surfaces` is for when a window is missing from it: every
surface the WindowServer paints for an app with a Dock icon that AltTab tracks
as a window or that has a window's level and size, and whether it is listed.
`rescan` has AltTab look every app's windows over again. Each command sends
one of the messages below and exits 0, or 1 with the daemon's reason on stderr
(a window that closed, the permission missing, no daemon running). `--json`
prints the reply as it came, for `jq`:

```bash
windowd list --json | jq -r '.windows[] | select(.appName == "Ghostty") | .id'
```

## Messages

A request is a message id on the Mach port `com.hovnatan.windowd`
(`CFMessagePort`); the body is empty except for `focus`. Every reply is JSON.

| Id | Request | Reply |
| --- | --- | --- |
| 1 | list | `{"ok":true,"windows":[...],"searching":false}`, most recent first |
| 2 | focus, body `19321` | `{"ok":true}` |
| 3 | status | `{"ok":true,"status":{...}}` |
| 4 | rescan | `{"ok":true}` |
| 5 | surfaces | `{"ok":true,"surfaces":[...]}` |
| any | on failure | `{"ok":false,"error":"..."}` |

A window is `id`, `title`, `appBundleId`, `appName`, `isMinimized`,
`isFullscreen`, named as in AltTab's `--detailed-list`, and `isCurrent`: true for
the window with the focus, or the one a panel is up over. That one is first in
the list; when no window has the focus, none is marked. `searching` is true
while AltTab is still finding the windows there are (after a start, mostly):
the list may yet grow.

A surface (message 5) is `id`, `appName`, `level`, `width`, `height`, `title`
(absent when AltTab does not track it) and `verdict`: `listed`, `not tracked`,
or `tracked:` and what keeps it out of the list (`phantom`, a window its app
keeps but does not show; `tab behind`; `filtered`).

From Hammerspoon, whose `hs.ipc` speaks this kind of port:

```lua
local port = hs.ipc.remotePort("com.hovnatan.windowd")
local _, reply = port:sendMessage("", 1)          -- list
local windows = hs.json.decode(reply).windows
port:sendMessage(tostring(windows[2].id), 2)      -- the window before this one
```

A round trip takes 0.16 ms (200 status calls from Hammerspoon). A list asks no
app: it is answered from what AltTab's tracking already holds, 13 windows in
0.1 to 0.2 ms inside the daemon, and `windowd list` from a shell in 5 ms, the
process's start included. A start of the daemon had all 13 windows 0.6 s on. It
holds about 85 MB.

## How it works

```text
launchd --> windowd
              |-- AltTab's window tracking (Vendor/alt-tab-macos, unchanged)
              |     WindowServer events, one accessibility observer an app,
              |     which surface is a window, titles, state, tab groups, focus
              |-- the dwelled order, on top of AltTab's focus
              |-- message port com.hovnatan.windowd  <-- clients
              '-- ~/Library/Logs/windowd/<UTC day>.log, if asked for
```

- **The tracking is AltTab's.** `Package.swift` lists the files of AltTab that
  are built into the daemon, 79 of them: its model of apps and windows, its
  WindowServer and accessibility layers, its events, its focus. They are
  compiled from the submodule as they are. How they work is written beside them:
  `Vendor/alt-tab-macos/src/windowserver/*.md` and `src/switcher/state/*Specs.md`.
- **What they need of the rest of AltTab is stood in for** by
  `Sources/windowd/AltTabShims.swift`: the app object, the switcher's session
  and views, the settings, the thumbnails. No switcher is ever up, so that code
  compiles and does not run. The settings are one fixed set: every window on
  every Space, hidden and minimized ones too, a group of tabs as one window, no
  row for an app without a window.
- **It is started as AltTab starts it** (`Sources/windowd/AltTabHost.swift`):
  the calls of AltTab's launch that are about windows, in their order.
- **A list** runs the pass AltTab runs before its switcher shows (which windows
  to show, sorted), reads the result, and puts it in the dwelled order. No app
  is asked. Then, as AltTab does once its switcher is up, it has the model
  looked over in the background, at most once a second; what that corrects is
  in the next list.
- **A focus** is AltTab's: it switches Space, restores a minimized window,
  unhides a hidden app.
- **The dwell** is the daemon's (`Sources/windowd/FocusTracker.swift`). AltTab
  calls out when its model changes or the focus moves; the daemon then reads
  which window AltTab holds as focused in the app in front.
- **It runs as an app without a Dock icon** (`NSApplication`, activation policy
  prohibited): the WindowServer sends window events only to such a process, and
  AltTab's code expects one.

| Source | What is in it |
| --- | --- |
| `Vendor/alt-tab-macos` | AltTab, a submodule pinned to a release |
| `Package.swift` | which of AltTab's files are built |
| `Sources/windowd/AltTabShims.swift` | stand-ins for the rest of AltTab |
| `Sources/windowd/AltTabHost.swift` | starting AltTab's tracking |
| `Sources/windowd/Daemon.swift` | the requests, answered from AltTab's model |
| `Sources/windowd/FocusTracker.swift` | the dwell's clock, the order kept |
| `Sources/WindowdCore/MruState.swift` | the dwelled order, no clock, no macOS |
| `Sources/WindowdCore/Wire.swift` | the messages |

### Moving to a later AltTab

```bash
git -C Vendor/alt-tab-macos fetch --depth 1 origin tag <version>
git -C Vendor/alt-tab-macos checkout <version>
swift build
```

A file AltTab renamed fails the build by its name in `Package.swift`; a call
into its switcher that changed fails on a name in `AltTabShims.swift`. Then
compare AltTab's launch (`src/App.swift`) with `AltTabHost.swift`, read what
changed in the files built, and run the live checks below.

## Tests

```bash
swift test
```

covers the order and the messages. AltTab's tracking has tests of its own in its
repository, which this build does not run. The rest needs a live desktop,
unlocked, with the daemon running:

1. **Every window found.** `windowd list` has one row for each window Mission
   Control shows, a window with tabs once.
2. **Focus across Spaces.** Send `focus` for a fullscreen window on another Space,
   a minimized one, and one of a hidden app.
3. **Dwell.** With `--dwell 2 --log`, glance at a window for under 2 s, move on,
   and read the day's log: `focus <id> ... dwell 2.0 s` with no `dwelled:` line after
   it.
4. **Locked screen.** Run `windowd list` from another machine over ssh while the
   screen is locked, and again after unlocking: the same windows both times.

## Gotchas

- **A window can be missing for the reasons it is missing in AltTab.** Its issue
  tracker is the place to look first; `windowd surfaces` shows what the tracking
  holds, and `--log --verbose` what it did.
- **The log can carry titles.** AltTab's lines name windows by title; windowd's
  own never do.
- **The build warns of 340 unhandled files.** They are AltTab's notes, tests and
  resources beside the files built, which the package manager sees and has no
  rule for.
- **Private functions.** AltTab links the WindowServer's by name. On a macOS
  that dropped one the daemon does not start, and
  `~/Library/Logs/windowd.stderr.log` has the loader naming it.
- **Two daemons.** The second exits at once: the port name is taken.
- **launchd restarts it after a crash only.** An exit is the daemon saying it
  cannot run; the reason is the last line of
  `~/Library/Logs/windowd.stderr.log`.

## Acknowledgements

- **[AltTab](https://github.com/lwouis/alt-tab-macos)** (GPL-3.0), by lwouis and
  contributors, does the work here. windowd replaced AltTab behind its author's
  own switcher, and since 2026-12-03 it is AltTab's window tracking with a
  message port in front: that code is built from AltTab's repository, a
  submodule pinned to a release, with none of its files changed or copied into
  this one. What is windowd's own is the small part around it: the stand-ins
  for AltTab's switcher, the dwelled order, the messages and the command line.
  A window's fields are named as AltTab's `--detailed-list` names them.
- **[yabai](https://github.com/koekeishiya/yabai)** and
  **[Hammerspoon](https://github.com/Hammerspoon/hammerspoon)** (both MIT):
  the versions before AltTab's code came in reached windows through private
  functions that these two made common knowledge.

windowd's own part was written with an AI model (Claude). Versions up to commit
`860c72e` tracked windows with code of their own, written without AltTab's
source being opened.

## Licence

GPL-3.0, as AltTab's: see `LICENSE`.
