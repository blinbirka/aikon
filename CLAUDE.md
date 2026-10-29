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
- **The update check is a single unauthenticated GET to the GitHub releases
  API, at most once every three days, switchable off in Settings.** Nothing
  else leaves the machine (the review-queue folder is read locally only).
  If that ever changes, `README.md`, `README.ru.md`,
  `SECURITY.md` and the About screen all have to change with it.

## Review queue

Aikon reads `~/.claude/review-queue/*.json`, one entry per project folder:
`cwd`, `project`, `title` (up to 55 characters), `priority`
(`people|blocking|quick`), `rank` (1-3), `added`. Entries are written by
`~/.claude/tools/review-queue.py`, which lives outside this repo. An entry is
deleted when the user writes in a session of that folder (a UserPromptSubmit
hook). Queued rows go at the top of the menu, ordered by `rank`, then `added`;
an entry with no live session gets its own row. The caption wraps to at most
3 lines. The folder is read locally only; nothing is sent anywhere.

## Known limits

- Editors: VS Code and its forks (Cursor, Windsurf, VSCodium). Zed and the
  JetBrains IDEs keep their open windows somewhere else and are not supported
  yet — issue #1.
- Apple Silicon and Intel, macOS 14 and newer.
