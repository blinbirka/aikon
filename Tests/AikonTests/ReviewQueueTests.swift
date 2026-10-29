import Testing
import Foundation
@testable import Aikon

private func entry(_ cwd: String, _ priority: ReviewEntry.Priority, rank: Int,
                   added: Double, title: String = "t") -> ReviewEntry {
    ReviewEntry(cwd: cwd, project: URL(fileURLWithPath: cwd).lastPathComponent,
                title: title, priority: priority, rank: rank, added: added)
}

private func session(_ path: String, since: Double = 0) -> Session {
    let d = Date(timeIntervalSince1970: since)
    return Session(id: path, path: path, status: .finished, since: d, touched: d)
}

private func tempDir() -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("aikon-queue-\(UUID())")
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

@Test func decodesGoodFilesAndSkipsBrokenOnes() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try Data("""
    {"cwd":"/a/foo","project":"foo","title":"look","priority":"blocking","rank":2,"link":"","added":1761730000}
    """.utf8).write(to: dir.appendingPathComponent("foo.json"))
    try Data("{ not json".utf8).write(to: dir.appendingPathComponent("broken.json"))
    try Data("{\"title\":\"no cwd\"}".utf8).write(to: dir.appendingPathComponent("nocwd.json"))
    try Data("ignored".utf8).write(to: dir.appendingPathComponent("note.txt"))

    let entries = ReviewQueue.read(from: dir)
    #expect(entries.count == 1)
    #expect(entries[0].priority == .blocking)
    #expect(entries[0].title == "look")
    #expect(entries[0].added == 1761730000)
}

@Test func missingFolderReadsAsEmpty() {
    #expect(ReviewQueue.read(from: URL(fileURLWithPath: "/nonexistent-\(UUID())")).isEmpty)
}

@Test func matchesSessionByNormalizedPath() throws {
    let real = tempDir()
    defer { try? FileManager.default.removeItem(at: real) }
    let link = FileManager.default.temporaryDirectory.appendingPathComponent("aikon-link-\(UUID())")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
    defer { try? FileManager.default.removeItem(at: link) }

    let result = ReviewQueue.merge(sessions: [session(real.path)],
                                   entries: [entry(link.path, .quick, rank: 3, added: 1)])
    #expect(result.queued.count == 1)
    #expect(result.queued[0].id == real.path)   // the live session, not an orphan
    #expect(result.queued[0].review?.priority == .quick)
    #expect(result.rest.isEmpty)
}

@Test func ordersByRankThenOlderFirstAndQueuedBeforeRest() {
    let sessions = [session("/p/plain-new", since: 900), session("/p/quick", since: 1),
                    session("/p/block-old", since: 2), session("/p/people", since: 3),
                    session("/p/block-new", since: 4), session("/p/plain-old", since: 100)]
    let entries = [entry("/p/quick", .quick, rank: 3, added: 1),
                   entry("/p/block-new", .blocking, rank: 2, added: 50),
                   entry("/p/block-old", .blocking, rank: 2, added: 10),
                   entry("/p/people", .people, rank: 1, added: 99)]
    let result = ReviewQueue.merge(sessions: sessions, entries: entries)
    #expect(result.queued.map(\.path) == ["/p/people", "/p/block-old", "/p/block-new", "/p/quick"])
    // Rows without an entry keep the order they came in.
    #expect(result.rest.map(\.path) == ["/p/plain-new", "/p/plain-old"])
}

@Test func entryWithoutSessionStillShowsAsRow() {
    let result = ReviewQueue.merge(sessions: [session("/p/live")],
                                   entries: [entry("/p/gone", .people, rank: 1, added: 5, title: "check")])
    #expect(result.rest.map(\.path) == ["/p/live"])
    #expect(result.queued.count == 1)
    #expect(result.queued[0].isOrphan)
    #expect(result.queued[0].path == "/p/gone")
    #expect(result.queued[0].project?.name == "gone")
    #expect(result.queued[0].review?.title == "check")
}

@Test func unknownPriorityFallsBackToRank() throws {
    let json = Data("{\"cwd\":\"/x\",\"priority\":\"urgent\",\"rank\":1,\"added\":1}".utf8)
    let e = try JSONDecoder().decode(ReviewEntry.self, from: json)
    #expect(e.priority == .people)
}
