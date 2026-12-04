# Security

Aikon is a solo hobby project. There is no security team and no SLA, but
reports are read and taken seriously.

## Reporting a vulnerability

Open an issue at https://github.com/blinbirka/aikon/issues, or email
[dorogova.ann@gmail.com](mailto:dorogova.ann@gmail.com) (the address listed
in [README.md](README.md)) if you'd rather not file it publicly.

There is no fixed response time to promise. Include what you found, how to
reproduce it, and the version of Aikon (Settings shows it).

## Scope

In scope: the Aikon app itself (this repository) and the install/build
scripts in `scripts/`.

Out of scope: Claude Code, VS Code, and GitHub's API. Report issues with
those to their own maintainers.

## What Aikon actually does with your data

This is what the code does, not a promise beyond what's checked in:

- It reads Claude Code session transcript files from disk, locally, from the
  folder set in Settings (`~/.claude/projects` by default). It also reads
  the list of folders VS Code currently has open, Claude Code's records of
  running sessions in `~/.claude/sessions` (and in any other `~/.claude*`
  config folder that shares those transcripts) and the arguments of running
  processes (to tell an open tab from a closed one), and the review queue in
  `~/.claude/review-queue` (small JSON files other local tools write, one per
  session), including its `clear/` subfolder of markers. None of it leaves the
  machine. The one thing Aikon writes there is a delete: pressing the
  "Reviewed" button removes that session's file. Clicking a queued session
  also hands a local `vscode://anthropic.claude-code/open?session=<id>` URL to
  macOS, which passes it to VS Code; it is not a network request.
- It makes one network request of its own: an unauthenticated `GET` to
  `api.github.com` to check for the latest release, at most once every three
  days. It carries no auth header, no cookies, and no body. It can be
  switched off entirely in Settings. Off means no request is made, not
  "made and ignored".
- Only if you switch it on in Settings (Server, off by default), it opens one
  `ssh` connection a minute to your own server. The host is an alias from your
  `~/.ssh/config`, validated before it becomes an argument (no leading dash, no
  spaces or shell characters); the script it runs is sent over stdin, not
  built from file contents. It reads session state and tab names, project
  folder names and the review queue there, and pressing "Reviewed" on a server entry deletes
  that one file on the server (the entry id is validated first). Nothing is
  sent to anyone but that server. Off means no connection is made.
- It sends no telemetry and no analytics of any kind.
- Before it registers its session-status hook, it backs up
  `~/.claude/settings.json` and only then adds its own hook entry, leaving
  the rest of the file alone.
