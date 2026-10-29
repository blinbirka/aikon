import Foundation

/// One "look at this" request, written by other tooling as a JSON file in
/// `~/.claude/review-queue/`. The file disappears once she has looked, so the
/// app never deletes or edits these — it only reads.
struct ReviewEntry: Equatable, Decodable {
    enum Priority: String {
        case people    // a deadline, or other people are waiting
        case blocking  // work is stuck until she looks
        case quick     // a quick look is enough
    }

    let cwd: String
    let project: String
    let title: String
    let priority: Priority
    let rank: Int
    let added: Double

    private enum Keys: String, CodingKey { case cwd, project, title, priority, rank, added }

    init(cwd: String, project: String, title: String, priority: Priority, rank: Int, added: Double) {
        self.cwd = cwd; self.project = project; self.title = title
        self.priority = priority; self.rank = rank; self.added = added
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        cwd = try c.decode(String.self, forKey: .cwd)
        project = (try? c.decode(String.self, forKey: .project)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        rank = (try? c.decode(Int.self, forKey: .rank)) ?? 3
        added = (try? c.decode(Double.self, forKey: .added)) ?? 0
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
            at: dir, includingPropertiesForKeys: nil)) ?? []
        return urls
            .filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(ReviewEntry.self, from: Data(contentsOf: $0)) }
    }

    @MainActor static func read() -> [ReviewEntry] { read(from: dir) }

    /// People first, then blocking, then quick; within a rank the one that has
    /// waited longest comes first.
    static func precedes(_ a: ReviewEntry, _ b: ReviewEntry) -> Bool {
        (a.rank, a.added) < (b.rank, b.added)
    }

    /// Splits sessions into the queued rows (in queue order) and the rest
    /// (order untouched). An entry with no live session becomes its own row so
    /// the queue is never silently lost. If two entries point at one folder,
    /// the more urgent one wins.
    static func merge(sessions: [Session], entries: [ReviewEntry])
        -> (queued: [Session], rest: [Session]) {
        var best: [String: ReviewEntry] = [:]
        for entry in entries {
            let key = ProjectMatching.normalize(entry.cwd)
            if let current = best[key], !precedes(entry, current) { continue }
            best[key] = entry
        }

        var rest: [Session] = []
        var queued: [(Session, ReviewEntry)] = []
        var matched = Set<String>()
        for session in sessions {
            let key = ProjectMatching.normalize(session.path)
            if let entry = best[key] {
                var copy = session
                copy.review = entry
                queued.append((copy, entry))
                matched.insert(key)
            } else {
                rest.append(session)
            }
        }
        for (key, entry) in best where !matched.contains(key) {
            let name = entry.project.isEmpty
                ? URL(fileURLWithPath: entry.cwd).lastPathComponent : entry.project
            let added = Date(timeIntervalSince1970: entry.added)
            queued.append((Session(id: Session.orphanPrefix + key, path: entry.cwd,
                                   status: .finished, since: added, touched: added,
                                   project: Project(path: entry.cwd, name: name,
                                                    emoji: nil, iconPath: nil),
                                   branch: nil, review: entry), entry))
        }
        queued.sort { precedes($0.1, $1.1) }
        return (queued.map(\.0), rest)
    }
}
