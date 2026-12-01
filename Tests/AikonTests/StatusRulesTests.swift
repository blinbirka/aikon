import Testing
@testable import Aikon
import Foundation

private let t0 = Date(timeIntervalSince1970: 1_788_400_000)

@Test func markerFresherThanTheRecordCounts() {
    // Claude asked for permission and went quiet: the transcript and the marker are the same age.
    let v = StatusRules.decide(.init(touched: t0,
                                     marker: StateFile(uuid: "a", status: .needsPermission, at: t0),
                                     quiet: nil, working: nil))
    #expect(v?.status == .needsPermission)
    #expect(v?.since == t0)
}

@Test func markerOlderThanTheRecordDoesNotCount() {
    // State files are never deleted: a ⚠️ marker sat there for 7 hours while
    // the transcript had a write ten minutes ago.
    let v = StatusRules.decide(.init(touched: t0,
                                     marker: StateFile(uuid: "a", status: .needsPermission,
                                                       at: t0.addingTimeInterval(-7 * 3600)),
                                     quiet: nil, working: true))
    #expect(v?.status == .working)
}

@Test func watchdogOlderThanTheLastRecordIsIgnored() {
    // real case: .quiet at 6.7 hours while the transcript was at 5.3 — the panel
    // would have shown "finished 6 h" instead of "5 h".
    let v = StatusRules.decide(.init(touched: t0,
                                     marker: nil,
                                     quiet: t0.addingTimeInterval(-5000),
                                     working: false))
    #expect(v?.status == .finished)
    #expect(v?.since == t0)
}

@Test func freshWatchdogGivesTheMomentItFinished() {
    let quiet = t0.addingTimeInterval(3)
    let v = StatusRules.decide(.init(touched: t0, marker: nil, quiet: quiet, working: false))
    #expect(v?.since == quiet)
}

@Test func transcriptWithNoClaudeRecordsIsNotASession() {
    // Window opened, a prompt was typed, no reply ever came. Such sessions used
    // to show "working" for nine hours straight — a 16 KB transcript, not one
    // assistant record in it.
    #expect(StatusRules.decide(.init(touched: t0, marker: nil, quiet: nil, working: nil)) == nil)
}

@Test func toolCallCountsAsWork() {
    let v = StatusRules.decide(.init(touched: t0, marker: nil, quiet: nil, working: true))
    #expect(v?.status == .working)
    #expect(v?.since == t0)
}

/// Claude finished its turn and the Stop hook wrote 🏁, but a background agent
/// it launched is still running: the session is busy, not done.
@Test func finishMarkerWithOpenBackgroundWorkIsWorking() {
    let v = StatusRules.decide(.init(touched: t0,
                                     marker: StateFile(uuid: "a", status: .finished, at: t0),
                                     quiet: t0, working: false, backgroundWork: true))
    #expect(v?.status == .working)
}

@Test func endOfTurnWithOpenBackgroundWorkIsWorking() {
    let v = StatusRules.decide(.init(touched: t0, marker: nil, quiet: nil,
                                     working: false, backgroundWork: true))
    #expect(v?.status == .working)
}

/// A question or a permission prompt needs her even while agents run on.
@Test func permissionPromptStillWinsOverBackgroundWork() {
    let v = StatusRules.decide(.init(touched: t0,
                                     marker: StateFile(uuid: "a", status: .needsPermission, at: t0),
                                     quiet: nil, working: true, backgroundWork: true))
    #expect(v?.status == .needsPermission)
}

@Test func noBackgroundWorkKeepsFinished() {
    let v = StatusRules.decide(.init(touched: t0,
                                     marker: StateFile(uuid: "a", status: .finished, at: t0),
                                     quiet: t0, working: false))
    #expect(v?.status == .finished)
}

/// A Stop hook sent Claude back to work: 🏁 is already written, the hook's
/// feedback is the last transcript entry, and Claude is thinking.
@Test func finishMarkerLosesWhenTheTranscriptSaysWorking() {
    let v = StatusRules.decide(.init(touched: t0,
                                     marker: StateFile(uuid: "a", status: .finished, at: t0),
                                     quiet: t0, working: true))
    #expect(v?.status == .working)
}

/// ⚠️ and ❓ are written while a tool call is pending, so the transcript says
/// "working" then too; they must not lose.
@Test func questionMarkerWinsEvenWhenTheTranscriptSaysWorking() {
    let v = StatusRules.decide(.init(touched: t0,
                                     marker: StateFile(uuid: "a", status: .needsAnswer, at: t0),
                                     quiet: nil, working: true))
    #expect(v?.status == .needsAnswer)
}

/// idle_prompt arrives a minute after the turn ended and lands as ❓; with
/// an agent still running the session is working, not asking.
@Test func idleReminderAfterTheTurnEndIsNotAQuestion() {
    let end = t0, reminder = t0.addingTimeInterval(76)
    let busy = StatusRules.decide(.init(touched: end,
                                        marker: StateFile(uuid: "a", status: .needsAnswer, at: reminder),
                                        quiet: end, working: false, backgroundWork: true))
    #expect(busy?.status == .working)
    let idle = StatusRules.decide(.init(touched: end,
                                        marker: StateFile(uuid: "a", status: .needsAnswer, at: reminder),
                                        quiet: end, working: false))
    #expect(idle?.status == .finished)
    #expect(idle?.since == end)
}

/// A question asked mid-turn, after an earlier turn ended, still needs her.
@Test func aQuestionInALaterTurnStillNeedsHer() {
    let v = StatusRules.decide(.init(touched: t0.addingTimeInterval(300),
                                     marker: StateFile(uuid: "a", status: .needsAnswer, at: t0.addingTimeInterval(305)),
                                     quiet: t0, working: true))
    #expect(v?.status == .needsAnswer)
}
