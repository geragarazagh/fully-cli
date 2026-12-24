<picture><source media="(prefers-color-scheme: dark)" srcset="docs/icon-github-dark.png"><img src="docs/icon-github.png" width="128" alt="Fully icon"></picture>

# Fully CLI

Window maximizer for Mac without a window, set from the command line by a person or an agent: a title-bar double-click fills the screen, and the window keeps that size when dragged.

Apple silicon.

## Install

```sh
brew install geragarazagh/tap/fully-cli
fully-cli start
fully-cli login on
fully-cli double-click-settings
```

Or download [`Fully.dmg`](https://github.com/geragarazagh/fully-cli/releases/latest/download/Fully.dmg); the command is then `/Applications/Fully.app/Contents/MacOS/Fully`.

Turn Fully on when macOS asks for Accessibility, and set the title-bar double-click to No Action (Do Nothing on older versions of macOS).

## Commands

```text
Usage: fully-cli status [--json]        prints version, running state, this terminal's Accessibility, macOS double-click setting and Open at Login
       fully-cli fill [APP_NAME]        fills the frontmost or named app's focused window to visibleFrame
       fully-cli why                    says what a double-click where the pointer is would do, and why
       fully-cli login on|off           turns Open at Login on or off
       fully-cli start | stop           starts Fully in the background / quits it
       fully-cli update                 checks for an update now and installs it silently
       fully-cli double-click-settings  opens macOS's own title-bar double-click setting (Fully needs No Action; on macOS 13-15 Do Nothing)
       fully-cli --version | --help
```

The same app with its window: [Fully](https://github.com/geragarazagh/fully).
