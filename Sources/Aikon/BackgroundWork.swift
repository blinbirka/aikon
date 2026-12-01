import Foundation

/// Work a session started in the background and has not heard back about:
/// async subagents and Monitor watches.
///
/// Claude ends its turn right after launching such work — `end_turn`, the
/// Stop hook, 🏁 — while the work itself runs on for minutes, and the panel
/// used to say "done" the whole time. Every launch leaves a tool result with
/// an id and every finish leaves a notice with the same id, so the difference
/// is exact: in a week of real sessions all 570 agent and Monitor launches
/// got their finish notice.
///
/// Background shell commands are deliberately left out. A transcript cannot
/// tell a background build from a dev server started for a preview, and
/// servers ran for up to 20 hours while Claude was waiting on the person —
/// counting them would turn a short wrong "done" into a long wrong "working".
@MainActor
enum BackgroundWork {
    private static let agentLaunch = #/agentId: ([0-9a-f]+)/#
    private static let monitorLaunch = #/Monitor started \(task ([0-9a-z]+)/#
    private static let agentResumed = #/"resumedAgentId":"([0-9a-f]+)"/#
    private static let taskNotice = #/<task-id>([0-9a-z]+)</task-id>/#
    // The notice sits inside a JSON string, so its quote arrives escaped.
    private static let agentReport = #/agent-message from=\\?"([0-9a-f]+)/#

    private static let interimNotice = "is waiting on its own background work"

    /// Cheap substrings that let most lines skip JSON parsing entirely.
    private static let hints = ["Async agent launched", "Monitor started", "Resuming agent",
                                "<task-id>", "agent-message from="]

    /// When an id last started and last finished. Transcript stamps are ISO
    /// 8601 in UTC, so they compare correctly as strings.
    struct Marks { var started = ""; var finished = "" }

    /// Applies one transcript line to the marks of each id.
    ///
    /// A report lands in the transcript several times — queued, attached,
    /// taken off the queue, sent to the model — and the later copies can be
    /// written after SendMessage has already woken the agent again. Read in
    /// file order they closed the resumed agent, and on 25.10 TG Context got
    /// 🏁 mid-work. So events count by their own time, not by file position,
    /// and of the queue records only the enqueue counts.
    static func apply(line: String, to marks: inout [String: Marks]) {
        guard hints.contains(where: line.contains),
              let raw = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let stamp = object["timestamp"] as? String   // request copies carry none
        else { return }
        // Claude's own words can quote a launch or a notice; they prove nothing.
        guard object["type"] as? String != "assistant" else { return }
        if object["type"] as? String == "queue-operation",
           object["operation"] as? String != "enqueue" { return }

        func start(_ id: Substring) { marks[String(id), default: Marks()].started = max(marks[String(id)]?.started ?? "", stamp) }
        func finish(_ id: Substring) { marks[String(id), default: Marks()].finished = max(marks[String(id)]?.finished ?? "", stamp) }

        if object["type"] as? String == "user",
           let message = object["message"] as? [String: Any],
           let blocks = message["content"] as? [[String: Any]] {
            // A launch only counts when the tool result IS the launch notice.
            // Any other tool output can quote one — a command that printed
            // another session's transcript did exactly that.
            for block in blocks where block["type"] as? String == "tool_result" {
                let text = resultText(block["content"])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                // A foreground agent returns its id too, but has already
                // finished by the time its result arrives.
                if text.hasPrefix("Async agent launched") {
                    for match in text.matches(of: agentLaunch) { start(match.1) }
                }
                if text.hasPrefix("Monitor started") {
                    for match in text.matches(of: monitorLaunch) { start(match.1) }
                }
                // SendMessage wakes an agent that has already reported back; it
                // works again without a new launch notice. Three "done"
                // notifications in one afternoon came from exactly this.
                if text.hasPrefix("{"), text.contains("Resuming agent") {
                    for match in text.matches(of: agentResumed) { start(match.1) }
                }
            }
            return   // finish notices never arrive inside tool results or prompts
        }

        // An agent can end its own turn while its own background work runs
        // on; the notice says so and promises the same id will report again.
        // Counted as a finish, it showed "done" for four minutes on 01.12
        // while the agent was still busy.
        guard !line.contains(interimNotice) else { return }
        for match in line.matches(of: taskNotice) { finish(match.1) }
        for match in line.matches(of: agentReport) { finish(match.1) }
    }

    /// Ids started no earlier than their last finish. A tie counts as open,
    /// as a resume and the report it answers can share a stamp.
    static func open(_ marks: [String: Marks]) -> Set<String> {
        Set(marks.filter { !$0.value.started.isEmpty && $0.value.started >= $0.value.finished }.keys)
    }

    private static func resultText(_ content: Any?) -> String {
        if let text = content as? String { return text }
        let parts = (content as? [[String: Any]]) ?? []
        return parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    /// A launch can sit megabytes before the end of the transcript, so the
    /// whole file has to be read once; after that only what was appended.
    private struct Progress { var offset: UInt64 = 0; var marks: [String: Marks] = [:] }
    private static var progress: [String: Progress] = [:]

    static func isOpen(in file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }

        let size = (try? handle.seekToEnd()) ?? 0
        var state = progress[file.path] ?? Progress()
        if size < state.offset { state = Progress() }   // the file was rewritten

        if size > state.offset {
            try? handle.seek(toOffset: state.offset)
            let data = (try? handle.readToEnd()) ?? Data()
            // Only whole lines: the last one may still be half-written and
            // would fail to parse, losing a launch or a finish for good.
            if let end = data.lastIndex(of: 0x0A) {
                let whole = data[data.startIndex...end]
                for line in TranscriptIndex.text(Data(whole)).split(separator: "\n") {
                    apply(line: String(line), to: &state.marks)
                }
                state.offset += UInt64(whole.count)
            }
        }
        progress[file.path] = state
        return !open(state.marks).isEmpty
    }
}
