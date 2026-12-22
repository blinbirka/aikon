import Foundation

/// The one ssh call's payload: a small POSIX sh script run on the server, and
/// the parser for what it prints. The script only reads; it prints exactly the
/// things the Mac side reads locally, in a compact tab-separated form, and the
/// parser feeds them to the same code (`TranscriptIndex.findCWD` / `working`,
/// `StatusRules`, `StateReader`, `ReviewQueue.decode`).
///
/// Line kinds (fields split by a tab):
///   T <epoch>              server clock, to correct for clock differences
///   H <home>               server home directory
///   D <root>/<name>        a project folder: ~/Projects/* or ~/Obsidian/*
///   V <root>/<name> <text> its VS Code window colour lines, as in .vscode/settings.json
///   S <mtime> <text> <name>  a hook state file from the last 45 minutes (text = its content)
///   F <mtime> <path>       a transcript written in the last 30 minutes ...
///   C {"cwd":"..."}          ... its working folder ...
///   L <json>                 ... and a compact stand-in for each of its last turn entries
///   R <session id> <0|1>   a Claude Code session record; 1 while its process runs
///   Q <file> <json>        a review-queue entry
///   K <json>               a "nothing for you" marker from the last 45 minutes
///   E                      end; a dump without it was cut off and is thrown away
enum ServerDump {
    /// Transcripts quieter than this are not sessions, same as `TranscriptIndex.staleAfter`
    /// (the server has no editor windows to keep an older one alive).
    static let transcriptMinutes = 30

    /// State files and markers older than this cannot matter: they only count
    /// against a transcript written in the last 30 minutes (plus a 10 s slack),
    /// and the Mac's one-day window would send hundreds of dead files.
    ///
    /// Why the tail is boiled down on the server: the last transcript entry can be
    /// megabytes of tool output. `working(inTail:)` only looks at the entry type,
    /// the assistant's `stop_reason` and the shape of a user entry's `content`,
    /// so the server sends just those, as the same JSON shape.
    ///
    /// How the session was started (`P`) keeps a bot's scratch runs off the
    /// sessions window, as on the Mac.
    ///
    /// `A` is the last `timestamp` in the tail: bookkeeping lines carry none
    /// and refresh the file date of an idle session.
    ///
    /// `V` carries a project's window colour: Aikon paints a project in the
    /// colour of its VS Code window (`ProjectTint`), and a server-only folder
    /// has no settings file on the Mac to read it from.
    ///
    /// Title entries (`N`) come from the whole file, not the tail: the server
    /// keeps nothing between polls, and a rename is written once, so a tail
    /// would lose it. Only the last of each kind is sent, as written.
    static let script = #"""
    LC_ALL=C; export LC_ALL
    H="$HOME"; TAB="$(printf '\t')"
    printf 'T\t%s\n' "$(date +%s)"
    printf 'H\t%s\n' "$H"
    for d in "$H"/Projects/*/ "$H"/Obsidian/*/; do
      [ -d "$d" ] || continue
      n="${d%/}"; n="${n#"$H"/}"; printf 'D\t%s\n' "$n"
      v="$(grep -o -E '"(titleBar\.activeBackground|peacock\.color|activityBar\.background)"[[:space:]]*:[[:space:]]*"#[0-9a-fA-F]{6}"' "$d.vscode/settings.json" 2>/dev/null | tr '\n\t' '  ')"
      [ -n "$v" ] && printf 'V\t%s\t%s\n' "$n" "$v"
    done
    S="$H/.claude/tools/notify/state"
    find "$S" -maxdepth 1 -type f -name '*.*' -mmin -45 -printf '%T@\t%f\n' 2>/dev/null |
    while IFS="$TAB" read -r m n; do
      c=; IFS= read -r c < "$S/$n"
      printf 'S\t%s\t%s\t%s\n' "${m%.*}" "$c" "$n"
    done
    find "$H/.claude/projects" -maxdepth 2 -name '*.jsonl' -mmin -30 -printf '%T@\t%p\n' 2>/dev/null |
    while IFS="$TAB" read -r m f; do
      printf 'F\t%s\t%s\n' "${m%.*}" "$f"
      x="$(head -c 262144 "$f" | grep -a -m1 -o '"cwd":"[^"]*"' | head -n 1)"
      [ -n "$x" ] && printf 'C\t{%s}\n' "$x"
      y="$(head -c 262144 "$f" | grep -a -m1 -o '"entrypoint":"[^"]*"' | head -n 1)"
      [ -n "$y" ] && printf 'P\t{%s}\n' "$y"
      grep -a '^{"type":"\(custom\|ai\)-title"' "$f" | awk '
        length($0) < 2048 { if ($0 ~ /^{"type":"custom/) c = $0; else a = $0 }
        END { if (a != "") print "N\t" a; if (c != "") print "N\t" c }'
      z="$(tail -c 131072 "$f" | grep -a -o '"timestamp":"[0-9T:.Z-]*"' | tail -n 1)"
      [ -n "$z" ] && printf 'A\t{%s}\n' "$z"
      tail -c 131072 "$f" | grep -a '^{.*"type":"\(assistant\|user\)"' | tail -n 8 | awk '
        /"type":"assistant"/ {
          if (match($0, /"stop_reason":"[a-z_]+"/))
            print "L\t{\"type\":\"assistant\",\"message\":{\"stop_reason\":\"" substr($0, RSTART+15, RLENGTH-16) "\"}}"
          next }
        /"type":"user"/ {
          if ($0 ~ /"content":\[/) print "L\t{\"type\":\"user\",\"message\":{\"content\":[{}]}}"
          else if (match($0, /"content":"[^"]*/)) {
            s = substr($0, RSTART+11, 16); gsub(/[\\"]/, "", s)
            print "L\t{\"type\":\"user\",\"message\":{\"content\":\"" s "\"}}" } }'
    done
    for f in "$H"/.claude/sessions/*.json; do
      [ -f "$f" ] || continue
      p="${f##*/}"; p="${p%.json}"
      s="$(grep -o '"sessionId":"[^"]*"' "$f" | head -n 1 | cut -d '"' -f 4)"
      [ -n "$s" ] || continue
      if kill -0 "$p" 2>/dev/null; then printf 'R\t%s\t1\n' "$s"; else printf 'R\t%s\t0\n' "$s"; fi
    done
    ps -eo args= 2>/dev/null | grep -o -e '--resume[= ][0-9a-f-]\{36\}' | cut -c 10- | sort -u |
    while IFS= read -r s; do printf 'R\t%s\t1\n' "$s"; done
    for f in "$H"/.claude/review-queue/*.json; do
      [ -f "$f" ] || continue
      printf 'Q\t%s\t' "${f##*/}"; tr -d '\n\t' < "$f" | head -c 4096; printf '\n'
    done
    find "$H/.claude/review-queue/clear" -maxdepth 1 -type f -name '*.json' -mmin -45 2>/dev/null |
    while IFS= read -r f; do printf 'K\t'; tr -d '\n\t' < "$f" | head -c 1024; printf '\n'; done
    printf 'E\n'
    """#
}
