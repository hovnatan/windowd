# windowd

A headless macOS daemon that lists every app's windows across all Spaces, in the
order they were last used, and brings any one of them forward. It has no window,
no shortcut and no settings: a client (a Hammerspoon script, say) asks it over a
Mach message port and draws its own switcher. The same binary is the command
line that asks it.

It does the part of [AltTab](https://github.com/lwouis/alt-tab-macos) that a
custom switcher needs, `--detailed-list` and `--focus`, and nothing else. It
shares no code with AltTab and carries the same licence;
[Acknowledgements](#acknowledgements) says what it owes.

## Status (2026-12-02)

Early. Checked on macOS 27.2 only.

| Part | State |
| --- | --- |
| The order, with and without a dwell; messages | unit-tested |
| Message port, from Hammerspoon and the command line | checked live |
| Private functions on macOS 27.2 | all five found at start |
| Finding windows on other Spaces | **not yet checked live** |
| Bringing a window forward | **not yet checked live** |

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
(newest first). The dwelled part survives a restart of the daemon; it is in
`~/Library/Application Support/windowd/mru.json`, dropped after a reboot, since
window ids start over then.

A panel over the window (the client's own switcher, Spotlight) or the lock screen
pauses the dwell: the window stays the current one and its time starts over when
the focus is back on it.

## Install

```bash
git clone https://github.com/hovnatan/windowd && windowd/install.sh
```

`install.sh --dwell 2` sets the dwell; run it again to change it.

It needs Xcode's command line tools (`swift`). It builds, signs, copies the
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

The daemon logs each action (ids and bundle ids, never a title) to
`~/Library/Logs/windowd/<UTC start>_windowd/events.log`, a directory per run;
`install.sh --log-root <dir>` puts them elsewhere. Nothing prunes them.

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
apps: 12, 12 watched
windows: 26
searches running: 0
app in front: pid 85669
current window: 21300
order kept: 21300 37705 111
log: /Users/me/Library/Logs/windowd/20261202_195650_windowd/events.log
$ windowd rescan
```

`list` is in the daemon's order, the window in front first. Each command sends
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
| 1 | list | `{"ok":true,"windows":[...]}`, most recent first |
| 2 | focus, body `19321` | `{"ok":true}` |
| 3 | status | `{"ok":true,"status":{...}}` |
| 4 | rescan | `{"ok":true}` |
| any | on failure | `{"ok":false,"error":"..."}` |

A window is `id`, `title`, `appBundleId`, `appName`, `isMinimized`,
`isFullscreen`, named as in AltTab's `--detailed-list`.

From Hammerspoon, whose `hs.ipc` speaks this kind of port:

```lua
local port = hs.ipc.remotePort("com.hovnatan.windowd")
local _, reply = port:sendMessage("", 1)          -- list
local windows = hs.json.decode(reply).windows
port:sendMessage(tostring(windows[2].id), 2)      -- the window before this one
```

A round trip takes 0.16 ms (200 status calls from Hammerspoon), where starting
AltTab's command line took 14 to 33 ms.

## How it works

```text
launchd --> windowd
              |-- NSWorkspace: apps launched, activated, quit; Space changed
              |-- one accessibility observer an app: window created, focus moved
              |-- message port com.hovnatan.windowd  <-- clients
              '-- <log root>/<UTC start>_windowd/events.log
```

- **Finding windows.** An app lists only the windows of the Space in view
  (`AXWindows`). Those on other Spaces are reached by asking for the app's
  accessibility elements by number, 0 to 32,767, and keeping the ones that are
  windows (`_AXUIElementCreateWithRemoteToken`). That search runs when the daemon
  starts, when an app launches (and 5 s later), and when the screen is unlocked.
  From then on the app's observer announces each new window.
- **What is a window.** Accessibility subrole `AXStandardWindow` or `AXDialog`,
  with a WindowServer id, in an app with a Dock icon. Menus, tooltips and the
  helper surfaces Chrome and Electron keep have other subroles.
- **Titles and state** are read from the apps at each list, side by side, for at
  most 150 ms. A window whose title read says it is gone is dropped then. An app
  that does not answer in time is shown with its last titles and named in the log.
- **Bringing forward.** `_SLPSSetFrontProcessWithOptions` with the window's id
  (this is what switches Space), two event records that make it the key window,
  then `AXRaise`. A minimized window is restored first, a hidden app unhidden.
- **Threads.** All state belongs to the main thread. Every call that waits on an
  app runs on a background queue with a 1 s limit, so a hung app delays nothing
  but its own windows.

SkyLight is the private framework under the WindowServer. Two of the five private
functions come from it; `Sources/windowd/PrivateApi.swift` lists all five and what
each is for. None has a header or a promise to stay, so each is looked up by name
at start, and a missing one stops the daemon with a line naming it.

| Source | What is in it |
| --- | --- |
| `Sources/WindowdCore/MruState.swift` | the dwelled order, no clock, no macOS |
| `Sources/WindowdCore/Wire.swift` | the messages |
| `Sources/windowd/Daemon.swift` | the wiring; its header is the event table |
| `Sources/windowd/Accessibility.swift` | reading windows, the search |
| `Sources/windowd/Focuser.swift` | bringing a window forward |

## Tests

```bash
swift test
```

covers the order and the messages. The rest needs a live desktop, unlocked, with
the daemon running:

1. **Every window found.** Compare the ids of a list message with those of
   `AltTab --detailed-list`, or with what Mission Control shows.
2. **Focus across Spaces.** Send `focus` for a fullscreen window on another Space,
   a minimized one, and one of a hidden app.
3. **Dwell.** With `--dwell 2`, glance at a window for under 2 s, move on, and
   read `events.log`: `focus <id> ... dwell 2.0 s` with no `dwelled:` line after
   it.

## Gotchas

- **Locked screen.** Apps answer `AXWindows` and `AXFocusedWindow` with the app
  itself, and no window has an id. A daemon started while locked finds nothing
  and searches again at unlock.
- **Element numbers are not small.** The login window's was 2477. A search of
  the first 1,000 numbers, which is the usual advice, misses windows. All 32,767
  take 0.4 to 1.1 s for one app, 1.4 to 2.3 s with twelve searched at once.
- **Why not CoreGraphics' window list.** `CGWindowListCopyWindowInfo` over all
  windows took 164 to 190 ms on a machine where a system service had leaked ten
  thousand of them, and it cannot tell a window from a helper surface anyway.
- **Two daemons.** The second exits at once: the port name is taken.
- **launchd restarts it after a crash only.** An exit is the daemon saying it
  cannot run; the reason is the last line of its `events.log` and in
  `~/Library/Logs/windowd.stderr.log`.

## Acknowledgements

- **[AltTab](https://github.com/lwouis/alt-tab-macos)** (GPL-3.0), by lwouis and
  contributors, is where the idea comes from and what windowd replaced on its
  author's machine. Its command line's `--detailed-list` and
  `--focus` are the two things windowd does, and a window's fields are named as
  AltTab names them, so a client written for one reads the other. That a window
  on another Space can be listed and focused at all was learned from using it.
- **[yabai](https://github.com/koekeishiya/yabai)** and
  **[Hammerspoon](https://github.com/Hammerspoon/hammerspoon)** (both MIT) are
  where the private functions became common knowledge: reaching an app's windows
  by element number, and the event records that make a window the key one, whose
  layout is as they send it.

No file or function of AltTab's is copied or adapted here, and its source was not
opened while this was written. It was written with an AI model (Claude), which
knows these techniques from public code it was trained on and cannot say from
which project each piece came; "independent" is as far as the claim goes.

## Licence

GPL-3.0, as AltTab's: see `LICENSE`.
