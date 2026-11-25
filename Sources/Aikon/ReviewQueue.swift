import Foundation

/// One "look at this" request for one Claude Code session, written by other
/// tooling as a JSON file in `~/.claude/review-queue/` (named after the session
/// id). The file disappears once she has looked. The app reads these and
/// deletes one only when she presses "Reviewed"; it never edits or creates them.
struct ReviewEntry: Equatable, Decodable {
    enum Priority: String {
        case people    // a deadline, or other people are waiting
        case blocking  // work is stuck until she looks
        case quick     // a quick look is enough
    }

    /// The session's uuid. nil for old per-folder files (`cwd-<hash>.json`),
    /// which show as a session with no number and cannot be jumped to.
    let sessionID: String?
    /// The tab name in VS Code; may be empty.
    let sessionTitle: String
    /// For a server entry in a paired project this is the Mac folder (see
    /// `ServerSnapshot.entries`), so entries from both machines group together.
    var cwd: String
    let project: String
    let title: String
    let priority: Priority
    let rank: Int
    let added: Double
    /// The file this entry was read from, so "Reviewed" deletes exactly it.
    /// Not part of the JSON.
    var file: URL?
    /// Where the file lives. A server entry has no local `file`; `remoteID` is
    /// its file name without ".json", already validated by `ServerCommand`
    /// (nil when the name was not safe to hand to a shell, so it cannot be
    /// deleted from here).
    var place: Place = .mac
    var remoteID: String?
    /// Where a server entry's `cwd` was originally written.
    var serverPath: String?

    /// Tie-break key: the file name, else the session id, else the folder.
    var stableKey: String { file?.path ?? remoteID.map { "server:" + $0 } ?? sessionID ?? cwd }

    private enum Keys: String, CodingKey {
        case cwd, project, title, priority, rank, added
        case sessionID = "session_id", sessionTitle = "session_title"
    }

    init(cwd: String, project: String, title: String, priority: Priority, rank: Int, added: Double,
         sessionID: String? = nil, sessionTitle: String = "", file: URL? = nil) {
        self.sessionID = sessionID; self.sessionTitle = sessionTitle
        self.cwd = cwd; self.project = project; self.title = title
        self.priority = priority; self.rank = rank; self.added = added
        self.file = file
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        cwd = try c.decode(String.self, forKey: .cwd)
        let id = try? c.decode(String.self, forKey: .sessionID)
        sessionID = (id?.isEmpty ?? true) ? nil : id
        sessionTitle = (try? c.decode(String.self, forKey: .sessionTitle)) ?? ""
        project = (try? c.decode(String.self, forKey: .project)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        rank = (try? c.decode(Int.self, forKey: .rank)) ?? 9
        added = (try? c.decode(Double.self, forKey: .added)) ?? 0
        file = nil
        // The writer may grow new priorities; rank still orders them, so an
        // unknown name falls back to the symbol that matches its rank.
        let raw = try? c.decode(String.self, forKey: .priority)
        priority = raw.flatMap(Priority.init(rawValue:))
            ?? (rank <= 1 ? .people : rank == 2 ? .blocking : .quick)
    }
}

enum ReviewQueue {
    @MainActor static var dir = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: ".claude/review-queue")

    /// Every readable entry. A file that is half-written or not ours is skipped:
    /// one bad file must not hide the rest of the queue.
    static func read(from dir: URL) -> [ReviewEntry] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        // `clear/` holds markers and `sessions/` belongs to the writer; neither
        // is an entry. They have no ".json" extension, and directories are
        // skipped explicitly so a folder named "x.json" is not mistaken for a
        // file either.
        return urls
            .filter { url in
                guard url.pathExtension == "json" else { return false }
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory
                return isDir != true
            }
            .compactMap { url in
                guard var e = decode(try? Data(contentsOf: url)) else { return nil }
                e.file = url
                return e
            }
    }

    /// One entry from its JSON text; nil for anything that is not an entry.
    /// Shared by the local folder reader and the server dump parser.
    static func decode(_ data: Data?) -> ReviewEntry? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(ReviewEntry.self, from: data)
    }

    @MainActor static func read() -> [ReviewEntry] { read(from: dir) }

    /// Deletes the file behind an entry ("Reviewed"). Returns false when the
    /// entry has no file or the delete failed; it never touches anything else.
    @discardableResult
    static func remove(_ entry: ReviewEntry) -> Bool {
        guard let file = entry.file, file.pathExtension == "json" else { return false }
        return (try? FileManager.default.removeItem(at: file)) != nil
    }

    @MainActor static var clearDir: URL { dir.appending(path: "clear") }

    /// "Nothing for you" markers: normalized folder → latest `at`. Written by an
    /// outside hook when a session finished and said it needs nothing from her.
    static func readClear(from dir: URL) -> [String: Double] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil)) ?? []
        var out: [String: Double] = [:]
        for url in urls where url.pathExtension == "json" {
            guard let m = decodeMarker(try? Data(contentsOf: url)) else { continue }
            let key = ProjectMatching.normalize(m.cwd)
            out[key] = max(out[key] ?? 0, m.at)
        }
        return out
    }

    struct ClearMarker: Decodable { let cwd: String; let at: Double }

    static func decodeMarker(_ data: Data?) -> ClearMarker? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(ClearMarker.self, from: data)
    }

    @MainActor static func readClear() -> [String: Double] { readClear(from: clearDir) }

    /// A marker counts only if it is from this finish, not an earlier one. The
    /// 10 s slack covers the hook writing the marker just before the status
    /// file records the new `since`.
    static func isNothingForYou(_ session: Session, markers: [String: Double]) -> Bool {
        guard session.status == .finished,
              let at = markers[ProjectMatching.normalize(session.path)] else { return false }
        return at >= session.since.timeIntervalSince1970 - 10
    }

    /// People first, then blocking, then quick; within a rank the one that has
    /// waited longest comes first.
    static func precedes(_ a: ReviewEntry, _ b: ReviewEntry) -> Bool {
        (a.rank, a.added) < (b.rank, b.added)
    }

    /// Full order for entries: ties on (rank, added) fall to a stable key, so
    /// the list never reshuffles between refreshes.
    private static func orderedBefore(_ a: ReviewEntry, _ b: ReviewEntry) -> Bool {
        if a.rank != b.rank { return a.rank < b.rank }
        if a.added != b.added { return a.added < b.added }
        return a.stableKey < b.stableKey
    }

    /// Splits live sessions into queue folders and the rest. One group per
    /// folder, sessions inside by urgency (older first within a rank); groups
    /// by their most urgent session. Every live session of a queued folder
    /// leaves `rest` (order of the others untouched), so the folder is not
    /// listed twice. A folder with no live session still gets its group so the
    /// queue is never silently lost.
    static func merge(sessions: [Session], entries: [ReviewEntry])
        -> (groups: [QueueGroup], rest: [Session]) {
        var byFolder: [String: [ReviewEntry]] = [:]
        for entry in entries {
            byFolder[ProjectMatching.normalize(entry.cwd), default: []].append(entry)
        }

        var groups: [QueueGroup] = []
        for (key, items) in byFolder {
            let sorted = items.sorted(by: orderedBefore)
            let liveAll = sessions.filter { ProjectMatching.normalize($0.path) == key }
            let live = liveAll.first
            let first = sorted[0]
            let name = first.project.isEmpty
                ? URL(fileURLWithPath: first.cwd).lastPathComponent : first.project
            let project = live?.project
                ?? Project(path: first.cwd, name: name, emoji: nil, iconPath: nil)
            groups.append(QueueGroup(key: key, path: live?.path ?? first.cwd,
                                     project: project, entries: sorted,
                                     liveStatus: liveAll.map(\.status).max { $0.urgency < $1.urgency }))
        }
        groups.sort {
            let a = $0.entries[0], b = $1.entries[0]
            if a.rank != b.rank || a.added != b.added { return precedes(a, b) }
            return $0.key < $1.key
        }
        let rest = sessions.filter { byFolder[ProjectMatching.normalize($0.path)] == nil }
        return (groups, rest)
    }
}

/// A folder with at least one session in the queue.
struct QueueGroup: Equatable, Identifiable {
    /// Normalized folder, so two spellings of one path are one group.
    let key: String
    let path: String
    let project: Project
    /// Most urgent first, never empty.
    let entries: [ReviewEntry]
    /// Status of the most urgent live session in this folder, if any; the
    /// folder's sessions are removed from the status groups, so this is the
    /// only place a "waiting for you" state still shows.
    var liveStatus: SessionStatus? = nil

    var id: String { key }
    var priority: ReviewEntry.Priority { entries[0].priority }
}
