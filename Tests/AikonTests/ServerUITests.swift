import Testing
@testable import Aikon
import Foundation

// The model-side rules behind the place marks and the open buttons.

private func session(_ id: String, _ path: String, _ status: SessionStatus, place: Place,
                     touched: TimeInterval = 100, serverPath: String? = nil) -> Session {
    var s = Session(id: id, path: path, status: status,
                    since: Date(timeIntervalSince1970: touched),
                    touched: Date(timeIntervalSince1970: touched))
    s.place = place
    s.serverPath = serverPath
    return s
}

@Test func pairedSessionsBecomeOneRowWithTheMoreUrgentOnTop() {
    let mac = session("m", "/p/a", .working, place: .mac)
    let server = session("s", "/p/a", .needsAnswer, place: .server, serverPath: "/srv/a")
    let merged = PlaceStatus.merge([mac, server])
    #expect(merged.count == 1)
    #expect(merged[0].place == .server)
    #expect(merged[0].other?.place == .mac)
    #expect(merged[0].other?.status == .working)
}

@Test func sessionsOfDifferentFoldersStaySeparate() {
    let merged = PlaceStatus.merge([session("m", "/p/a", .working, place: .mac),
                                    session("s", "/p/b", .working, place: .server)])
    #expect(merged.count == 2)
    #expect(merged.allSatisfy { $0.other == nil })
}

@Test func aTieGoesToTheNewerSession() {
    let a = session("m", "/p/a", .finished, place: .mac, touched: 10)
    let b = session("s", "/p/a", .finished, place: .server, touched: 20)
    #expect(PlaceStatus.moreUrgent(a, b).id == "s")
}

@Test func plainClickGoesToThePreferredPlace() {
    let t = OpenTargets(macPath: "/p/a", serverPath: "/srv/a", preferred: .server)
    #expect(t.isPaired)
    #expect(t.clickPlace(serverOnline: true) == .server)
}

@Test func downServerSendsAPairedClickToTheMac() {
    let t = OpenTargets(macPath: "/p/a", serverPath: "/srv/a", preferred: .server)
    #expect(t.clickPlace(serverOnline: false) == .mac)
}

@Test func serverOnlyProjectCannotOpenWhileOffline() {
    let t = OpenTargets(macPath: nil, serverPath: "/srv/a", preferred: .server)
    #expect(!t.isPaired)
    #expect(t.clickPlace(serverOnline: false) == nil)
    #expect(t.clickPlace(serverOnline: true) == .server)
}

@Test func targetsAreFoundThroughThePlacesList() {
    let places = [ProjectPlaces(name: "a", macPath: "/p/a", serverPath: "/srv/a", unpaired: false),
                  ProjectPlaces(name: "b", macPath: nil, serverPath: "/srv/b", unpaired: false)]
    let paired = OpenTargets.make(path: "/p/a", primary: .mac, serverPath: nil, places: places)
    #expect(paired.macPath == "/p/a" && paired.serverPath == "/srv/a")
    let only = OpenTargets.make(path: "/srv/b", primary: .server, serverPath: "/srv/b", places: places)
    #expect(only.macPath == nil && only.serverPath == "/srv/b")
    let unknown = OpenTargets.make(path: "/p/z", primary: .mac, serverPath: nil, places: places)
    #expect(unknown.macPath == "/p/z" && unknown.serverPath == nil)
}

@Test func offlineLineSaysHowLongAgo() {
    let now = Date()
    L.language = .en
    var s = ServerStatus(enabled: true, host: "h", reachable: false, lastSeen: now.addingTimeInterval(-5 * 60))
    #expect(s.offlineLine(now: now) == "Server offline · seen 5 min ago")
    s.reachable = true
    #expect(s.offlineLine(now: now) == nil)
    #expect(ServerStatus.off.offlineLine(now: now) == nil)
}

@Test @MainActor func remoteOpenArgumentsAreBuiltOnlyFromSafeValues() {
    #expect(Opener.remoteArguments(host: "my-server", path: "/home/a/Projects/x")
            == ["--remote", "ssh-remote+my-server", "/home/a/Projects/x"])
    #expect(Opener.remoteArguments(host: "-oProxyCommand=x", path: "/home/a") == nil)
    #expect(Opener.remoteArguments(host: "h", path: "relative") == nil)
    #expect(Opener.remoteArguments(host: "h", path: "/a\nb") == nil)
}

@Test func oldConfigWithoutOnServerStillLoads() throws {
    let json = #"{"path":"/p/a","name":"A"}"#
    let c = try JSONDecoder().decode(ProjectConfig.self, from: Data(json.utf8))
    #expect(c.onServer == false)
}

@Test @MainActor func serverOnlyFoldersAreAdoptedMarkedAsServerProjects() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aikon-su-\(UUID())")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = ConfigStore(fileURL: dir.appendingPathComponent("c.json"),
                            openFolders: { [] }, sessionFolders: { [] })
    store.adoptFound(["/p/mac"], serverPaths: ["/srv/only"])
    #expect(store.config.projects.first { $0.path == "/srv/only" }?.onServer == true)
    #expect(store.config.projects.first { $0.path == "/p/mac" }?.onServer == false)
}

@Test func serverProjectsAreHiddenFromPinnedWhileTheServerIsOff() {
    var cfg = AppConfig()
    cfg.projects = [ProjectConfig(path: "/srv/x", name: "X", pinned: true, onServer: true),
                    ProjectConfig(path: "/p/y", name: "Y", pinned: true)]
    #expect(ProjectMatching.pinnedProjects(cfg).map(\.name) == ["Y"])
    cfg.server.enabled = true
    cfg.server.host = "my-server"
    #expect(ProjectMatching.pinnedProjects(cfg).map(\.name) == ["X", "Y"])
}
