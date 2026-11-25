import Testing
import Foundation
@testable import Aikon

@MainActor
private func store() -> (ConfigStore, URL) {
    let url = FileManager.default.temporaryDirectory.appending(path: "aikon-server-cfg-\(UUID())/config.json")
    return (ConfigStore(fileURL: url, openFolders: { [] }, sessionFolders: { [] }), url)
}

@Test @MainActor func serverIsOffByDefaultAndNeverActive() {
    let (s, url) = store()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    #expect(s.config.server.enabled == false)
    #expect(s.config.server.isActive == false)
}

@Test func enabledWithoutAUsableHostIsNotActive() {
    #expect(!ServerConfig(enabled: true, host: "", unpairedProjects: []).isActive)
    #expect(!ServerConfig(enabled: true, host: "-oProxyCommand=x", unpairedProjects: []).isActive)
    #expect(ServerConfig(enabled: true, host: "devbox", unpairedProjects: []).isActive)
    #expect(!ServerConfig(enabled: false, host: "devbox", unpairedProjects: []).isActive)
}

@Test @MainActor func serverSettingsSurviveARoundTrip() {
    let (s, url) = store()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    s.setServerHost("  devbox ")
    s.setServerEnabled(true)
    s.setPaired("alpha", paired: false)
    let again = ConfigStore(fileURL: url, openFolders: { [] }, sessionFolders: { [] })
    #expect(again.config.server.host == "devbox")
    #expect(again.config.server.enabled)
    #expect(again.config.server.unpairedProjects == ["alpha"])
}

@Test @MainActor func pairCanBeBrokenAndRestored() {
    let (s, url) = store()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    s.setPaired("alpha", paired: false)
    s.setPaired("alpha", paired: false)
    #expect(s.config.server.unpairedProjects == ["alpha"])
    s.setPaired("alpha", paired: true)
    #expect(s.config.server.unpairedProjects.isEmpty)
}

@Test func anOldConfigWithoutServerStillLoads() throws {
    let json = #"{"projects":[]}"#
    let cfg = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
    #expect(cfg.server == ServerConfig())
}
