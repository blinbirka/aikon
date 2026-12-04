[English](README.md) · [Русский](README.ru.md)

# Aikon

Aikon shows the status of AI coding sessions inside your editor. Right now it
works with Claude Code and the VS Code family of editors.

![Aikon in the menu bar](docs/screenshot.png)

Every folder with a session is in the menu, with its state and the time since
the last activity. Click a line and that folder's editor window comes to the
front.

Sessions you have queued for review (`~/.claude/review-queue`) are pinned to
the top of the menu, grouped by folder: the folder with the most urgent session
comes first, and each session under it has its tab name and a short caption of
what to look at. Click a session and its folder's window comes forward and the
session opens (through a local `vscode://` link, nothing goes over the
network). Hover a session and press the checkmark to mark it reviewed (this
deletes its file from the queue folder). A finished session that said it needs
nothing from you shows "nothing for you".

"Sessions window" in the menu opens every running session as a two-column
list of large rows, made for a small touch screen beside the laptop: one row
per session, a project's sessions together under its name; tap a row and
VS Code opens that session's tab. On the
maintainer's desk, any extra display other than the main Lenovo monitor is
taken for the touch screen. With "Open the sessions window at launch" on in
Settings (off by default), the window opens at launch, full screen on that
display.

## Install

1. Download the zip from [Releases](../../releases), unzip it, drag **Aikon**
   into Applications.
2. Aikon signs itself ad-hoc: there is no Apple certificate behind the
   signature, and Apple has not notarized it. macOS asks about it once.
   One line in Terminal, on any version of macOS:

   ```sh
   xattr -cr /Applications/Aikon.app
   ```

   Without the Terminal: on macOS 14, right-click Aikon, choose *Open*, then
   *Open* again. On macOS 15 and newer, double-click it, dismiss the warning, then
   go to *System Settings → Privacy & Security* and click *Open Anyway*.
3. Launch Aikon. It has no Dock icon, look for it in the menu bar.
4. Open **Settings → Status hook → Install**.

Step 4 is what makes the difference between *"Claude is busy"* and *"Claude asked
you something and stopped"*. The hook registers a handful of entries in
`~/.claude/settings.json`, backs the file up first, and leaves your other hooks
alone. Remove it from the same screen.

## What it reads

Session transcripts from the folder set in Settings (`~/.claude/projects` by
default), the list of folders your editor has open, Claude Code's own records
of running sessions in `~/.claude/sessions` (and in any other `~/.claude*`
config folder that shares those transcripts) together with the arguments of
running processes (to tell an open tab from a closed one), and the review queue
in `~/.claude/review-queue` (and its `clear/` subfolder), and the window
colour from a project folder's `.vscode/settings.json` for the session
window. All of it already sits on your disk. Out of a transcript Aikon reads the working folder, the
reason a session stopped, the session's tab name, when it last wrote, and
whether background work it started has reported back, never the conversation
itself.

Aikon makes one network request: to GitHub, at most once every three days, to check for a
newer release. Turn it off in Settings and it's gone entirely.

Only if you switch it on in Settings (Server, off by default), Aikon also opens
one ssh connection a minute to your own server, named by an alias from your
`~/.ssh/config`, to read the same things there: session status and tab names,
project folders and the review queue. Pressing "Reviewed" on a server entry deletes
that file on the server. Server status can lag by a few minutes, and when the
server is unreachable its rows are dimmed.

Nothing else goes out — no analytics, no project names, no session text.

## Requirements

macOS 14 or newer, on Apple Silicon or Intel, for the app from Releases.
Building it yourself additionally needs Xcode 16 or newer, which macOS 14 does
not ship with. Claude Code. An editor from the
VS Code family: VS Code, Cursor, Windsurf or VSCodium. Every one of them ships a
description of itself that Aikon reads, so it picks up whichever you have
installed.

Zed and the JetBrains IDEs keep their open windows somewhere else and need their
own bit of code. There is an open issue if you want to help.

## Usage limits

The menu can also show how much of your five-hour and weekly Claude limits you
have spent. Aikon doesn't measure that itself. It reads
`~/.claude/tools/notify/state/limits` if something else on your machine writes
that file: one line, `used5h used7d writtenAt reset5h reset7d`, shares as
fractions and reset times as unix seconds. No file, no block in the menu.

## Build from source

```sh
bash scripts/install.sh
```

That builds a universal app, signs it, puts it in `/Applications` and starts it. Needs
Swift 6, which comes with Xcode 16 or newer. No dependencies. The built app is
about 3.5 MB, the release zip about 1 MB.

If you hand this repository to a coding agent, `CLAUDE.md` at the root has the
commands and the house rules.

## Author

**Anna Dorogova**

[GitHub](https://github.com/blinbirka) ·
[adorogova.com](https://adorogova.com) ·
[LinkedIn](https://www.linkedin.com/in/annadorogova/) ·
[dorogova.ann@gmail.com](mailto:dorogova.ann@gmail.com)

MIT licence.
