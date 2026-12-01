import Testing
@testable import Aikon
import Foundation
import AppKit

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func session(_ id: String, _ status: SessionStatus, minutesAgo: Double,
                     place: Place = .mac) -> Session {
    let since = now.addingTimeInterval(-minutesAgo * 60)
    var s = Session(id: id, path: "/p/\(id)", status: status, since: since, touched: since,
                    project: Project(path: "/p/\(id)", name: id, emoji: nil, iconPath: nil), branch: "main")
    s.place = place
    return s
}

private func group(live: SessionStatus?, place: Place = .mac) -> QueueGroup {
    var entry = ReviewEntry(cwd: "/p/q", project: "q", title: "Check the copy", priority: .quick, rank: 2,
                            added: now.addingTimeInterval(-5 * 60).timeIntervalSince1970,
                            sessionID: "queued-1", sessionTitle: "Copy review")
    entry.place = place
    return QueueGroup(key: "/p/q", path: "/p/q",
                      project: Project(path: "/p/q", name: "Q", emoji: nil, iconPath: nil),
                      entries: [entry], liveStatus: live)
}

private let serverOn = ServerStatus(enabled: true, host: "h", reachable: true, lastSeen: now)

private func items(_ sessions: [Session], queued: [QueueGroup] = [], server: ServerStatus = .off) -> [BoardItem] {
    BoardItem.items(sessions: sessions, queued: queued, server: server)
}

@Test func boardOrdersLikeTheMenu() {
    let all = items([session("ask", .needsAnswer, minutesAgo: 9), session("perm", .needsPermission, minutesAgo: 1),
                     session("old", .finished, minutesAgo: 30), session("new", .finished, minutesAgo: 2),
                     session("busy", .working, minutesAgo: 0)])
    #expect(all.map(\.id) == ["perm", "ask", "new", "old", "busy"])
}

@Test func boardShowsPlaceMarksOnlyWithTheServerOn() {
    let s = [session("a", .working, minutesAgo: 1, place: .server)]
    #expect(items(s)[0].place == nil)
    #expect(items(s, server: serverOn)[0].place == .server)
}

@Test func boardMarksServerRowsStaleWhileTheServerIsDown() {
    var down = serverOn
    down.reachable = false
    let all = items([session("mac", .working, minutesAgo: 1), session("srv", .working, minutesAgo: 2, place: .server)],
                    server: down)
    #expect(all.first { $0.id == "mac" }?.stale == false)
    #expect(all.first { $0.id == "srv" }?.stale == true)
}

@Test func boardTurnsAQueueEntryIntoARowWithItsAsk() {
    let item = items([], queued: [group(live: nil)])[0]
    #expect(item.id == "queued-1")
    #expect(item.status == .finished)
    #expect(item.name == "Q")
    #expect(item.title == "Copy review")
    #expect(item.ask == "Check the copy")
    if case .queued(let entry, _) = item.target { #expect(entry.sessionID == "queued-1") } else { Issue.record("not queued") }
}

@Test func aQueuedSessionIsOneRowWithItsOwnLiveStatus() {
    func board(_ status: SessionStatus) -> [BoardItem] {
        var live = session("queued-1", status, minutesAgo: 1)
        live = Session(id: live.id, path: "/p/q", status: status, since: live.since, touched: live.touched,
                       project: live.project, branch: nil)
        return items([live, session("other", .working, minutesAgo: 1)], queued: [group(live: nil)])
    }
    #expect(board(.needsAnswer).filter { $0.id == "queued-1" }.map(\.status) == [.needsAnswer])
    #expect(board(.working).filter { $0.id == "queued-1" }.map(\.status) == [.finished])
    #expect(board(.working).count == 2)
}

@Test func boardGroupsSessionsByProjectMostUrgentFirst() {
    func s(_ id: String, _ folder: String, _ status: SessionStatus, _ minutes: Double) -> Session {
        Session(id: id, path: "/p/\(folder)", status: status, since: now.addingTimeInterval(-minutes * 60),
                touched: now, project: Project(path: "/p/\(folder)", name: folder, emoji: nil, iconPath: nil),
                branch: nil, title: "t\(id)")
    }
    let groups = BoardItem.groups(items([s("1", "web", .working, 1), s("2", "api", .working, 2),
                                         s("3", "web", .needsAnswer, 9), s("4", "api", .finished, 5)]))
    #expect(groups.map(\.name) == ["web", "api"])
    #expect(groups.map { $0.items.map(\.id) } == [["3", "1"], ["4", "2"]])
    #expect(groups[0].items[0].title == "t3")
}

@MainActor @Test func boardKeepsEveryRecentSessionOfAFolder() {
    func s(_ id: String, _ status: SessionStatus, touchedMinutesAgo: Double) -> Session {
        let t = now.addingTimeInterval(-touchedMinutesAgo * 60)
        return Session(id: id, path: "/p/web", status: status, since: t, touched: t, project: nil, branch: nil)
    }
    // An open window keeps a day of transcripts "live"; only recent ones count.
    let kept = PanelModel.boardSessions([s("fresh", .working, touchedMinutesAgo: 2),
                                         s("fresh2", .finished, touchedMinutesAgo: 10),
                                         s("old", .finished, touchedMinutesAgo: 300),
                                         s("asks", .needsAnswer, touchedMinutesAgo: 90)], now: now)
    #expect(Set(kept.map(\.id)) == ["fresh", "fresh2", "asks"])
    // A folder with nothing recent still gets its one row, as in the menu.
    #expect(PanelModel.boardSessions([s("old", .finished, touchedMinutesAgo: 300)], now: now).map(\.id) == ["old"])
}

@Test func boardRowsFillTheScreenTwoColumnsDeep() {
    #expect(SessionBoardView.rowsPerColumn(count: 0) == 1)
    #expect(SessionBoardView.rowsPerColumn(count: 1) == 1)
    #expect(SessionBoardView.rowsPerColumn(count: 4) == 2)
    #expect(SessionBoardView.rowsPerColumn(count: 5) == 3)
    #expect(SessionBoardView.rowsPerColumn(count: 12) == 6)
    #expect(SessionBoardView.rowsPerColumn(count: 16) == 8)
}

@MainActor @Test func aProjectsSessionsStayTogetherUnderItsBand() {
    // Her sketch, 01.12: a band names the project, its sessions follow it.
    let four = SessionBoardView.columns(BoardItem.groups(BoardItem.demo(count: 4)))
    #expect(four.map { $0.flatMap(\.items).count } == [2, 2])
    let twelve = SessionBoardView.columns(BoardItem.groups(BoardItem.demo(count: 12)))
    #expect(twelve[0].first?.items.map(\.name) == ["API", "API"])
    #expect(twelve.flatMap { $0 }.flatMap(\.items).count == 12)
}

@MainActor @Test func boardRowsStayFingerSizedOnTheTouchDisplay() {
    // 576 is what macOS gives the 7" display when it scales it.
    func height(_ count: Int, footer: Bool = false) -> CGFloat {
        SessionBoardView.rowHeight(columns: SessionBoardView.columns(BoardItem.groups(BoardItem.demo(count: count))),
                                   height: 576, footer: footer)
    }
    #expect(height(4) > 200)
    #expect(height(12) >= 44)
    #expect(height(12, footer: true) >= 44)
}

/// Bands share a column's height with the rows, so a column with more
/// projects sets a smaller row for both.
@MainActor @Test func moreBandsInAColumnMeanShorterRows() {
    let one = BoardGroup(id: "a", items: Array(BoardItem.demo(count: 2)))
    let fewBands = SessionBoardView.rowHeight(columns: [[.init(group: one, items: one.items)]],
                                              height: 576, footer: false)
    let manyBands = SessionBoardView.rowHeight(
        columns: [one.items.map { .init(group: BoardGroup(id: $0.id, items: [$0]), items: [$0]) }],
        height: 576, footer: false)
    #expect(manyBands < fewBands)
}

/// White text has to stay readable on any band; grey icons get the neutral one.
@Test func bandColoursStayDarkEnoughForWhiteText() {
    let orange = NSColor(ProjectTint.band((1, 0.6, 0.2))).usingColorSpace(.sRGB)!
    #expect(orange.brightnessComponent <= 0.73)
    let grey = NSColor(ProjectTint.band((0.8, 0.8, 0.8))).usingColorSpace(.sRGB)!
    #expect(grey.saturationComponent < 0.1)
}

@Test func anOldQueueEntryStandsInForItsFoldersSession() {
    var entry = ReviewEntry(cwd: "/p/q", project: "q", title: "Look", priority: .quick, rank: 2,
                            added: now.timeIntervalSince1970, sessionID: nil, sessionTitle: "")
    entry.place = .mac
    let queue = QueueGroup(key: "/p/q", path: "/p/q", project: Project(path: "/p/q", name: "Q", emoji: nil, iconPath: nil),
                           entries: [entry])
    let live = Session(id: "live", path: "/p/q", status: .needsAnswer, since: now, touched: now, project: nil, branch: nil)
    let all = items([live], queued: [queue])
    #expect(all.count == 1)
    #expect(all.first?.status == .needsAnswer)
}

@Test func theTabNameIsHerRenameOverClaudesOwn() {
    func tail(_ lines: [String]) -> Data { Data(lines.joined(separator: "\n").utf8) }
    let made = #"{"type":"ai-title","aiTitle":"Made up","sessionId":"x"}"#
    let hers = #"{"type":"custom-title","customTitle":"Mine","sessionId":"x"}"#
    let noise = #"{"type":"assistant","message":{"content":"ai-title"}}"#
    #expect(TranscriptIndex.title(inTail: tail([made, noise])) == "Made up")
    #expect(TranscriptIndex.title(inTail: tail([hers, made, noise])) == "Mine")
    #expect(TranscriptIndex.title(inTail: tail([noise])) == nil)
}

@Test func touchScreenIsAnyExternalDisplayButTheLenovo() {
    let laptop = TouchScreen.Display(vendor: 1552, builtIn: true)
    let lenovo = TouchScreen.Display(vendor: TouchScreen.lenovo, builtIn: false)
    #expect(TouchScreen.firstIndex(in: [laptop, lenovo, .init(vendor: 38454, builtIn: false)]) == 2)
    #expect(TouchScreen.firstIndex(in: [laptop, nil, .init(vendor: 10832, builtIn: false)]) == 2)
    #expect(TouchScreen.firstIndex(in: [laptop, lenovo]) == nil)
}

/// The band takes the folder's VS Code window colour; comments and trailing
/// commas in the file must not stop it.
@Test func bandColourComesFromTheFoldersVSCodeTitleBar() {
    let settings = """
    {
      // picked in Peacock
      "workbench.colorCustomizations": {
        "activityBar.background": "#111111",
        "titleBar.activeBackground": "#0f2e66",
      },
    }
    """
    #expect(ProjectTint.editorHex(settings) == 0x0F2E66)
    #expect(ProjectTint.editorHex(##"{"peacock.color": "#4A1A2C"}"##) == 0x4A1A2C)
    #expect(ProjectTint.editorHex("{}") == nil)
}
