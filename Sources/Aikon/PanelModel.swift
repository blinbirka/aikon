import SwiftUI

/// The one `UserDefaults` operation `PanelModel.seen` needs. Kept this narrow
/// so an in-memory test double is trivial to write — see
/// `PanelModel.defaults` for why that matters.
protocol UnreadStore: AnyObject {
    func dictionary(forKey key: String) -> [String: Any]?
    func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: UnreadStore {}

enum Age {
    static func words(since: Date, now: Date = Date()) -> String {
        let secs = max(0, now.timeIntervalSince(since))
        if secs < 60 { return L.string("age.justNow") }
        let mins = Int(secs / 60)
        if mins < 60 { return L.format("age.minutes", mins) }
        let hours = mins / 60
        if hours < 24 { return L.format("age.hours", hours) }
        return L.format("age.days", hours / 24)
    }
}

@MainActor
final class PanelModel: ObservableObject {
    @Published private(set) var waiting: [Session] = []
    @Published private(set) var finished: [Session] = []
    @Published private(set) var working: [Session] = []
    /// Folders with sessions in the review queue, most urgent first. A queued
    /// folder is listed only here, not again in its status group below.
    @Published private(set) var queued: [QueueGroup] = []
    /// Every session she could tap on the session board, one per session
    /// rather than one per folder (see `boardSessions(_:now:)`).
    @Published private(set) var boardSessions: [Session] = []
    @Published private(set) var idleProjects: [Project] = []
    @Published private(set) var pinnedProjects: [Project] = []
    @Published private(set) var limits: Limits?
    /// Nothing at all to show — no sessions, no folders, no usage numbers.
    @Published private(set) var isEmpty = false
    /// Empty *and* the status hook was never installed, so the empty state can
    /// point at the one step that's actually missing.
    @Published private(set) var needsHookSetup = false
    @Published private(set) var counts = Counts()
    /// The version to offer in the menu and About, or `nil` when there's
    /// nothing newer than what's running. Recomputed on every refresh from
    /// whatever `UpdateChecker` last found — see `checkForUpdate()`.
    @Published private(set) var availableUpdate: String?
    /// Project places for the Mac and the server, paired by folder name.
    @Published private(set) var places: [ProjectPlaces] = []
    @Published private(set) var serverStatus: ServerStatus = .off

    /// What's already been opened: session id → when it was opened. Survives a
    /// restart. Loaded from `defaults` in `init`, since the initial value
    /// depends on which store this instance was built with.
    @Published private var seen: [String: Date] = [:]

    /// Where `seen` is persisted — the one thing `markSeen`/`isUnread` need
    /// from `UserDefaults`. `UserDefaults` itself round-trips through
    /// `cfprefsd`, a system daemon that flushes `~/Library/Preferences/*.plist`
    /// on its own schedule: even a suite created just for one test, then
    /// deleted with `removePersistentDomain`, can have that file resurface
    /// on disk seconds later from a write the daemon had already queued.
    /// Depending on this narrow protocol instead of the concrete class lets
    /// tests hand in a plain in-memory double — see
    /// `PanelModelUnreadTests.InMemoryUnreadStore` — so unread-tracking tests
    /// never touch the real daemon or leave a file behind.
    private var defaults: UnreadStore = UserDefaults.standard

    /// The server answered the last time it was asked.
    var serverOnline: Bool { serverStatus.enabled && serverStatus.reachable }

    func targets(path: String, primary: Place = .mac, serverPath: String? = nil) -> OpenTargets {
        OpenTargets.make(path: path, primary: primary, serverPath: serverPath, places: places)
    }

    /// Dot on the right: the session is done, and it hasn't been opened yet.
    func isUnread(_ session: Session) -> Bool {
        guard session.status == .finished else { return false }
        guard let openedAt = seen[session.id] else { return true }
        return session.since > openedAt
    }

    /// "Reviewed": delete the entry's file and rebuild now, so the row leaves
    /// the block without waiting for the timer.
    func markReviewed(_ entry: ReviewEntry) {
        guard entry.place == .server else {
            ReviewQueue.remove(entry)
            refresh()
            return
        }
        Task { await markReviewedOnServer(entry) }
    }

    /// Optimistic: the row leaves at once. If the delete fails the entry comes
    /// back on the next poll, which is honest — it is still on the server.
    func markReviewedOnServer(_ entry: ReviewEntry) async {
        guard let id = entry.remoteID, let host = serverSnapshot?.host else { return }
        serverSnapshot?.queue.removeAll { $0.remoteID == id }
        refresh()
        _ = await serverClient.deleteQueueEntry(host: host, id: id)
    }

    func markSeen(_ session: Session, now: Date = Date()) {
        // the session list is unbounded, but the read-marks aren't
        let cutoff = now.addingTimeInterval(-30 * 24 * 60 * 60)
        seen = seen.filter { $0.value > cutoff }
        seen[session.id] = now
        defaults.set(seen.mapValues(\.timeIntervalSince1970), forKey: "seenSessions")
    }

    /// Garbage in notify/state is swept once an hour, not every two seconds.
    private var sweptAt: Date = .distantPast

    private let git = GitBranch()

    // Server side. The snapshot outlives a failed poll on purpose: offline
    // means "stale", not "gone".
    let serverClient: ServerClient
    private let macProjects: () -> (home: String, folders: [String])
    private(set) var serverSnapshot: ServerSnapshot?
    private var serverReachable = false
    private var serverLastPollAt: Date = .distantPast
    private var serverPollTask: Task<Void, Never>?
    private static let serverInterval: TimeInterval = 60
    private var branchCache: [String: String] = [:]
    private var timer: Timer?
    let configStore: ConfigStore
    // Guards against `refresh()` — running every 2 seconds — firing a
    // second GitHub request while the first one is still in flight (the
    // 10-second timeout is long enough for that to happen easily).
    private var updateCheckInFlight = false

    /// - Parameters:
    ///   - defaults: backs the unread-tracking `seen` dictionary. Tests pass
    ///     an in-memory double so they never touch the real `UserDefaults` —
    ///     see `PanelModelUnreadTests`.
    ///   - startRefreshing: when `false`, skips the initial `refresh()` call
    ///     and never starts the 2-second timer, so a test can call
    ///     `refresh()` itself, exactly when it wants a pass, instead of
    ///     racing a real background timer it has no handle to stop.
    init(configStore: ConfigStore = ConfigStore(), defaults: UnreadStore = UserDefaults.standard,
         serverClient: ServerClient = ServerClient(),
         macProjects: @escaping () -> (home: String, folders: [String]) = PanelModel.listMacProjects,
         startRefreshing: Bool = true) {
        self.configStore = configStore
        self.serverClient = serverClient
        self.macProjects = macProjects
        self.defaults = defaults
        let raw = defaults.dictionary(forKey: "seenSessions") as? [String: Double]
        seen = (raw ?? [:]).mapValues { Date(timeIntervalSince1970: $0) }
        guard startRefreshing else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    /// Skips `refresh()` and the timer entirely, and points `configStore` at
    /// a throwaway file instead of the real `~/.config/aikon/config.json` —
    /// this path must never read the user's config, transcripts, git repos,
    /// or open VS Code windows. `seen` stays empty instead of touching
    /// `UserDefaults`, for the same reason. Every published property below is
    /// filled in by hand instead. Used only by `renderPreview()`.
    private init(demo: Void) {
        serverClient = ServerClient()
        macProjects = { ("", []) }
        configStore = ConfigStore(
            fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("aikon-render-config.json"),
            openFolders: { [] },
            sessionFolders: { [] })
    }

    /// A model stocked with fixed, made-up demo data — no disk, git, or
    /// network access anywhere in it. Built for `RenderScreenshot`, which
    /// draws this into the README's menu screenshot so the picture never
    /// shows the author's real projects.
    static func renderPreview() -> PanelModel {
        let now = Date()
        func project(_ name: String) -> Project {
            Project(path: "/demo/\(name)", name: name, emoji: nil, iconPath: nil)
        }
        func session(_ id: String, _ projectName: String, branch: String,
                     status: SessionStatus, minutesAgo: Double) -> Session {
            let since = now.addingTimeInterval(-minutesAgo * 60)
            return Session(id: id, path: "/demo/\(projectName)", status: status,
                           since: since, touched: since,
                           project: project(projectName), branch: branch)
        }

        let model = PanelModel(demo: ())
        model.waiting = [
            session("demo-website", "Website", branch: "main",
                    status: .needsAnswer, minutesAgo: 2),
            session("demo-api", "API", branch: "api/rate-limits",
                    status: .needsPermission, minutesAgo: 6),
        ]
        model.finished = [
            session("demo-docs", "Docs", branch: "main",
                    status: .finished, minutesAgo: 14),
        ]
        model.working = [
            session("demo-analytics", "Analytics", branch: "spike/funnels",
                    status: .working, minutesAgo: 0),
        ]
        // Two tabs in one folder: the menu lists both under its row.
        func tab(_ id: String, _ status: SessionStatus, minutesAgo: Double, _ title: String) -> Session {
            var s = session(id, "Analytics", branch: "spike/funnels", status: status, minutesAgo: minutesAgo)
            s.title = title
            return s
        }
        model.boardSessions = [tab("demo-analytics", .working, minutesAgo: 0, "Funnel report"),
                               tab("demo-analytics-2", .finished, minutesAgo: 25, "Chart colours")]
        model.pinnedProjects = [project("Design System"), project("Infra"), project("Sandbox")]
        model.counts = Counts(waiting: model.waiting.count,
                              done: model.finished.count,
                              busy: model.working.count)
        return model
    }

    /// Like `renderPreview`, with the server switched on: a paired project that
    /// waits on the server while it works on the Mac, a Mac-only project, a
    /// server-only project, and a queue folder with one Mac and one server
    /// entry. `offline` greys the server parts the way the live menu does.
    static func renderServerPreview(offline: Bool = false) -> PanelModel {
        let now = Date()
        func ago(_ m: Double) -> Date { now.addingTimeInterval(-m * 60) }
        func project(_ name: String, onServer: Bool = false) -> Project {
            Project(path: "/demo/\(name)", name: name, emoji: nil, iconPath: nil, onServer: onServer)
        }
        let model = PanelModel(demo: ())
        model.serverStatus = ServerStatus(enabled: true, host: "demo-server",
                                          reachable: !offline,
                                          lastSeen: offline ? ago(7) : now)
        model.places = [
            ProjectPlaces(name: "Website", macPath: "/demo/Website",
                          serverPath: "/home/demo/Projects/Website", unpaired: false),
            ProjectPlaces(name: "Notes", macPath: "/demo/Notes", serverPath: nil, unpaired: false),
            ProjectPlaces(name: "Pipeline", macPath: nil,
                          serverPath: "/demo/Pipeline", unpaired: false),
        ]
        // Paired: the server waits for her, the Mac is still working.
        var website = Session(id: "demo-website-server", path: "/demo/Website", status: .needsAnswer,
                              since: ago(3), touched: ago(3), project: project("Website"), branch: "main")
        website.place = .server
        website.serverPath = "/home/demo/Projects/Website"
        website.other = PlaceStatus(Session(id: "demo-website-mac", path: "/demo/Website",
                                            status: .working, since: ago(1), touched: ago(1)))
        let notes = Session(id: "demo-notes", path: "/demo/Notes", status: .finished,
                            since: ago(12), touched: ago(12), project: project("Notes"), branch: "main")
        var pipeline = Session(id: "demo-pipeline", path: "/demo/Pipeline", status: .needsPermission,
                               since: ago(5), touched: ago(5), project: project("Pipeline", onServer: true),
                               branch: "nightly")
        pipeline.place = .server
        pipeline.serverPath = "/demo/Pipeline"
        model.waiting = [website, pipeline]
        model.finished = [notes]

        var serverEntry = ReviewEntry(cwd: "/demo/Docs", project: "Docs", title: "Check the new onboarding copy",
                                      priority: .blocking, rank: 2, added: ago(9).timeIntervalSince1970,
                                      sessionID: "demo-docs-server", sessionTitle: "Copy review")
        serverEntry.place = .server
        serverEntry.serverPath = "/home/demo/Projects/Docs"
        let macEntry = ReviewEntry(cwd: "/demo/Docs", project: "Docs", title: "Pick a header for the changelog",
                                   priority: .quick, rank: 3, added: ago(4).timeIntervalSince1970,
                                   sessionID: "demo-docs-mac", sessionTitle: "Changelog")
        model.queued = [QueueGroup(key: "/demo/Docs", path: "/demo/Docs", project: project("Docs"),
                                   entries: [serverEntry, macEntry])]
        model.pinnedProjects = [project("Sandbox"), project("Batch jobs", onServer: true)]
        model.counts = Counts(waiting: 2, done: 1, busy: 0)
        return model
    }

    /// `now` drives every freshness check this makes (state markers, the
    /// transcript index, the limits block) — a single instant instead of
    /// several back-to-back `Date()` calls, and the knob a test needs to
    /// place a transcript on either side of the 30-minute/30-day/etc.
    /// cutoffs without racing the real clock.
    func refresh(now: Date = Date()) {
        if now.timeIntervalSince(sweptAt) > 3600 {
            sweptAt = now
            StateReader.sweep(now: now)
        }
        // Cheap enough to do every cycle, and simpler and more reliable than
        // watching the file descriptor — see ConfigStore.load().
        configStore.load()
        let config = configStore.config

        // The sessions folder is user-configurable (Settings ▸ Files). Only
        // touch the shared root — and drop the cached project list — when
        // it actually changed, so a no-op reload every 2 seconds doesn't
        // invalidate caches for no reason.
        let sessionsRoot = URL(fileURLWithPath: (config.sessionsPath as NSString).expandingTildeInPath)
        if TranscriptIndex.root != sessionsRoot {
            TranscriptIndex.root = sessionsRoot
            ProjectPaths.invalidateCache()
        }

        let lookup = ProjectMatching.lookup(config)
        let states = StateReader.readAll(now: now)
        let quiets = StateReader.readQuiet(now: now)
        let transcripts = TranscriptIndex.index(now: now)

        var sessions: [Session] = []
        var programRuns: Set<String> = []
        for (id, entry) in transcripts {   // index() already returned only live ones
            // The actual decision lives in StatusRules: markers ⚠️ and ❓ are never
            // removed and can stick around, the .quiet sentinel is a leftover from
            // the previous turn, and a transcript with no Claude entry at all isn't
            // a session. nil means: don't show it.
            guard let verdict = StatusRules.decide(.init(
                touched: entry.touched,
                marker: states[id],
                quiet: quiets[id],
                working: TranscriptIndex.isWorking(entry),
                backgroundWork: BackgroundWork.isOpen(in: entry.file))) else { continue }

            sessions.append(Session(id: id,
                                    path: entry.path,
                                    status: verdict.status,
                                    since: verdict.since,
                                    touched: entry.touched,
                                    project: ProjectMatching.knownProject(at: entry.path, config: lookup),
                                    branch: branchCache[entry.path],
                                    title: TranscriptIndex.title(entry)))
            if entry.byProgram { programRuns.insert(id) }
        }

        let mac = macProjects()
        serverTick(config: config, now: now)
        places = ProjectPlaces.build(macHome: mac.home, macFolders: mac.folders,
                                     serverHome: serverSnapshot?.home ?? "", serverFolders: serverSnapshot?.projectNames ?? [],
                                     unpaired: Set(config.server.unpairedProjects))
        ProjectTint.serverColors = Self.serverColors(places: places, snapshot: serverSnapshot)
        if let snap = serverSnapshot {
            programRuns.formUnion(snap.transcripts.filter(\.byProgram).map(\.id))
            for var s in snap.sessions(places: places, project: { ProjectMatching.knownProject(at: $0, config: lookup) }) {
                s.branch = nil
                sessions.append(s)
            }
        }

        boardSessions = Self.boardSessions(sessions.filter { !programRuns.contains($0.id) }, now: now)

        // Claude Code creates a separate session file not just per window: service
        // launches and background-task wakeups get their own transcript too. Because
        // of this, one project could show up as three separate rows. The click still
        // leads to the same folder either way, so only one row is kept per project —
        // see `representative(of:)` for which one.
        sessions = Dictionary(grouping: sessions, by: { "\($0.place)|\($0.path)" }).values.compactMap(Self.representative(of:))
        // A paired project working on one machine and waiting on the other is
        // still one project: one row, with the other machine's state attached.
        sessions = PlaceStatus.merge(sessions)
        // waiting — newest to oldest, the one that just called out is on top
        waiting  = sessions.filter { $0.status.waitsForHer }.sorted { $0.since > $1.since }
        finished = sessions.filter { $0.status == .finished }.sorted { $0.since > $1.since }
        working  = sessions.filter { $0.status == .working  }.sorted { $0.since > $1.since }
        // The menu-bar counts describe session states, so they are taken
        // before queued rows are pulled out of these groups.
        counts = Counts(waiting: waiting.count, done: finished.count, busy: working.count)
        let merged = ReviewQueue.merge(sessions: sessions, entries: ReviewQueue.read() + (serverSnapshot?.entries(places: places) ?? []))
        queued = merged.groups
        let restIDs = Set(merged.rest.map(\.id))
        waiting  = waiting.filter  { restIDs.contains($0.id) }
        finished = finished.filter { restIDs.contains($0.id) }
        working  = working.filter  { restIDs.contains($0.id) }

        let markers = ReviewQueue.readClear()
        let serverMarkers = serverSnapshot?.clearMarkers(places: places) ?? [:]
        finished = finished.map { s in
            var copy = s
            copy.nothingForYou = ReviewQueue.isNothingForYou(s, markers: s.place == .server ? serverMarkers : markers)
            return copy
        }

        let openFolders = OpenWindows.folders()
        // Everything found here is offered in Settings too, so it can be named
        // and given an icon without being added by hand. The menu below still
        // works from `config`, read before this, and nothing found is pinned.
        // A folder whose every session a program started (a bot's scratch run)
        // is not one of her projects and would only pile up in Settings.
        let herFolders = Set(transcripts.values.filter { !$0.byProgram }.map(\.path))
        configStore.adoptFound(sessions.filter { $0.place == .mac && herFolders.contains($0.path) }.map(\.path).sorted()
                                   + openFolders.sorted(),
                               serverPaths: config.server.isActive ? serverOnlyPaths(sessions: sessions) : [])

        // Folders open in VS Code with no session of their own — governed by
        // menuMode, and never includes a folder already shown above.
        // An orphan queue row stands in for its folder, so the folder must not
        // be listed again as an idle or pinned project.
        let queuedPaths = Set(merged.groups.map(\.path))
        idleProjects = ProjectMatching.idleProjects(config: config,
                                                     sessionPaths: Set(sessions.map(\.path)).union(queuedPaths),
                                                     openFolders: openFolders)
        // Last group in the menu, and only the quiet ones: a pinned project that
        // has a live session — or is already listed as an open VS Code window —
        // is shown above, and must not appear twice.
        let shownAbove = Set((sessions.map(\.path) + Array(queuedPaths)).map(ProjectMatching.normalize))
            .union(idleProjects.map { ProjectMatching.normalize($0.path) })
        pinnedProjects = ProjectMatching.pinnedProjects(config)
            .filter { !shownAbove.contains(ProjectMatching.normalize($0.path)) }

        // Usage numbers only come from the status line, and it isn't invoked in a
        // VS Code session. Stale percentages are worse than none: the block only
        // shows up when the data is fresh, otherwise it's simply not in the menu.
        limits = LimitsReader.read().flatMap {
            now.timeIntervalSince($0.writtenAt) < 3600 ? $0 : nil
        }

        // Someone who just installed Aikon and has never run Claude Code would
        // otherwise open a menu holding nothing but Settings… and Quit, with no
        // hint about what's missing. `MenuView` shows an explanation instead —
        // and offers the hook step, but only to someone who hasn't taken it.
        // The settings file is read only in this case, not on every cycle.
        isEmpty = queued.isEmpty && waiting.isEmpty && finished.isEmpty && working.isEmpty
            && idleProjects.isEmpty && pinnedProjects.isEmpty && limits == nil
        if isEmpty, case .notInstalled = HookInstaller.state() {
            needsHookSetup = true
        } else {
            needsHookSetup = false
        }

        availableUpdate = UpdateChecker.availableUpdate(latestKnown: config.latestKnownVersion,
                                                         current: AppVersion.current)
        if UpdateChecker.shouldCheck(enabled: config.checkForUpdates,
                                     lastCheckedAt: config.lastUpdateCheckAt,
                                     now: now) {
            Task { await checkForUpdate() }
        }

        Task { await refreshBranches(for: sessions.filter { $0.place == .mac }.map(\.path)) }
    }

    /// What to show when a folder has several sessions — a service launch,
    /// a background-task wakeup, and a real window can each leave their own
    /// transcript for the same folder, and only one row is kept.
    ///
    /// A pending request always wins, even over the oldest one: markers ⚠️ and ❓
    /// only count if nothing was written to the transcript after them — which
    /// means that session really is stuck waiting, and can't be stale.
    ///
    /// Between "done" and "working", the deciding factor is the time of the last
    /// write, not importance. "Done" can't outrank "working": a session could
    /// write in the same second, and the row would show "done 39 minutes ago" —
    /// telling the user everything had stopped when work was still going on.
    /// The board lists sessions, not folders. An open VS Code window keeps
    /// every transcript of the last day "live" (`TranscriptIndex.openWindowLimit`),
    /// most of them long over, so a folder keeps only the sessions written to
    /// in the last half hour plus any that wait for her, and the menu's own
    /// pick when none of those is left.
    static func boardSessions(_ all: [Session], now: Date) -> [Session] {
        Dictionary(grouping: all, by: { "\($0.place)|\($0.path)" }).values.flatMap { folder in
            let live = folder.filter {
                $0.status.waitsForHer || now.timeIntervalSince($0.touched) < TranscriptIndex.staleAfter
            }
            return live.isEmpty ? representative(of: folder).map { [$0] } ?? [] : live
        }
    }

    /// A menu row's own sessions, most urgent first, when its folder has two
    /// or more: one row per folder hid the second tab, and only a session row
    /// opens that very tab (her 13.12). The board's rule picks which count.
    func sessionsUnder(_ row: Session) -> [Session] { Self.sessionsUnder(row, in: boardSessions) }

    static func sessionsUnder(_ row: Session, in board: [Session]) -> [Session] {
        // By folder alone: a paired project's server sessions carry the Mac
        // folder as `path`, and its row may stand for both machines.
        let mine = board.filter { $0.path == row.path }
        guard mine.count > 1 else { return [] }
        return mine.sorted {
            ($0.status.waitsForHer ? 1 : 0, $0.touched) > ($1.status.waitsForHer ? 1 : 0, $1.touched)
        }
    }

    /// A queued folder's live sessions that are not in the queue. The folder
    /// leaves the status groups, so without these its other tabs vanished from
    /// the menu altogether (her 13.12, репетиторы-платформа). Same "live" as
    /// the board, without its one-row fallback: an idle tab adds nothing here.
    func sessionsBeside(_ group: QueueGroup) -> [Session] {
        Self.sessionsBeside(group, in: boardSessions, now: Date())
    }

    static func sessionsBeside(_ group: QueueGroup, in board: [Session], now: Date) -> [Session] {
        let queuedIDs = Set(group.entries.compactMap(\.sessionID))
        return board
            .filter { ProjectMatching.normalize($0.path) == group.key && !queuedIDs.contains($0.id) }
            .filter { $0.status.waitsForHer || now.timeIntervalSince($0.touched) < TranscriptIndex.staleAfter }
            .sorted { ($0.status.waitsForHer ? 1 : 0, $0.touched) > ($1.status.waitsForHer ? 1 : 0, $1.touched) }
    }

    static func representative(of group: [Session]) -> Session? {
        group.max { a, b in
            (a.status.waitsForHer ? 1 : 0, a.touched) < (b.status.waitsForHer ? 1 : 0, b.touched)
        }
    }

    /// Server folders with no Mac twin: every one the server lists, not only
    /// those with a session right now, so a quiet server-only project can still
    /// be given an icon or pinned in Settings. Sessions in folders outside
    /// `~/Projects` keep coming in through their own path.
    private func serverOnlyPaths(sessions: [Session]) -> [String] {
        let listed = places.filter { $0.kind == .serverOnly }.compactMap(\.serverPath)
        let fromSessions = sessions.filter { $0.place == .server && $0.serverPath == $0.path }.map(\.path)
        return Set(listed + fromSessions).sorted()
    }

    /// The one place a network request leaves this app. Runs off the timer
    /// in `refresh()`, guarded by `UpdateChecker.shouldCheck` so it fires at
    /// most once a day and never while the toggle in Settings is off.
    private func checkForUpdate() async {
        guard !updateCheckInFlight else { return }
        updateCheckInFlight = true
        defer { updateCheckInFlight = false }
        let tag = await UpdateChecker.fetchLatestTag()
        configStore.recordUpdateCheck(at: Date(), latestVersion: tag)
    }

    /// git runs off the main thread: on it, it would hang the menu.
    private func refreshBranches(for paths: [String]) async {
        // An answer is needed for EVERY path, including "no branch". Otherwise a
        // removed worktree folder, or a folder that stopped being a repo, would
        // keep showing the old branch name in the menu forever.
        var found: [String: String?] = [:]
        for path in Set(paths) { found[path] = await git.branch(at: path) }
        applyBranches(found)
    }

    private func applyBranches(_ found: [String: String?]) {
        guard !found.isEmpty else { return }
        for (path, branch) in found { branchCache[path] = branch }

        func fill(_ list: [Session]) -> [Session] {
            list.map { session in
                var copy = session
                if session.place == .mac { copy.branch = branchCache[session.path] }
                return copy
            }
        }
        waiting = fill(waiting)
        finished = fill(finished)
        working = fill(working)
    }

    // MARK: Server

    /// The server's window colours keyed by the path a project goes by in the
    /// merged model (see `ProjectPlaces.resolve`).
    nonisolated static func serverColors(places: [ProjectPlaces], snapshot: ServerSnapshot?) -> [String: Int] {
        guard let snapshot else { return [:] }
        var out: [String: Int] = [:]
        for (rel, hex) in snapshot.colors {
            out[ProjectPlaces.resolve(cwd: snapshot.home + "/" + rel, in: places)] = hex
        }
        return out
    }

    /// Default Mac project listing: visible folders inside each of
    /// `ProjectPlaces.roots`, relative to the home (`Projects/aikon`).
    nonisolated static func listMacProjects() -> (home: String, folders: [String]) {
        let home = NSHomeDirectory()
        let folders = ProjectPlaces.roots.flatMap { root -> [String] in
            let dir = home + "/" + root
            return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
                .filter { !$0.hasPrefix(".") && (try? URL(fileURLWithPath: dir + "/" + $0).resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                .map { root + "/" + $0 }
        }.sorted()
        return (home, folders)
    }

    /// Called from every refresh; starts a poll only when one is due.
    private func serverTick(config: AppConfig, now: Date) {
        let server = config.server
        guard server.isActive else {
            serverSnapshot = nil
            serverReachable = false
            serverPollTask?.cancel()
            serverPollTask = nil
            serverLastPollAt = .distantPast
            serverStatus = .off
            return
        }
        if let snap = serverSnapshot, snap.host != server.host {
            serverSnapshot = nil
            serverReachable = false
        }
        if serverPollTask == nil, now.timeIntervalSince(serverLastPollAt) >= Self.serverInterval {
            serverLastPollAt = now
            let host = server.host
            serverPollTask = Task { [weak self] in
                await self?.pollServer(host: host)
                self?.serverPollTask = nil
            }
        }
        serverStatus = ServerStatus(enabled: true, host: server.host,
                                    reachable: serverReachable, lastSeen: serverSnapshot?.fetchedAt)
    }

    /// One poll. A failure keeps the last snapshot and only flips `reachable`.
    func pollServer(host: String) async {
        serverLastPollAt = Date()
        let result = await serverClient.fetchDump(host: host)
        switch result {
        case .failure(.busy): return
        case .failure: serverReachable = false
        case .success(let text):
            if let snap = ServerDump.parse(text, host: host, now: Date()) {
                serverSnapshot = snap
                serverReachable = true
            } else {
                serverReachable = false
            }
        }
        // Only if the setting still says the same thing — the poll can outlive a toggle.
        guard configStore.config.server.isActive, configStore.config.server.host == host else { return }
        serverStatus = ServerStatus(enabled: true, host: host,
                                    reachable: serverReachable, lastSeen: serverSnapshot?.fetchedAt)
        refresh()
    }
}
