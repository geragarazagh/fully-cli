---
name: fully-cli
description: "Sets up and checks Fully's CLI edition (a title-bar double-click fills the window to the screen and it keeps that size; no window) via fully-cli: status, fill a window, Open at Login, start, stop, silent update, macOS's own double-click setting. Use when installing, inspecting or configuring fully-cli, or when a Fully with no window must be set from a terminal."
license: MIT
compatibility: "Apple silicon Mac with Fully's CLI edition installed (brew install geragarazagh/tap/fully-cli)."
---

# Fully (CLI edition)

Fully makes a double-click on any window's title bar fill the screen's visible frame as a plain frame, not a macOS tile, so the window keeps that size when dragged. The CLI edition has no window: every setting is a `fully-cli` command, and updates install themselves silently. The system shows it as «Fully» with its icon (Login Items, Accessibility, Activity Monitor). The windowed Fully (`brew install geragarazagh/tap/fully`) is the same app with a settings window; only one of the two is installed at a time.

## Locate the CLI

```sh
fully-cli --help
```

If it is missing, install with `brew install geragarazagh/tap/fully-cli`. If the windowed Fully is installed, `fully-cli` may be its smaller command line (no `login`, `start`, `stop`, `update`, `double-click-settings`): check `--help`.

## Set it up once

```sh
fully-cli start          # runs in the background; without Accessibility, macOS asks for it now
fully-cli login on       # Open at Login; shows as «Fully» in System Settings > General > Login Items
fully-cli status --json  # version, running, watching, terminalAccessibility, macOSDoubleClick, macOSDoubleClickReady, openAtLogin
```

Two things only the user can do in System Settings:
- Accessibility for Fully: Privacy & Security > Accessibility (macOS 27: «Device Control and Data Access»), turn Fully on. Fully notices the grant within about 3 seconds and restarts itself.
- macOS's own title-bar double-click must be None («No Action», on macOS 13-15 «Do Nothing»), or macOS acts too: `fully-cli double-click-settings` opens Desktop & Dock there. `macOSDoubleClickReady` in `status` says whether it is.

## Commands

- `fully-cli status [--json]`: version, running state, this terminal's Accessibility grant (`terminalAccessibility`: the grant `fill` uses, not Fully's own), `watching` (the running copy has started watching double-clicks, which takes Fully's own grant), macOS's double-click value and whether it is None, Open at Login.
- `fully-cli fill [APP_NAME]`: fills the frontmost (or named) app's focused window now; needs the terminal's own Accessibility grant; exit 1 when the app does not answer or nothing changes. Exit 0 prints the frame before and after; it does not promise a full screen: a window that cannot grow is only centred.
- `fully-cli why`: why a window does or does not fill; the user puts the pointer on the spot within 3 seconds, nothing is clicked, no titles or texts are printed.
- `fully-cli login on|off`: Open at Login. Run `login on` again after `brew upgrade --greedy`, which moves the app. If macOS asks for approval, the user turns Fully on in System Settings > General > Login Items & Extensions.
- `fully-cli start` / `fully-cli stop`: start in the background / quit. `start` and `login on` also name what is still missing (Accessibility, macOS's own double-click); `stop` says when a title-bar double-click then does nothing at all.
- `fully-cli update`: check for an update now (Fully must be running, else exit 1); a found one installs and Fully restarts by itself. It also checks daily on its own.
- `fully-cli double-click-settings`: opens System Settings > Desktop & Dock at «Window title bar double-click action».
- `fully-cli --version`, `--help`. Unknown flags exit 1.

## Customizing & rebuilding from source

Clone `https://github.com/geragarazagh/fully-cli`, read `AGENTS.md`, edit the spring timing or hit-test rules in `main.swift`, run `./build` (Xcode Command Line Tools are enough for an ad-hoc build; an ad-hoc build needs Accessibility granted again).
