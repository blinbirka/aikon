import Testing
@testable import Aikon
import Foundation

private func tab(_ id: String, _ path: String, _ status: SessionStatus, minutesAgo: Double,
                 place: Place = .mac) -> Session {
    let at = Date(timeIntervalSince1970: 1_800_000_000 - minutesAgo * 60)
    var s = Session(id: id, path: path, status: status, since: at, touched: at)
    s.place = place
    return s
}

@Test @MainActor func folderWithOneSessionStaysOneRow() {
    let only = tab("a", "/p/x", .working, minutesAgo: 1)
    #expect(PanelModel.sessionsUnder(only, in: [only, tab("b", "/p/y", .finished, minutesAgo: 2)]).isEmpty)
}

@Test @MainActor func folderWithTwoSessionsListsBothUnderItsRow() {
    // her 13.12: two tabs in one project, the menu showed only the project
    let working = tab("a", "/p/x", .working, minutesAgo: 0)
    let done = tab("b", "/p/x", .finished, minutesAgo: 25)
    let tabs = PanelModel.sessionsUnder(working, in: [done, working, tab("c", "/p/y", .working, minutesAgo: 1)])
    #expect(tabs.map(\.id) == ["a", "b"])
}

@Test @MainActor func sessionWaitingForHerGoesFirst() {
    let fresh = tab("a", "/p/x", .working, minutesAgo: 0)
    let asks = tab("b", "/p/x", .needsAnswer, minutesAgo: 20)
    #expect(PanelModel.sessionsUnder(fresh, in: [fresh, asks]).map(\.id) == ["b", "a"])
}

@Test @MainActor func pairedProjectListsTheServerSessionToo() {
    // a paired project's server session carries the Mac folder as its path;
    // the merged row stands for both, so both are listed
    let mac = tab("a", "/p/x", .working, minutesAgo: 0)
    let server = tab("b", "/p/x", .finished, minutesAgo: 5, place: .server)
    #expect(PanelModel.sessionsUnder(mac, in: [mac, server]).map(\.id) == ["a", "b"])
}

private func queued(_ path: String, sessionIDs: [String]) -> QueueGroup {
    let entries = sessionIDs.map {
        ReviewEntry(cwd: path, project: "x", title: "look", priority: .quick, rank: 1, added: 0, sessionID: $0)
    }
    return QueueGroup(key: ProjectMatching.normalize(path), path: path,
                      project: Project(path: path, name: "x", emoji: nil, iconPath: nil), entries: entries)
}

@Test @MainActor func queuedFolderStillListsItsOtherLiveTab() {
    // her 13.12: one tab of репетиторы-платформа waited for review, the other
    // was working, and the working one was nowhere in the menu
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let asks = tab("a", "/p/x", .finished, minutesAgo: 3)
    let working = tab("b", "/p/x", .working, minutesAgo: 0)
    let other = tab("c", "/p/y", .working, minutesAgo: 0)
    let beside = PanelModel.sessionsBeside(queued("/p/x", sessionIDs: ["a"]), in: [asks, working, other], now: now)
    #expect(beside.map(\.id) == ["b"])
}

@Test @MainActor func queuedFolderLeavesOutIdleTabs() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let idle = tab("b", "/p/x", .finished, minutesAgo: 120)
    #expect(PanelModel.sessionsBeside(queued("/p/x", sessionIDs: ["a"]), in: [idle], now: now).isEmpty)
}
