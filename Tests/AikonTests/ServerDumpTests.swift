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

    @Test func aServerSessionCarriesItsTabNameHerRenameFirst() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let lines = transcriptLines(id: "s1", cwd: "/home/demo/Projects/alpha",
                                    mtime: now.timeIntervalSince1970 - 60, last: serverWorking)
        let made = "N\t" + #"{"type":"ai-title","aiTitle":"Fix the login","sessionId":"s1"}"#
        let renamed = "N\t" + #"{"type":"custom-title","customTitle":"Login bug","sessionId":"s1"}"#
        let bare = try #require(ServerDump.parse(makeDump(now: now.timeIntervalSince1970, extra: lines + [made]),
                                                 host: "h", now: now))
        #expect(bare.transcripts[0].title == "Fix the login")
        // The title lines must not count as the transcript's last entry.
        #expect(bare.transcripts[0].working == true)
        let snap = try #require(ServerDump.parse(makeDump(now: now.timeIntervalSince1970, extra: lines + [made, renamed]),
                                                 host: "h", now: now))
        #expect(snap.transcripts[0].title == "Login bug")
        let sessions = snap.sessions(places: [], project: { _ in nil })
        #expect(sessions.map(\.title) == ["Login bug"])
    }

    @Test func aBotsServerRunIsMarkedAsStartedByAProgram() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let bot = transcriptLines(id: "b1", cwd: "/home/demo/Projects/alpha/tmp/tag-runs/1",
                                  mtime: now.timeIntervalSince1970 - 60, last: serverWorking)
            + ["P\t" + #"{"entrypoint":"sdk-cli"}"#]
        let hers = transcriptLines(id: "s1", cwd: "/home/demo/Projects/alpha",
                                   mtime: now.timeIntervalSince1970 - 60, last: serverWorking)
            + ["P\t" + #"{"entrypoint":"claude-vscode"}"#]
        let snap = try #require(ServerDump.parse(makeDump(now: now.timeIntervalSince1970, extra: bot + hers),
                                                 host: "h", now: now))
        #expect(snap.transcripts.filter(\.byProgram).map(\.id) == ["b1"])
    }

    @Test func readsWindowColoursAndVaultFolders() throws {
        let text = makeDump(now: 1000, projects: ["Projects/alpha", "Obsidian/Birka"],
                            extra: ["V\tObsidian/Birka\t\"peacock.color\": \"#111111\" \"titleBar.activeBackground\": \"#442647\" "])
        let snap = try #require(ServerDump.parse(text, host: "h", now: Date(timeIntervalSince1970: 1000)))
        #expect(snap.projectNames == ["Projects/alpha", "Obsidian/Birka"])
        #expect(snap.colors == ["Obsidian/Birka": 0x442647])
    }

    @Test func aVaultSessionOnTheServerCounts() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let vault = transcriptLines(id: "v1", cwd: "/home/demo/Obsidian/Birka", mtime: now.timeIntervalSince1970 - 60,
                                    last: serverWorking)
        let snap = try #require(ServerDump.parse(makeDump(now: now.timeIntervalSince1970, extra: vault),
                                                 host: "h", now: now))
        #expect(snap.sessions(places: [], project: { _ in nil }).map(\.id) == ["v1"])
    }

    @Test func aSessionInTheServersHomeFolderShowsAsTheHomeFolder() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let home = transcriptLines(id: "h1", cwd: "/home/demo", mtime: now.timeIntervalSince1970 - 60, last: serverWorking)
        let elsewhere = transcriptLines(id: "o1", cwd: "/home/demo/Obsidian", mtime: now.timeIntervalSince1970 - 60,
                                        last: serverWorking)
        let snap = try #require(ServerDump.parse(makeDump(now: now.timeIntervalSince1970, extra: home + elsewhere),
                                                 host: "h", now: now))
        let sessions = snap.sessions(places: [], project: { _ in nil })
        #expect(sessions.map(\.id) == ["h1"])
        #expect(sessions.first?.project?.name == L.string("server.homeFolder"))
        #expect(sessions.first?.serverPath == "/home/demo")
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

/// She closed a server tab and its session still showed "done": with session
/// records on the server, only sessions a running process holds stay.
@Test func aServerSessionWithNoRunningProcessIsClosed() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let t = now.timeIntervalSince1970 - 60
    let text = makeDump(now: t + 60, extra:
        transcriptLines(id: "open", cwd: "/home/demo/Projects/alpha", mtime: t, last: serverDone)
        + transcriptLines(id: "closed", cwd: "/home/demo/Projects/alpha", mtime: t, last: serverDone)
        + ["R\topen\t1", "R\tclosed\t0"])
    let snap = try #require(ServerDump.parse(text, host: "devbox", now: now))
    let ids = snap.sessions(places: [], project: { _ in nil }).map(\.id)
    #expect(ids == ["open"])

    // A server with no records keeps the old rule.
    let old = try #require(ServerDump.parse(makeDump(now: t + 60, extra:
        transcriptLines(id: "closed", cwd: "/home/demo/Projects/alpha", mtime: t, last: serverDone)),
        host: "devbox", now: now))
    #expect(old.sessions(places: [], project: { _ in nil }).map(\.id) == ["closed"])
}

/// 03.12: two Telegram-started sessions on the server, silent since the day
/// before, got bookkeeping lines appended at 14:47 and showed up on the board
/// as fresh for half an hour. A session's time is its last stamped entry.
@Test func bookkeepingDoesNotMakeAServerSessionFresh() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let dayAgo = Date(timeIntervalSince1970: now.timeIntervalSince1970 - 86_400)
    let stamp = ISO8601DateFormatter().string(from: dayAgo)
    let text = makeDump(now: now.timeIntervalSince1970, extra:
        transcriptLines(id: "idle", cwd: "/home/demo/Projects/alpha",
                        mtime: now.timeIntervalSince1970 - 60, last: serverDone)
        + ["A\t{\"timestamp\":\"\(stamp)\"}"])
    let snap = try #require(ServerDump.parse(text, host: "devbox", now: now))
    #expect(snap.transcripts[0].touched == dayAgo)

    // No stamp sent (an older dump): the file date stands.
    let plain = try #require(ServerDump.parse(makeDump(now: now.timeIntervalSince1970, extra:
        transcriptLines(id: "idle", cwd: "/home/demo/Projects/alpha",
                        mtime: now.timeIntervalSince1970 - 60, last: serverDone)), host: "devbox", now: now))
    #expect(plain.transcripts[0].touched == now.addingTimeInterval(-60))
}
