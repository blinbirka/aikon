import Testing
import Foundation
@testable import Aikon

/// Answers instead of running ssh, and records how many ran at once.
final class FakeSSH: SSHRunning, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var calls: [(host: String, script: String)] = []
    private(set) var running = 0
    private(set) var peak = 0
    var delay: Duration = .zero
    var result: Result<String, Error> = .success("")

    private func begin(_ host: String, _ script: String) {
        lock.withLock { calls.append((host, script)); running += 1; peak = max(peak, running) }
    }
    private func end() -> Result<String, Error> {
        lock.withLock { running -= 1; return result }
    }

    func run(host: String, script: String, timeout: TimeInterval) async throws -> String {
        begin(host, script)
        try? await Task.sleep(for: delay)
        return try end().get()
    }
}

struct ServerClientTests {
    @Test func fetchReturnsTheDumpText() async {
        let fake = FakeSSH(); fake.result = .success("T\t1\n")
        let r = await ServerClient(runner: fake).fetchDump(host: "devbox")
        #expect(r == .success("T\t1\n"))
        #expect(fake.calls.count == 1)
        #expect(fake.calls[0].script == ServerDump.script)
    }

    @Test func aFailedSSHIsReportedNotThrown() async {
        let fake = FakeSSH(); fake.result = .failure(SSHRunError.timedOut)
        #expect(await ServerClient(runner: fake).fetchDump(host: "h") == .failure(.failed))
    }

    @Test func aBadHostNeverReachesSSH() async {
        let fake = FakeSSH()
        #expect(await ServerClient(runner: fake).fetchDump(host: "-oProxyCommand=x") == .failure(.invalidHost))
        #expect(fake.calls.isEmpty)
    }

    @Test func aPollWhileOneIsRunningGivesUpAtOnce() async {
        let fake = FakeSSH(); fake.delay = .milliseconds(500)
        let client = ServerClient(runner: fake)
        async let first = client.fetchDump(host: "h")
        // A fixed 50 ms wait failed under a loaded machine: the first poll had
        // not started yet, so the second one simply ran. Wait for the real start.
        for _ in 0..<200 where fake.running == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        let second = await client.fetchDump(host: "h")
        #expect(second == .failure(.busy))
        _ = await first
        #expect(fake.peak == 1)
    }

    @Test func deletesWaitTheirTurnAndNeverOverlap() async {
        let fake = FakeSSH(); fake.delay = .milliseconds(50)
        let client = ServerClient(runner: fake)
        async let a = client.deleteQueueEntry(host: "h", id: "one")
        async let b = client.deleteQueueEntry(host: "h", id: "two")
        async let c = client.deleteQueueEntry(host: "h", id: "three")
        let all = await [a, b, c]
        #expect(all == [true, true, true])
        #expect(fake.calls.count == 3)
        #expect(fake.peak == 1)
    }

    @Test func deleteSendsOnlyTheRmScriptAndRefusesBadIDs() async {
        let fake = FakeSSH()
        let client = ServerClient(runner: fake)
        #expect(await client.deleteQueueEntry(host: "h", id: "../etc") == false)
        #expect(await client.deleteQueueEntry(host: "h", id: "a;b") == false)
        #expect(fake.calls.isEmpty)
        #expect(await client.deleteQueueEntry(host: "h", id: "ok-1"))
        #expect(fake.calls[0].script == "rm -f -- ~/.claude/review-queue/ok-1.json\n")
    }

    @Test func deleteFailureReturnsFalse() async {
        let fake = FakeSSH(); fake.result = .failure(SSHRunError.exitStatus(255))
        #expect(await ServerClient(runner: fake).deleteQueueEntry(host: "h", id: "x") == false)
    }
}
