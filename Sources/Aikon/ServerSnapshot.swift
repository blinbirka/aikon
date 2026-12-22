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
        /// The session's tab name, as on the Mac.
        var title: String? = nil
        /// Started by a script through the SDK, like the bot's scratch runs.
        var byProgram = false
    }

    let host: String
    let fetchedAt: Date
    let home: String
    /// Project folders relative to the home, `Projects/<name>` or `Obsidian/<name>`.
    var projectNames: [String]
    var transcripts: [Transcript]
    var states: [String: StateFile]
    var quiets: [String: Date]
    var queue: [ReviewEntry]
    /// Server folder (as written) → when the "nothing for you" marker was set.
    var clear: [String: Date]
    /// Sessions a running `claude` process holds; nil when the server keeps
    /// no records, and then every fresh transcript counts, as before.
    var live: Set<String>? = nil
    /// VS Code window colour (0xRRGGBB) by project folder, `Projects/<name>`.
    var colors: [String: Int] = [:]

    /// Sessions as the menu would show them, decided by the same `StatusRules`
    /// as local ones. Only folders under the server's `~/Projects` (and the vault
    /// in `~/Obsidian`, `ProjectPlaces.roots`) count, the
    /// way `isRealProject` keeps scratch folders out locally. `project` lets the
    /// caller attach the configured name and icon.
    ///
    /// The home folder itself counts too: on the server she works from there
    /// with no project open (her call, 01.12).
    func sessions(places: [ProjectPlaces], project: (String) -> Project?) -> [Session] {
        transcripts.compactMap { t in
            let atHome = t.cwd == home
            // A closed tab's transcript stays fresh for half an hour; on 01.12
            // one on the server still showed "done" after she had closed it.
            if let live, !live.contains(t.id) { return nil }
            guard atHome || ProjectPlaces.projectName(inCwd: t.cwd, home: home) != nil,
                  let verdict = StatusRules.decide(.init(
                    touched: t.touched, marker: states[t.id], quiet: quiets[t.id], working: t.working))
            else { return nil }
            let path = ProjectPlaces.resolve(cwd: t.cwd, in: places)
            let named = project(path) ?? (atHome ? Project(path: path, name: L.string("server.homeFolder"),
                                                           emoji: "🏠", iconPath: nil, onServer: true) : nil)
            return Session(id: t.id, path: path, status: verdict.status, since: verdict.since,
                           touched: t.touched, project: named, branch: nil,
                           place: .server, serverPath: t.cwd, title: t.title)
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
