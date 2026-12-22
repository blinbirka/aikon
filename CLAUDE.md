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
the folder window, then opens
`vscode://anthropic.claude-code/open?session=<session_id>&windowId=<n>` through
`NSWorkspace` (the Claude Code extension's handler: it focuses the tab if the
session is open, otherwise opens that conversation). Without `windowId` VS Code
hands the URL to the window that last had focus, and on 13.12 the previous
window kept catching it ("Couldn't open that session here") before the right
one came forward. `<n>` is VS Code's own window number, read from its logs
(`EditorWindowIDs`: `logs/<launch>/window<n>/exthost/exthost.log` names the
workspace storage, whose `workspace.json` names the folder). A folder that is
not open yet waits up to 8 s for its new window to show there; with no number
the URL goes unpinned after 0.6 s, as before. Mac only; server sessions still
use the plain delay. The URL is local; nothing goes over the network. Hovering a session row swaps the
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
one ssh at a time) and `PanelModel` merges the snapshot: sessions (with their tab
names), project folders, review-queue entries. Server sessions count when their folder is
under `~/Projects` or `~/Obsidian` (her vault, `~/Obsidian/Birka` on both
machines) or is the server's home folder itself ("Home folder", 🏠:
she works from there with no project open). A folder at the same place under
the home on both machines (`Projects/<name>` or `Obsidian/<name>`) is one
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
<path>` through the editor CLI, `<host>` being the alias a Remote-SSH window
already has that folder open with (`OpenWindows.remoteHost`; one server can sit
behind several aliases and VS Code counts each as another machine), else the
one from Settings, with a `vscode://vscode-remote/...` URL as
fallback; a queued server session opens the folder, then after 0.6 s the session
URL. Offline: the last snapshot stays, server parts are dimmed, server-only rows
cannot be opened, the menu shows "Server offline, seen N min ago". With the
server off the menu is exactly the old one.

Screenshots of the server scenes (online, plus `-offline` next to it):
`.build/release/Aikon --render-screenshot-server out.png`.

## Tabs under a menu row

A status-group row stands for a folder. When the folder has two or more of
the board's sessions (`PanelModel.sessionsUnder`, same rule as
`boardSessions`, matched by `path` alone so a paired project's Mac and server
sessions count together), the row turns into a header — project icon, name,
branch, no status symbol, state line or unread dot — and each session gets an
indented row under it (`TabSessionRow`): status symbol, tab name (or
"Session"), status and age with the place mark when the server is on, unread
dot. Clicking a session row opens that tab (`PanelModel.openSession`); the
header still brings the folder forward. A folder with one session stays one
row as before. Her choice "Б" on 13.12: she could not reach a second tab of a
project from the menu. A queued folder leaves the status groups, so its live
tabs that are not in the queue (`PanelModel.sessionsBeside`: written in the
last 30 minutes or waiting for her, no idle fallback) get the same rows under
its queue entries.

## Session board

"Sessions window" in the menu footer opens `SessionBoardWindowCoordinator`'s
window: every running session (Mac and server, queue entries included, no
idle or pinned projects) as `SessionBoardView`, two columns of rows in the
menu's order, built for a 7" touch display at 1024×600 (macOS sometimes scales
it to 1024×576; the layout is checked at 576). Unlike the menu it lists
sessions, not folders: `PanelModel.boardSessions` keeps a folder's sessions
written to in the last 30 minutes or waiting for her (an open VS Code window
keeps a whole day of transcripts "live"), and the menu's one row when none is
left; scripted `sdk-…` runs are left out, on the server too (the dump
carries each transcript's `entrypoint`). A project's sessions form one card
(her sketch, 01.12): a band in the project's colour with its icon and name,
then one row per session, every row alike: status symbol with the Mac/server
mark in its corner, the session name in bold, the ask or status below, the
age on the right; rows split by a hairline. A project cut by the column break
gets its band again. The two columns are split where their heights come out
closest (bands count), one row height for both. The band colour is the
folder's VS Code window colour (`titleBar.activeBackground`, else
`peacock.color`, from `.vscode/settings.json`, re-read once a minute), so a
project looks the same in Aikon and VS Code; without one, the average colour
of the project's picture or emoji (`ProjectTint`). A server-only folder has
no settings file on the Mac, so the server dump sends each project's colour
lines (`V`) and Aikon uses them when the Mac has none. With 12 sessions in many
projects rows come out near 48 pt. A row's
title is the VS Code tab name (`custom-title`, else `ai-title`, read from the
transcript tail); the server sends the last title entry of each kind from
the whole file, since it keeps nothing between polls. The display is
any external one that isn't the Lenovo monitor (vendor 12462) — the 7" reports
a different maker's number per connection (`TouchScreen`). With Settings >
General > "Open the sessions window at launch" on (off by default) the window
opens at launch, full screen on that display (a desktop of its own) or as a
plain window without it; plugging the display in later doesn't open it. Touch there is clicks only (a separate touch-click agent): no hover, no
scroll, rows stretch to fill the screen when there are few, text never below
13. The hosting view accepts the first click, because every tap leaves the
window inactive behind VS Code. A tap opens that very session's tab, the way
a review-queue row does (`PanelModel.openSession`, `SessionOpening.swift`). The Dock icon stays while any
Aikon window is open (`AppActivation`). Pictures at the display's own size:
`.build/release/Aikon --render-screenshot-board <folder>`.

## Which sessions are live

An open folder used to keep every session of its last day in the menu,
closed tabs included. Now a session counts only while a `claude` process
holds it (`LiveSessions`): Claude Code's `~/.claude/sessions/<pid>.json`
(`sessionId`, alive pid), or `--resume=<id>` in a running process's
arguments (a restored tab nobody has typed in yet has only that). A project
run with its own `CLAUDE_CONFIG_DIR` (`~/.claude-upjob`, its `projects` a
link to the shared one) keeps its records in that folder, so every
`~/.claude*` folder whose `projects` leads to the same transcripts is read
(`LiveSessions.recordFolders`). The server
dump sends the same as `R` lines. With no records at all (older Claude Code)
the old rule stands. A closed window's transcript also goes stale by its last
stamped entry, not the file date: VS Code appends bookkeeping on close.
A live session's time is its last stamped entry too (Mac and server, the
dump's `A` line): Claude Code appends the same bookkeeping to idle running
sessions, and on 03.12 Telegram-started tmux sessions silent for two days
came back on the sessions window for half an hour.

Status (`StatusRules`): 🏁 loses while the transcript says Claude is back at
work (a Stop hook sent it on) or background agents / Monitor watches it
launched have not reported (`BackgroundWork`); background shell commands are
not counted (dev servers run for hours). A ❓ written after the turn ended
(idle_prompt, a reminder a minute later) counts as that end, not a question.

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
- Session statuses: verify with a screenshot of the Aikon monitor while sessions are alive on both the Mac and the server; never write "fixed" without that screenshot (Anna 04.12, 5 rounds on statuses 01–04.12).
