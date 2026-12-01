import Testing
@testable import Aikon
import Foundation

// Lines shaped like the real ones in ~/.claude/projects transcripts.
private let agentLaunched = #"{"type":"user","message":{"content":[{"type":"tool_result","content":[{"type":"text","text":"Async agent launched successfully. (This tool result is internal metadata.) agentId: aa64939ef2ae354de (internal ID)"}]}]}}"#
private let agentReported = #"{"type":"queue-operation","operation":"enqueue","content":"<agent-message from=\"aa64939ef2ae354de\"> [Subagent hand-back] done"}"#
private let shellLaunched = #"{"type":"user","message":{"content":[{"type":"tool_result","content":"Command running in background with ID: bsded77j6. Output is being written to: /tmp/x.output"}]}}"#
private let monitorStarted = #"{"type":"user","message":{"content":[{"type":"tool_result","content":[{"type":"text","text":"Monitor started (task b13g9s294, expires in 30m unless the source ends first)"}]}]}}"#
private func notice(_ id: String) -> String {
    #"{"type":"queue-operation","operation":"enqueue","content":"<task-notification>\n<task-id>"#
        + id + #"</task-id>\n<status>completed</status>"}"#
}

/// Real lines carry a timestamp; fixtures get one by position unless they set
/// their own.
private func stamped(_ line: String, _ index: Int) -> String {
    guard !line.contains(#""timestamp""#) else { return line }
    return #"{"timestamp":"2026-10-25T10:00:"# + String(format: "%02d", index) + #".000Z","# + line.dropFirst()
}

@MainActor private func open(after lines: [String]) -> Set<String> {
    var marks: [String: BackgroundWork.Marks] = [:]
    for (index, line) in lines.enumerated() { BackgroundWork.apply(line: stamped(line, index), to: &marks) }
    return BackgroundWork.open(marks)
}

@Test @MainActor func backgroundAgentIsOpenUntilItReports() {
    #expect(open(after: [agentLaunched]) == ["aa64939ef2ae354de"])
    #expect(open(after: [agentLaunched, agentReported]).isEmpty)
}

@Test @MainActor func backgroundAgentAlsoClosesOnATaskNotice() {
    #expect(open(after: [agentLaunched, notice("aa64939ef2ae354de")]).isEmpty)
}

/// A background command can be a build or a dev server running for hours
/// while Claude waits on the person; the transcript can't tell which.
@Test @MainActor func backgroundShellCommandIsNotCounted() {
    #expect(open(after: [shellLaunched]).isEmpty)
}

@Test @MainActor func monitorIsOpenUntilItsNotice() {
    #expect(open(after: [monitorStarted]) == ["b13g9s294"])
    #expect(open(after: [monitorStarted, notice("b13g9s294")]).isEmpty)
}

@Test @MainActor func oneFinishDoesNotCloseTheOthers() {
    #expect(open(after: [agentLaunched, monitorStarted, notice("b13g9s294")]) == ["aa64939ef2ae354de"])
}

/// An agent run in the foreground returns its id too, but by then it has
/// already finished — it must not count as open work.
@Test @MainActor func foregroundAgentIsNotOpenWork() {
    let handback = #"{"type":"user","message":{"content":[{"type":"tool_result","content":[{"type":"text","text":"This agent's report was delivered to you. agentId: ae41d53cce8cd78b7 (use SendMessage)"}]}]}}"#
    #expect(open(after: [handback]).isEmpty)
}

/// Claude's own text can quote a launch or a notice, as it does when it talks
/// about this very feature. Only tool results and notices count.
@Test @MainActor func claudeQuotingIdsChangesNothing() {
    let quote = #"{"type":"assistant","message":{"content":[{"type":"text","text":"Async agent launched agentId: aa64939ef2ae354de <task-id>x1</task-id>"}]}}"#
    #expect(open(after: [quote]).isEmpty)
    // A command that printed another transcript quotes a real launch line.
    let printed = #"{"type":"user","message":{"content":[{"type":"tool_result","content":"agentId | Async agent launched successfully. agentId: aa64939ef2ae354de"}]}}"#
    #expect(open(after: [printed]).isEmpty)
    // …and a printed notice must not close real work either.
    let printedNotice = #"{"type":"user","message":{"content":[{"type":"tool_result","content":"<task-id>b13g9s294</task-id>"}]}}"#
    #expect(open(after: [monitorStarted, printedNotice]) == ["b13g9s294"])
    #expect(open(after: [agentLaunched, #"{"type":"assistant","message":{"content":[{"type":"text","text":"<agent-message from=\"aa64939ef2ae354de\">"}]}}"#])
            == ["aa64939ef2ae354de"])
}

@Test @MainActor func fileIsReadOnlyForWholeLinesAndThenIncrementally() throws {
    let file = FileManager.default.temporaryDirectory
        .appending(path: "aikon-bg-\(UUID().uuidString).jsonl")
    defer { try? FileManager.default.removeItem(at: file) }

    try Data((stamped(monitorStarted, 0) + "\n").utf8).write(to: file)
    #expect(BackgroundWork.isOpen(in: file))

    // A notice still being written (no newline yet) must not be read half-way.
    let handle = try FileHandle(forWritingTo: file)
    try handle.seekToEnd()
    let line = stamped(notice("b13g9s294"), 1)
    let cut = line.index(line.startIndex, offsetBy: 40)
    try handle.write(contentsOf: Data(line[..<cut].utf8))
    #expect(BackgroundWork.isOpen(in: file))

    try handle.write(contentsOf: Data((line[cut...] + "\n").utf8))
    try handle.close()
    #expect(!BackgroundWork.isOpen(in: file))
}

/// Claude sends a finished agent a follow-up; the agent works again with no
/// new launch notice, and reports back once more when done.
@Test @MainActor func resumedAgentIsOpenAgainUntilItReportsAgain() {
    let resumed = #"{"type":"user","message":{"content":[{"type":"tool_result","content":[{"type":"text","text":"{\"success\":true,\"message\":\"Resuming agent aa64939\",\"resumedAgentId\":\"aa64939ef2ae354de\"}"}]}]}}"#
    #expect(open(after: [agentLaunched, agentReported, resumed]) == ["aa64939ef2ae354de"])
    #expect(open(after: [agentLaunched, agentReported, resumed, agentReported]).isEmpty)
}

/// The report the resume answered is written again after the resume: as an
/// attachment with its original time, as a queue removal, as a request copy
/// with no time. None of them may close the agent. 25.10 TG Context.
@Test @MainActor func copiesOfAnEarlierReportDoNotCloseAResumedAgent() {
    let resumed = #"{"timestamp":"2026-10-25T11:03:48.369Z","type":"user","message":{"content":[{"type":"tool_result","content":[{"type":"text","text":"{\"success\":true,\"message\":\"Resuming agent aa64939\",\"resumedAgentId\":\"aa64939ef2ae354de\"}"}]}]}}"#
    let reported = #"{"timestamp":"2026-10-25T11:03:37.303Z","type":"queue-operation","operation":"enqueue","content":"<agent-message from=\"aa64939ef2ae354de\"> done"}"#
    let attached = #"{"timestamp":"2026-10-25T11:03:37.382Z","type":"attachment","attachment":{"type":"queued_command","prompt":"<task-notification>\n<task-id>aa64939ef2ae354de</task-id>"}}"#
    let removed = #"{"timestamp":"2026-10-25T11:03:48.628Z","type":"queue-operation","operation":"remove","content":"<task-notification>\n<task-id>aa64939ef2ae354de</task-id>"}"#
    let requestCopy = #"{"type":"api-request-blob","message":{"content":[{"type":"text","text":"<task-id>aa64939ef2ae354de</task-id>"}]}}"#
    let lines = [#"{"timestamp":"2026-10-25T10:00:00.000Z","# + agentLaunched.dropFirst(), reported, resumed, attached, removed]
    var marks: [String: BackgroundWork.Marks] = [:]
    for line in lines + [requestCopy] { BackgroundWork.apply(line: line, to: &marks) }
    #expect(BackgroundWork.open(marks) == ["aa64939ef2ae354de"])
}

/// The shape Claude Code writes when an agent stops while its own background
/// work still runs: same task id, "completed", but an interim result.
private let agentWaitingOnItsOwnWork = #"{"type":"queue-operation","operation":"enqueue","content":"<task-notification>\n<task-id>aa64939ef2ae354de</task-id>\n<status>completed</status>\n<summary>Agent \"Week backfill\" is waiting on its own background work</summary>\n<note>This agent stopped with background work of its own still running.</note>"}"#

@Test @MainActor func agentWaitingOnItsOwnBackgroundWorkStaysOpen() {
    #expect(open(after: [agentLaunched, agentWaitingOnItsOwnWork]) == ["aa64939ef2ae354de"])
    #expect(open(after: [agentLaunched, agentWaitingOnItsOwnWork, agentReported]).isEmpty)
}
