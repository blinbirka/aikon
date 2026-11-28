# Aikon — notes for coding agents

A macOS menu-bar app that shows the state of Claude Code sessions. Swift 6,
SwiftUI, SwiftPM, no third-party dependencies.

## Install it in one command

```sh
bash scripts/install.sh
```

Builds a universal release, assembles and signs `Aikon.app`, replaces
`/Applications/Aikon.app`, checks the signature, starts the new app and
deletes the leftover copy in `build/`. The version number comes from the
latest git tag, and `Info.plist` records the commit as `AikonCommit`. The script
refuses to run and says why if the machine is missing something.

Requirements it checks: macOS 14+, Xcode command line tools, Swift 6.0+.

The app has no Dock icon (`LSUIElement`); after installing, look in the menu
bar. Login-at-startup and the session-status hook are switched on inside the
app's own Settings window, not by the installer.

## Everyday commands

```sh
swift build -c release      # build
swift test                  # full suite, fast, no network, no fixtures on disk
bash scripts/bundle.sh 0.1.0   # build + assemble + sign build/Aikon.app
bash scripts/release.sh 0.1.0  # the zip that goes to a GitHub release
```

`scripts/release.sh` builds from `git archive HEAD` inside a temp directory
outside `$HOME`. That is deliberate: SwiftPM bakes the build directory's
absolute path into the binary, so building a release from a checkout under
`/Users/<name>` ships that name inside the app where `strings` finds it. Keep
the copy-out-of-home step and the `$HOME` check at the end of that script.

Uncommitted changes never reach a release build. Commit first, then release.

## Layout

| Path | What lives there |
|---|---|
| `Sources/Aikon/` | the app; one type per file, named after the file |
| `Sources/Aikon/Resources/hook/aikon-hook.sh` | the hook the app installs into `~/.claude/settings.json` |
| `Sources/Aikon/Resources/*.lproj/` | English and Russian interface strings |
| `Tests/AikonTests/` | the whole suite, one file per source file |
| `scripts/` | build, bundle, release, install |

## House rules

- **Everything in the repository is in English** — code, comments, test names,
  commit messages. The interface itself is bilingual through the string files.
- **Every user-visible string goes through `L.string` / `L.format`** and must
  exist in both `en.lproj` and `ru.lproj`. A guard test walks every source file
  and fails on a missing key, and forbids `NSLocalizedString`,
  `String(localized:)` and `bundle: .module` anywhere outside `L.swift`.
- **Comments say why, not what.** The code says what.
- **The app is signed ad-hoc at the end of `bundle.sh`, after every file is in
  place.** Copying anything into the bundle afterwards invalidates the
  signature, and macOS then refuses the app as damaged with no way around it.
- **A change to the app is not done until it is installed.** Committing to
  main does not put the fix in front of the user; `bash scripts/install.sh`
  does. A logo fix once sat on main for three weeks while an older build kept
  running. `scripts/check-installed.sh` is wired up as a Claude Code Stop hook
  on the maintainer's machine and blocks finishing while `/Applications`
  lacks main's latest app commit.
- **Network: one unauthenticated GET to the GitHub releases API, at most once
  every three days (switchable off in Settings), plus, only if the user turns
  Server on in Settings, one ssh connection a minute to their own server.**
  Nothing else leaves the machine (the review-queue folder is read locally;
  opening a session hands a local `vscode://` URL to macOS). "Reviewed" on a
  Mac entry deletes the local file; on a server entry it deletes that file on
  the server. If any of this changes, `README.md`, `README.ru.md`,
  `SECURITY.md` and the About screen all have to change with it.

## Review queue

Aikon reads `~/.claude/review-queue/*.json`, one entry per Claude Code
session (the file is named after `session_id`): `session_id`, `session_title`
(the VS Code tab name, may be empty), `cwd`, `project`, `title` (up to 55
characters), `priority` (`people|blocking|quick`), `rank` (1-3; 9 when missing, as in the writer), `added`.
Entries are written by `~/.claude/tools/review-queue.py`, which lives outside
this repo. Old per-folder files (`cwd-<hash>.json`, no `session_id`) still
show, as a session that can only open its folder. An entry is deleted when the
user writes in that session (a UserPromptSubmit hook).

The block sits at the top of the menu and is grouped by folder (`cwd`,
normalized). Folders are ordered by their most urgent session, sessions inside
a folder by `rank`, then `added` (older first), then folder path / entry file
as a stable last key. A folder row has the live status symbol of that folder's
most urgent running session (blank column if none; its sessions are not listed
in the status groups), the project icon and name, and the mark of its most urgent
queued session; clicking it brings the
folder's window forward, and it has no checkmark. Session rows sit under it,
indented to start under the name: the session title (or "Session"), then the
ask, wrapped to at most 3 lines. A queued folder is not listed again in the
status groups or as an idle or pinned project. Clicking a session row reveals
the folder window, then after a short delay opens
`vscode://anthropic.claude-code/open?session=<session_id>` through
`NSWorkspace` (the Claude Code extension's handler: it focuses the tab if the
session is open, otherwise opens that conversation). The delay is there
because the URL goes to whichever window is frontmost when it arrives. The URL
is local; nothing goes over the network. Hovering a session row swaps the
priority mark for a "Reviewed" checkmark button that **deletes that session's
file** (`ReviewQueue.remove`) and refreshes at once; it must not fall through
to the row click.

Two subfolders are not entries: `clear/*.json` (`{"cwd","at"}`, optionally
`session_id`, written by an outside hook) marks a finished session as "nothing
for you" when `at >= since - 10 s`, matched by `cwd`; `sessions/` belongs to
the writer and is never read. `read` skips both. The folder is read locally
only; nothing is sent anywhere.

## Server

Off by default (Settings > Server: switch + host alias from `~/.ssh/config`).
When on, `ServerClient` polls once a minute over ssh (script via stdin, at most
one ssh at a time) and `PanelModel` merges the snapshot: sessions, project
folders, review-queue entries. A folder name that exists on both machines is one
**paired** project (`ProjectPlaces`). In Settings > Projects a paired project
carries `apple.logo` + `server.rack` next to its name and the pair is broken or
restored by right-clicking it; there is no separate list of pairs (one line per
pair once pushed the project list out of the window). Every server-only folder
is listed there too (`onServer`), so it can get an icon or a pin. A session of a paired project on the server carries the Mac folder as
`path` and the real folder as `serverPath`. A paired project with sessions in
both places is one row (`PlaceStatus.merge`), the more urgent session on top and
the other place in `Session.other`. With the server on, rows get an `apple.logo`
or `server.rack` mark; a queue session row has it in front of its title. Clicking
opens where the most urgent session waits (`OpenTargets`); hovering a paired row
shows Mac and server buttons. Server opening is `--remote ssh-remote+<host>
<path>` through the editor CLI, with a `vscode://vscode-remote/...` URL as
fallback; a queued server session opens the folder, then after 0.6 s the session
URL. Offline: the last snapshot stays, server parts are dimmed, server-only rows
cannot be opened, the menu shows "Server offline, seen N min ago". With the
server off the menu is exactly the old one.

Screenshots of the server scenes (online, plus `-offline` next to it):
`.build/release/Aikon --render-screenshot-server out.png`.

## Settings > Projects list

Folders where a session ran are added to the list on their own, so they can be
named and given an icon. A folder whose every session was started by a program
(`entrypoint` `sdk-…` in the transcript, e.g. the Telegram bot's scratch runs
and its `<project>-tag-<date>` copies) is not added. The list hides entries
whose folder no longer exists; the entries stay in the config, so a folder that
comes back keeps its name and icon.

## Project icons

A project's look is the picture or emoji picked in Settings. A branch copy, a
folder named `<project>-<suffix>` next to a configured project, borrows that
project's look when it has none of its own (`ProjectMatching.mainProject`); the
longest matching name wins. The borrowed look shows in the menu only.

## Known limits

- Editors: VS Code and its forks (Cursor, Windsurf, VSCodium). Zed and the
  JetBrains IDEs keep their open windows somewhere else and are not supported
  yet — issue #1.
- Apple Silicon and Intel, macOS 14 and newer.
