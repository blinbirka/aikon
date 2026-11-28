import Testing
@testable import Aikon
import Foundation

// Server data through the real PanelModel, with ssh replaced by FakeSSH. Every
// static root is pointed at a sandbox, as in PanelModelRefreshTests.

@MainActor
private func withServerModel(runner: FakeSSH, enabled: Bool = true,
                             _ body: (PanelModel, ConfigStore) async throws -> Void) async rethrows {
    let box = FileManager.default.temporaryDirectory.appendingPathComponent("aikon-server-test-\(UUID())")
    let root = box.appendingPathComponent("projects")
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(at: box.appendingPathComponent("state"), withIntermediateDirectories: true)

    let saved = (TranscriptIndex.root, StateReader.dir, LimitsReader.file, ReviewQueue.dir,
                 OpenWindows.isVSCodeRunning, HookInstaller.settingsURL)
    TranscriptIndex.root = root
    StateReader.dir = box.appendingPathComponent("state")
    ReviewQueue.dir = box.appendingPathComponent("review-queue")
    LimitsReader.file = box.appendingPathComponent("limits-not-written")
    HookInstaller.settingsURL = box.appendingPathComponent("settings.json")
    OpenWindows.isVSCodeRunning = { false }
    OpenWindows.forgetCache()
    ProjectPaths.invalidateCache()
    defer {
        (TranscriptIndex.root, StateReader.dir, LimitsReader.file, ReviewQueue.dir,
         OpenWindows.isVSCodeRunning, HookInstaller.settingsURL) = saved
        OpenWindows.forgetCache()
        ProjectPaths.invalidateCache()
        try? FileManager.default.removeItem(at: box)
    }

    let store = ConfigStore(fileURL: box.appendingPathComponent("config.json"),
                            openFolders: { [] }, sessionFolders: { [] })
    store.setSessionsPath(root.path)
    store.setCheckForUpdates(false)
    if enabled { store.setServerHost("devbox"); store.setServerEnabled(true) }

    let model = PanelModel(configStore: store, defaults: InMemoryUnreadStore(),
                           serverClient: ServerClient(runner: runner),
                           macProjects: { ("/Users/me/Projects", ["alpha"]) },
                           startRefreshing: false)
    try await body(model, store)
}

private func dumpText(queueID: String = "q1") -> String {
    let now = Date().timeIntervalSince1970
    let entry = #"{"cwd":"/Users/me/Projects/alpha","project":"alpha","title":"look at it","priority":"people","rank":1,"added":1}"#
    return makeDump(now: now, projects: ["alpha", "srv-only"],
                    extra: transcriptLines(id: "s1", cwd: "/home/demo/Projects/alpha", mtime: now - 30, last: serverWorking)
                         + ["Q\t\(queueID).json\t\(entry)"])
}

@MainActor
struct PanelModelServerTests {
    @Test func aPollBringsServerSessionsAndPlacesIntoTheModel() async {
        let fake = FakeSSH(); fake.result = .success(dumpText())
        await withServerModel(runner: fake) { model, _ in
            await model.pollServer(host: "devbox")
            let all = model.waiting + model.finished + model.working
            let queuedSessions = model.queued.flatMap(\.entries)
            #expect(all.contains { $0.place == .server } || !queuedSessions.isEmpty)
            #expect(model.places.first { $0.name == "alpha" }?.kind == .paired)
            #expect(model.places.first { $0.name == "srv-only" }?.kind == .serverOnly)
            #expect(model.serverStatus.reachable)
            #expect(!model.serverStatus.isStale)
        }
    }

    @Test func serverQueueEntriesJoinTheQueueBlock() async {
        let fake = FakeSSH(); fake.result = .success(dumpText())
        await withServerModel(runner: fake) { model, _ in
            await model.pollServer(host: "devbox")
            let entries = model.queued.flatMap(\.entries)
            #expect(entries.contains { $0.place == .server && $0.remoteID == "q1" })
        }
    }

    @Test func goingOfflineKeepsTheLastDataAndMarksItStale() async {
        let fake = FakeSSH(); fake.result = .success(dumpText())
        await withServerModel(runner: fake) { model, _ in
            await model.pollServer(host: "devbox")
            let seenAt = model.serverStatus.lastSeen
            #expect(seenAt != nil)
            fake.result = .failure(SSHRunError.timedOut)
            await model.pollServer(host: "devbox")
            #expect(model.serverStatus.isStale)
            #expect(model.serverStatus.lastSeen == seenAt)
            #expect(model.serverSnapshot != nil)
            #expect(!model.queued.flatMap(\.entries).filter { $0.place == .server }.isEmpty)
        }
    }

    @Test func aHalfDumpDoesNotReplaceGoodData() async {
        let fake = FakeSSH(); fake.result = .success(dumpText())
        await withServerModel(runner: fake) { model, _ in
            await model.pollServer(host: "devbox")
            let good = model.serverSnapshot
            fake.result = .success("T\t1\nH\t/home/demo\n")   // no E line
            await model.pollServer(host: "devbox")
            #expect(model.serverSnapshot == good)
            #expect(model.serverStatus.isStale)
        }
    }

    @Test func neverReachedIsOfflineButNotStale() async {
        let fake = FakeSSH(); fake.result = .failure(SSHRunError.exitStatus(255))
        await withServerModel(runner: fake) { model, _ in
            await model.pollServer(host: "devbox")
            #expect(!model.serverStatus.reachable)
            #expect(!model.serverStatus.isStale)
            #expect(model.serverStatus.lastSeen == nil)
        }
    }

    @Test func switchingTheServerOffClearsItAndStopsAsking() async {
        let fake = FakeSSH(); fake.result = .success(dumpText())
        await withServerModel(runner: fake) { model, store in
            await model.pollServer(host: "devbox")
            store.setServerEnabled(false)
            model.refresh()
            #expect(model.serverSnapshot == nil)
            #expect(model.serverStatus.enabled == false)
            #expect(model.queued.flatMap(\.entries).allSatisfy { $0.place == .mac })
            #expect(fake.calls.count == 1)
        }
    }

    @Test func aQuietServerOnlyProjectIsOfferedInSettings() async {
        let fake = FakeSSH(); fake.result = .success(dumpText())
        await withServerModel(runner: fake) { model, store in
            await model.pollServer(host: "devbox")
            model.refresh()
            let entry = store.config.projects.first { $0.path == "/home/demo/Projects/srv-only" }
            #expect(entry?.onServer == true)
        }
    }

    @Test func aDisabledServerIsNeverContacted() async {
        let fake = FakeSSH()
        await withServerModel(runner: fake, enabled: false) { model, _ in
            model.refresh()
            try? await Task.sleep(for: .milliseconds(100))
            #expect(fake.calls.isEmpty)
        }
    }

    @Test func reviewedOnAServerEntryDeletesItOverSSHAndHidesItAtOnce() async throws {
        let fake = FakeSSH(); fake.result = .success(dumpText(queueID: "q-9"))
        try await withServerModel(runner: fake) { model, _ in
            await model.pollServer(host: "devbox")
            let entry = try #require(model.queued.flatMap(\.entries).first { $0.remoteID == "q-9" })
            await model.markReviewedOnServer(entry)
            #expect(!model.queued.flatMap(\.entries).contains { $0.remoteID == "q-9" })
            #expect(fake.calls.last?.script == "rm -f -- ~/.claude/review-queue/q-9.json\n")
        }
    }

    @Test func anEntryWithAnUnsafeNameIsNotDeletedOverSSH() async throws {
        let fake = FakeSSH(); fake.result = .success(dumpText(queueID: "bad;name"))
        try await withServerModel(runner: fake) { model, _ in
            await model.pollServer(host: "devbox")
            let before = fake.calls.count
            let entry = try #require(model.queued.flatMap(\.entries).first { $0.place == .server })
            await model.markReviewedOnServer(entry)
            #expect(fake.calls.count == before)
        }
    }
}
