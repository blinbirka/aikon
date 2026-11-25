import Testing
@testable import Aikon
import Foundation

/// Builds a dump the way the server script prints it.
func makeDump(now: Double, home: String = "/home/demo", projects: [String] = ["alpha", "beta"],
              extra: [String] = [], ended: Bool = true) -> String {
    var lines = ["T\t\(Int(now))", "H\t\(home)"]
    lines += projects.map { "D\t\($0)" }
    lines += extra
    if ended { lines.append("E") }
    return lines.joined(separator: "\n") + "\n"
}

func transcriptLines(id: String, cwd: String, mtime: Double, last: String) -> [String] {
    ["F\t\(Int(mtime))\t/home/demo/.claude/projects/x/\(id).jsonl",
     "C\t{\"cwd\":\"\(cwd)\"}",
     "L\t\(last)"]
}

let serverWorking = #"{"type":"assistant","message":{"stop_reason":"tool_use"}}"#
let serverDone = #"{"type":"assistant","message":{"stop_reason":"end_turn"}}"#

struct ServerDumpTests {
    @Test func parsesProjectsTranscriptsAndHome() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let text = makeDump(now: now.timeIntervalSince1970,
                            extra: transcriptLines(id: "s1", cwd: "/home/demo/Projects/alpha",
                                                   mtime: now.timeIntervalSince1970 - 60, last: serverWorking))
        let snap = try #require(ServerDump.parse(text, host: "devbox", now: now))
        #expect(snap.home == "/home/demo")
        #expect(snap.projectNames == ["alpha", "beta"])
        #expect(snap.transcripts.count == 1)
        #expect(snap.transcripts[0].cwd == "/home/demo/Projects/alpha")
        #expect(snap.transcripts[0].working == true)
    }

    @Test func aDumpWithoutTheEndLineIsRejected() {
        let now = Date()
        #expect(ServerDump.parse(makeDump(now: now.timeIntervalSince1970, ended: false), host: "h", now: now) == nil)
    }

    @Test func aDumpWithoutTimeOrHomeIsRejected() {
        #expect(ServerDump.parse("E\n", host: "h", now: Date()) == nil)
        #expect(ServerDump.parse("", host: "h", now: Date()) == nil)
    }

    @Test func serverClockIsShiftedOntoTheMacClock() throws {
        // The server is 100 s behind the Mac: its "1000" is the Mac's 1100.
        let now = Date(timeIntervalSince1970: 1100)
        let text = makeDump(now: 1000, extra: transcriptLines(id: "s1", cwd: "/home/demo/Projects/alpha",
                                                              mtime: 940, last: serverDone) + ["K\t{\"cwd\":\"/home/demo/Projects/alpha\",\"at\":990}"])
        let snap = try #require(ServerDump.parse(text, host: "h", now: now))
        #expect(snap.transcripts[0].touched.timeIntervalSince1970 == 1040)
        #expect(snap.clear["/home/demo/Projects/alpha"]?.timeIntervalSince1970 == 1090)
    }

    @Test func queueEntriesGetServerPlaceAndValidatedID() throws {
        let now = Date(timeIntervalSince1970: 1000)
        let entry = #"{"cwd":"/Users/x/Projects/alpha","project":"alpha","title":"look","priority":"people","rank":1,"added":900,"session_id":"abc"}"#
        let text = makeDump(now: 1000, extra: ["Q\tabc-1.json\t\(entry)", "Q\tbad name;rm.json\t\(entry)"])
        let snap = try #require(ServerDump.parse(text, host: "h", now: now))
        #expect(snap.queue.count == 2)
        #expect(snap.queue.allSatisfy { $0.place == .server })
        #expect(snap.queue[0].remoteID == "abc-1")
        #expect(snap.queue[1].remoteID == nil)   // readable, but never deletable
    }

    @Test func entryTimesAreShiftedToo() throws {
        let entry = #"{"cwd":"/c","project":"p","title":"t","priority":"quick","rank":3,"added":500}"#
        let snap = try #require(ServerDump.parse(makeDump(now: 1000, extra: ["Q\ta.json\t\(entry)"]),
                                                 host: "h", now: Date(timeIntervalSince1970: 1100)))
        #expect(snap.queue[0].added == 600)
    }

    @Test func stateFilesAndQuietMarkersAreRead() throws {
        let now = Date(timeIntervalSince1970: 1000)
        let id = "83880ea9-8047-4039-bc54-2ca0e441f15a"
        let text = makeDump(now: 1000, extra: ["S\t990\t990\t\(id).🏁", "S\t995\t995\t\(id).quiet"])
        let snap = try #require(ServerDump.parse(text, host: "h", now: now))
        #expect(snap.states[id] != nil)
        #expect(snap.quiets[id] != nil)
    }

    @Test func junkLinesAreIgnored() throws {
        let text = makeDump(now: 1000, extra: ["", "garbage", "Z\tx", "L\torphan line before any F"])
        #expect(ServerDump.parse(text, host: "h", now: Date(timeIntervalSince1970: 1000)) != nil)
    }

    @Test func theScriptOnlyReadsAndNeverTouchesSessionsFolder() {
        let s = ServerDump.script
        #expect(!s.contains("rm "))
        #expect(!s.contains("review-queue/sessions"))
    }
}
