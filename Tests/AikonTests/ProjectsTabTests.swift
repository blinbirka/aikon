import Testing
@testable import Aikon
import Foundation
import AppKit
import SwiftUI

// Settings > Projects: the pair marks, and the list staying on screen however
// many projects are paired. A block of one line per pair once sat above the
// list and, with fifty pairs, pushed every project (and its pin) out of the window.

private func places(_ names: [String]) -> [ProjectPlaces] {
    ProjectPlaces.build(macRoot: "/Users/me/Projects", macNames: names,
                        serverHome: "/home/demo", serverNames: names, unpaired: [])
}

private func serverConfig(unpaired: [String] = []) -> AppConfig {
    var config = AppConfig()
    config.server.host = "devbox"
    config.server.enabled = true
    config.server.unpairedProjects = unpaired
    return config
}

@MainActor
struct ProjectsTabTests {
    @Test func aPairedMacProjectCarriesThePair() {
        let project = ProjectConfig(path: "/Users/me/Projects/alpha", name: "Alpha")
        let names = ProjectPairState.names(in: places(["alpha"]))
        #expect(ProjectPairState.of(project, names: names, config: serverConfig()) == .paired("alpha"))
        #expect(ProjectPairState.of(project, names: names, config: serverConfig(unpaired: ["alpha"])) == .broken("alpha"))
    }

    @Test func noPairWithoutTheServerOrForAServerEntry() {
        let names = ProjectPairState.names(in: places(["alpha"]))
        let mac = ProjectConfig(path: "/Users/me/Projects/alpha", name: "Alpha")
        let server = ProjectConfig(path: "/home/demo/Projects/alpha", name: "alpha", onServer: true)
        #expect(ProjectPairState.of(mac, names: names, config: AppConfig()) == nil)
        #expect(ProjectPairState.of(server, names: names, config: serverConfig()) == nil)
        #expect(ProjectPairState.of(ProjectConfig(path: "/Users/me/Projects/beta", name: "beta"),
                                    names: names, config: serverConfig()) == nil)
    }

    @Test func manyPairsDoNotGrowTheTabAboveTheList() async throws {
        func height(pairs: Int) async throws -> CGFloat {
            let names = (0..<pairs).map { "p\($0)" }
            let box = FileManager.default.temporaryDirectory.appendingPathComponent("aikon-tab-\(UUID())")
            try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: box) }
            let saved = (TranscriptIndex.root, StateReader.dir, ReviewQueue.dir, HookInstaller.settingsURL,
                         OpenWindows.isVSCodeRunning)
            TranscriptIndex.root = box.appendingPathComponent("projects")
            StateReader.dir = box.appendingPathComponent("state")
            ReviewQueue.dir = box.appendingPathComponent("rq")
            HookInstaller.settingsURL = box.appendingPathComponent("settings.json")
            OpenWindows.isVSCodeRunning = { false }
            OpenWindows.forgetCache()
            defer {
                (TranscriptIndex.root, StateReader.dir, ReviewQueue.dir, HookInstaller.settingsURL,
                 OpenWindows.isVSCodeRunning) = saved
                OpenWindows.forgetCache()
            }
            let store = ConfigStore(fileURL: box.appendingPathComponent("config.json"),
                                    openFolders: { [] }, sessionFolders: { [] })
            store.setCheckForUpdates(false)
            store.upsertProject(ProjectConfig(path: "/Users/me/Projects/p0", name: "p0"))
            store.setServerHost("devbox"); store.setServerEnabled(true)
            let fake = FakeSSH()
            fake.result = .success(makeDump(now: Date().timeIntervalSince1970, projects: names))
            let model = PanelModel(configStore: store, defaults: InMemoryUnreadStore(),
                                   serverClient: ServerClient(runner: fake),
                                   macProjects: { ("/Users/me/Projects", names) }, startRefreshing: false)
            await model.pollServer(host: "devbox")
            model.refresh()
            #expect(model.places.filter { $0.kind == .paired }.count == pairs)
            let host = NSHostingView(rootView: ProjectsSettingsTab(configStore: store, panel: model).frame(width: 520))
            return host.fittingSize.height
        }
        let few = try await height(pairs: 1)
        let many = try await height(pairs: 60)
        #expect(abs(many - few) < 1, "the tab grew by \(many - few) pt with 60 pairs")
    }

    @Test func settingsListsOnlyEntriesWhoseFolderIsThere() {
        let projects = [
            ProjectConfig(path: "/Users/me/Projects/alive", name: "alive"),
            ProjectConfig(path: "/Users/me/Projects/tg-context/tmp/tag-runs/1792925367101", name: "1792925367101"),
            ProjectConfig(path: "/home/demo/Projects/Finance", name: "Finance", onServer: true)
        ]
        let shown = ProjectsList.listed(projects) { $0 == "/Users/me/Projects/alive" }
        #expect(shown.map(\.name) == ["alive", "Finance"])
    }
}
