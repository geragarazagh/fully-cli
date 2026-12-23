# AGENTS.md — Fully (CLI edition)

Fully with no window: a title-bar double-click fills any app's window to the screen's visible frame as a plain frame (not a macOS tile), so dragging keeps its size; plain Swift + AppKit + Accessibility; every setting is a `fully-cli` command and Sparkle updates install silently. The windowed Fully is a separate repo (geragarazagh/fully); this one is a copy of its source with the window cut out (main.swift's event tap, hit-testing and spring fill are the same code: a fix there goes into both). No Xcode project; `./build` compiles directly with `swiftc`.

## Architecture

- `main.swift` — listen-only `CGEventTap` on left mouse down/up, Accessibility title-bar hit-tester (`judge`, `judgeWithPage` with temporary Electron `AXManualAccessibility`), critically damped spring fill (`fill`, `animate`), the 3 s fresh-copy Accessibility poll and self-relaunch. No window: without the grant, macOS's own question is asked when the app is opened (Finder, `open`, `fully-cli start`), never at login (`--background`); while Open at Login is on, `start` starts the login job's copy and opens it again, which asks.
- `cli.swift` — `fully-cli` (`status [--json]`, `fill [APP_NAME]`, `why`, `login on|off`, `start`, `stop`, `update`, `double-click-settings`, `--version`, `--help`); Open at Login as a launchd job running the app with `KeepAlive {Crashed}` (restarted after a crash, not after a clean quit) and `joinLoginJob()`, which keeps the running copy the job's own (any other launch kickstarts the job and exits; `login on`/`off` quit the running copy cleanly first, since unregistering kills the job's copy by signal). `status` and `fill` answer as the windowed `fully-cli` does; `status` adds `openAtLogin`.
- `updates.swift` — Sparkle 2.10.1 with a user driver that shows nothing: automatic download, installed at once through `updater(_:willInstallUpdateOnQuit:immediateInstallationBlock:)`; `fully-cli update` asks the running app over a distributed notification (with an id; requests without one are ignored, replies carry it) and prints its replies.

## Build

- `./build` — ad-hoc signed `Fully.app` (`-target arm64-apple-macos13.0`, LSUIElement). Works with Command Line Tools alone (`iconutil` fallback); full Xcode for `Assets.car` (required when `SIGN_ID` is set). `VERSION=… FEED=… ./build` only for a local update test. `TRACE=1 ./build` adds `--probe X Y`, `--fill X Y`, `--scan` (never Developer-ID signed).
- Release: `~/.local/share/signing/release .` (Developer ID, notarised DMG, `appcast.xml` for `releases/latest/download/appcast.xml` of this repo).

## Invariants

- **Zero keystrokes seen**: the event tap inspects mouse clicks only and never swallows or delays one.
- **Clean teardown**: `applicationShouldTerminate` waits for any in-flight fill or Electron check to restore `AXEnhancedUserInterface` and `AXManualAccessibility` (a silent update quits the app too).
- **No window, ever**: no NSWindow/NSAlert code; with no command it just runs in the background; unknown `--flags` exit 1.
- **Same bundle id and team as the windowed Fully** (`com.geragaraza.fully`, 4PWXU4KC48): settings and the Accessibility grant carry over; the two are alternatives (cask `conflicts_with`), never installed together. An ad hoc build has no team and needs the grant again.
- **Settings never written for Sparkle**: automatic updates come from Info.plist only, so the windowed edition, sharing the defaults domain, stays asking.
- **Not in /Applications**: installed where Spotlight does not index apps (Homebrew's Caskroom, `~/.local`), shown in Login Items by its name and icon.
