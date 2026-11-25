import Foundation

/// The state of one project's session on the machine that is NOT shown as the
/// row's main one. A paired project that works on the Mac while it waits on
/// the server is one row; the server's half rides along in this.
struct PlaceStatus: Equatable {
    let place: Place
    let status: SessionStatus
    let since: Date
    let nothingForYou: Bool
    /// Where it really runs, for opening it (set for the server side).
    let serverPath: String?

    init(_ session: Session) {
        place = session.place
        status = session.status
        since = session.since
        nothingForYou = session.nothingForYou
        serverPath = session.serverPath
    }

    /// The more urgent of two sessions of one project: waiting for her beats
    /// done, done beats working; a tie goes to the newer one.
    static func moreUrgent(_ a: Session, _ b: Session) -> Session {
        func rank(_ s: Session) -> Int {
            s.status.waitsForHer ? 2 : (s.status == .finished ? 1 : 0)
        }
        if rank(a) != rank(b) { return rank(a) > rank(b) ? a : b }
        return a.touched >= b.touched ? a : b
    }

    /// Collapses a Mac session and a server session of the same folder into
    /// one row: the more urgent one stays, the other goes into `other`.
    /// Server sessions in a paired project carry the Mac folder as `path`, so
    /// the same `path` is what makes them one project.
    static func merge(_ sessions: [Session]) -> [Session] {
        var order: [String] = []
        var byPath: [String: [Session]] = [:]
        for s in sessions {
            if byPath[s.path] == nil { order.append(s.path) }
            byPath[s.path, default: []].append(s)
        }
        return order.compactMap { path in
            let group = byPath[path] ?? []
            guard let mac = group.first(where: { $0.place == .mac }),
                  let server = group.first(where: { $0.place == .server }) else { return group.first }
            var winner = moreUrgent(mac, server)
            winner.other = PlaceStatus(winner.place == .mac ? server : mac)
            return winner
        }
    }
}
