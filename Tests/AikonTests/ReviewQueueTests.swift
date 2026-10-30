import Testing
import Foundation
@testable import Aikon

private func entry(_ cwd: String, _ priority: ReviewEntry.Priority, rank: Int,
                   added: Double, title: String = "t", sid: String? = nil) -> ReviewEntry {
    ReviewEntry(cwd: cwd, project: URL(fileURLWithPath: cwd).lastPathComponent,
                title: title, priority: priority, rank: rank, added: added,
                sessionID: sid, sessionTitle: sid.map { "tab-\($0)" } ?? "")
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
    #expect(result.groups.count == 1)
    #expect(result.groups[0].path == real.path)   // the live folder spelling
    #expect(result.rest.isEmpty)                  // not listed twice
}

@Test func groupsByFolderOrderedByMostUrgentSession() {
    let entries = [
        entry("/p/blocking", .blocking, rank: 2, added: 1, sid: "b1"),
        entry("/p/mixed", .quick, rank: 3, added: 1, sid: "m-quick"),
        entry("/p/mixed", .people, rank: 1, added: 90, sid: "m-people"),
        entry("/p/mixed", .quick, rank: 3, added: 0, sid: "m-quick-old"),
    ]
    let result = ReviewQueue.merge(sessions: [], entries: entries)
    // The folder with a people session beats the blocking one, even though
    // its other sessions are quick.
    #expect(result.groups.map(\.path) == ["/p/mixed", "/p/blocking"])
    #expect(result.groups[0].priority == .people)
    #expect(result.groups[0].entries.compactMap(\.sessionID) == ["m-people", "m-quick-old", "m-quick"])
}

@Test func equalRankOlderComesFirstAcrossFolders() {
    let result = ReviewQueue.merge(sessions: [], entries: [
        entry("/p/new", .blocking, rank: 2, added: 50),
        entry("/p/old", .blocking, rank: 2, added: 10),
    ])
    #expect(result.groups.map(\.path) == ["/p/old", "/p/new"])
}

@Test func queuedFoldersLeaveRestOtherOrderUntouched() {
    let sessions = [session("/p/plain-new", since: 900), session("/p/queued", since: 1),
                    session("/p/plain-old", since: 100)]
    let result = ReviewQueue.merge(sessions: sessions,
                                   entries: [entry("/p/queued", .quick, rank: 3, added: 1)])
    #expect(result.rest.map(\.path) == ["/p/plain-new", "/p/plain-old"])
}

@Test func folderWithoutLiveSessionStillGetsGroup() {
    let result = ReviewQueue.merge(sessions: [session("/p/live")],
                                   entries: [entry("/p/gone", .people, rank: 1, added: 5, title: "check")])
    #expect(result.rest.map(\.path) == ["/p/live"])
    #expect(result.groups.count == 1)
    #expect(result.groups[0].path == "/p/gone")
    #expect(result.groups[0].project.name == "gone")
    #expect(result.groups[0].entries[0].title == "check")
}

@Test func decodesSessionFieldsAndOldEntryWithoutSessionID() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try Data("""
    {"session_id":"0a1b-22","session_title":"Fix menu","cwd":"/p/a","title":"x","rank":1,"added":1}
    """.utf8).write(to: dir.appendingPathComponent("0a1b-22.json"))
    try Data("{\"cwd\":\"/p/old\",\"title\":\"y\",\"rank\":2,\"added\":2}".utf8)
        .write(to: dir.appendingPathComponent("cwd-deadbeef.json"))
    let entries = ReviewQueue.read(from: dir)
    let new = try #require(entries.first { $0.cwd == "/p/a" })
    #expect(new.sessionID == "0a1b-22")
    #expect(new.sessionTitle == "Fix menu")
    let old = try #require(entries.first { $0.cwd == "/p/old" })
    #expect(old.sessionID == nil)
    #expect(old.sessionTitle == "")
}

@Test func unknownPriorityFallsBackToRank() throws {
    let json = Data("{\"cwd\":\"/x\",\"priority\":\"urgent\",\"rank\":1,\"added\":1}".utf8)
    let e = try JSONDecoder().decode(ReviewEntry.self, from: json)
    #expect(e.priority == .people)
}

@Test func readRecordsFileAndRemoveDeletesOnlyThatFile() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    for n in ["a", "b"] {
        try Data("{\"cwd\":\"/p/\(n)\",\"title\":\"t\",\"rank\":2,\"added\":1}".utf8)
            .write(to: dir.appendingPathComponent("\(n).json"))
    }
    let entries = ReviewQueue.read(from: dir)
    let a = try #require(entries.first { $0.cwd == "/p/a" })
    #expect(ReviewQueue.remove(a))
    #expect(ReviewQueue.read(from: dir).map(\.cwd) == ["/p/b"])
    #expect(!ReviewQueue.remove(a))
}

@Test func removingOneSessionLeavesTheOtherInSameFolder() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    for id in ["s1", "s2"] {
        try Data("{\"session_id\":\"\(id)\",\"cwd\":\"/p/a\",\"title\":\"t\",\"rank\":2,\"added\":1}".utf8)
            .write(to: dir.appendingPathComponent("\(id).json"))
    }
    let s1 = try #require(ReviewQueue.read(from: dir).first { $0.sessionID == "s1" })
    #expect(ReviewQueue.remove(s1))
    #expect(ReviewQueue.read(from: dir).compactMap(\.sessionID) == ["s2"])
}

@Test func sessionsSubfolderIsNotRead() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let sessions = dir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
    try Data("{\"cwd\":\"/p/a\",\"title\":\"t\",\"rank\":1,\"added\":1}".utf8)
        .write(to: sessions.appendingPathComponent("x.json"))
    // A directory that merely looks like an entry file.
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("odd.json"),
                                            withIntermediateDirectories: true)
    #expect(ReviewQueue.read(from: dir).isEmpty)
}

@Test func sessionURLKeepsDashesAndPercentEncodesTheRest() {
    #expect(Opener.sessionURL(id: "d178f8e0-cddb-49a2-aebf-a073133e699e")?.absoluteString
            == "vscode://anthropic.claude-code/open?session=d178f8e0-cddb-49a2-aebf-a073133e699e")
    #expect(Opener.sessionURL(id: "a b&c=d/é")?.absoluteString
            == "vscode://anthropic.claude-code/open?session=a%20b%26c%3Dd%2F%C3%A9")
    #expect(Opener.sessionURL(id: "") == nil)
}

@Test func clearSubfolderIsNotQueueEntries() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let clear = dir.appendingPathComponent("clear")
    try FileManager.default.createDirectory(at: clear, withIntermediateDirectories: true)
    try Data("{\"cwd\":\"/p/a\",\"at\":100}".utf8).write(to: clear.appendingPathComponent("a.json"))
    #expect(ReviewQueue.read(from: dir).isEmpty)
    #expect(ReviewQueue.readClear(from: clear).count == 1)
}

@Test func nothingForYouMatchesMarkerBySinceAndFolder() {
    let s = session("/p/a", since: 1000)
    let key = ProjectMatching.normalize("/p/a")
    #expect(ReviewQueue.isNothingForYou(s, markers: [key: 1000]))
    #expect(ReviewQueue.isNothingForYou(s, markers: [key: 995]))      // inside the 10 s slack
    #expect(!ReviewQueue.isNothingForYou(s, markers: [key: 900]))     // from an earlier finish
    #expect(!ReviewQueue.isNothingForYou(s, markers: [ProjectMatching.normalize("/p/b"): 2000]))
}

@Test func tiesOnRankAndAddedOrderByPathNotByDictionary() {
    let paths = (0..<12).map { "/p/f\($0)" }
    let result = ReviewQueue.merge(sessions: [], entries: paths.reversed().map {
        entry($0, .quick, rank: 3, added: 5)
    })
    #expect(result.groups.map(\.path) == paths.sorted())
}

@Test func tiesInsideAFolderOrderByEntryKey() {
    let result = ReviewQueue.merge(sessions: [], entries: [
        entry("/p/a", .quick, rank: 3, added: 1, sid: "b"),
        entry("/p/a", .quick, rank: 3, added: 1, sid: "a"),
    ])
    #expect(result.groups[0].entries.compactMap(\.sessionID) == ["a", "b"])
}

@Test func missingRankDefaultsToNine() throws {
    let e = try JSONDecoder().decode(ReviewEntry.self, from: Data(#"{"cwd":"/x"}"#.utf8))
    #expect(e.rank == 9)
}

@Test func groupCarriesTheMostUrgentLiveStatus() {
    let d = Date(timeIntervalSince1970: 0)
    let waiting = Session(id: "w", path: "/p/q", status: .needsPermission, since: d, touched: d)
    let done = Session(id: "d", path: "/p/q", status: .finished, since: d, touched: d)
    let result = ReviewQueue.merge(sessions: [done, waiting],
                                   entries: [entry("/p/q", .quick, rank: 3, added: 1)])
    #expect(result.groups[0].liveStatus == .needsPermission)
    #expect(result.rest.isEmpty)
    #expect(ReviewQueue.merge(sessions: [], entries: [entry("/p/q", .quick, rank: 3, added: 1)])
        .groups[0].liveStatus == nil)
}
