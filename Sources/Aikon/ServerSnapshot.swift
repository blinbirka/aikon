import Foundation

/// What one successful dump said, already parsed. Everything that carries a
/// time is on the Mac's clock (`skew` has been applied), so it compares
/// directly with Mac data.
struct ServerSnapshot: Equatable {
    struct Transcript: Equatable {
        let id: String
        let cwd: String
        let touched: Date
        let working: Bool?
    }

    let host: String
    let fetchedAt: Date
    let home: String
    var projectNames: [String]
    var transcripts: [Transcript]
    var states: [String: StateFile]
    var quiets: [String: Date]
    var queue: [ReviewEntry]
    /// Server folder (as written) → when the "nothing for you" marker was set.
    var clear: [String: Date]

    /// Sessions as the menu would show them, decided by the same `StatusRules`
    /// as local ones. Only folders under the server's `~/Projects` count, the
    /// way `isRealProject` keeps scratch folders out locally. `project` lets the
    /// caller attach the configured name and icon.
    func sessions(places: [ProjectPlaces], project: (String) -> Project?) -> [Session] {
        transcripts.compactMap { t in
            guard ProjectPlaces.projectName(inCwd: t.cwd, home: home) != nil,
                  let verdict = StatusRules.decide(.init(
                    touched: t.touched, marker: states[t.id], quiet: quiets[t.id], working: t.working))
            else { return nil }
            let path = ProjectPlaces.resolve(cwd: t.cwd, in: places)
            return Session(id: t.id, path: path, status: verdict.status, since: verdict.since,
                           touched: t.touched, project: project(path), branch: nil,
                           place: .server, serverPath: t.cwd)
        }
    }

    /// Queue entries with their folder moved to where the project belongs, so a
    /// paired project's entries from both machines group together.
    func entries(places: [ProjectPlaces]) -> [ReviewEntry] {
        queue.map { entry in
            var moved = entry
            moved.serverPath = entry.cwd
            moved.cwd = ProjectPlaces.resolve(cwd: entry.cwd, in: places)
            return moved
        }
    }

    /// "Nothing for you" markers keyed by the merged folder, as `ReviewQueue.readClear` does.
    func clearMarkers(places: [ProjectPlaces]) -> [String: Double] {
        var out: [String: Double] = [:]
        for (cwd, at) in clear {
            let key = ProjectMatching.normalize(ProjectPlaces.resolve(cwd: cwd, in: places))
            out[key] = max(out[key] ?? 0, at.timeIntervalSince1970)
        }
        return out
    }
}
