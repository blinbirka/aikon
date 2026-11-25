import Foundation

/// One project and where it lives. Paired means a folder of the same name
/// exists in `~/Projects` on the Mac and on the server: one project, two places.
struct ProjectPlaces: Equatable, Identifiable {
    enum Kind: Equatable {
        case paired, macOnly, serverOnly
    }

    let name: String
    let macPath: String?
    let serverPath: String?
    /// The name exists on both machines but the user broke the pair, so it is
    /// listed as two projects (one `macOnly`, one `serverOnly`).
    let unpaired: Bool

    var kind: Kind {
        switch (macPath, serverPath) {
        case (.some, .some): .paired
        case (.some, nil):   .macOnly
        default:             .serverOnly
        }
    }

    var id: String { "\(name)|\(kind)" }

    /// Pairing is by folder name only. Sorted by name so the list is stable.
    static func build(macRoot: String, macNames: [String],
                      serverHome: String, serverNames: [String],
                      unpaired: Set<String>) -> [ProjectPlaces] {
        let mac = Set(macNames), server = Set(serverNames)
        func macPath(_ n: String) -> String { macRoot + "/" + n }
        func serverPath(_ n: String) -> String { serverHome + "/Projects/" + n }

        var out: [ProjectPlaces] = []
        for name in mac.union(server).sorted() {
            switch (mac.contains(name), server.contains(name)) {
            case (true, true) where !unpaired.contains(name):
                out.append(ProjectPlaces(name: name, macPath: macPath(name),
                                         serverPath: serverPath(name), unpaired: false))
            case (true, true):
                out.append(ProjectPlaces(name: name, macPath: macPath(name), serverPath: nil, unpaired: true))
                out.append(ProjectPlaces(name: name, macPath: nil, serverPath: serverPath(name), unpaired: true))
            case (true, false):
                out.append(ProjectPlaces(name: name, macPath: macPath(name), serverPath: nil, unpaired: false))
            default:
                out.append(ProjectPlaces(name: name, macPath: nil, serverPath: serverPath(name), unpaired: false))
            }
        }
        return out
    }

    /// The project folder name in a path: the component right after
    /// `Projects/`. With `home` given, only paths under `<home>/Projects/`
    /// count; without, any `.../Projects/<name>` does (a server queue entry
    /// can carry a path written on the Mac).
    static func projectName(inCwd cwd: String, home: String? = nil) -> String? {
        let rest: Substring
        if let home {
            let marker = home + "/Projects/"
            guard cwd.hasPrefix(marker) else { return nil }
            rest = cwd.dropFirst(marker.count)
        } else if let range = cwd.range(of: "/Projects/") {
            rest = cwd[range.upperBound...]
        } else {
            return nil
        }
        let name = rest.split(separator: "/", maxSplits: 1).first.map(String.init)
        return (name?.isEmpty ?? true) ? nil : name
    }

    /// Where a server path belongs in the merged model: the Mac folder when the
    /// project is paired (so both machines' rows share one project), the
    /// server folder for a server-only or unpaired one, and the path itself
    /// when it is not one of the listed projects.
    static func resolve(cwd: String, in places: [ProjectPlaces]) -> String {
        guard let name = projectName(inCwd: cwd) else { return cwd }
        if let paired = places.first(where: { $0.name == name && $0.kind == .paired }),
           let mac = paired.macPath { return mac }
        if let only = places.first(where: { $0.name == name && $0.kind == .serverOnly }),
           let server = only.serverPath { return server }
        return cwd
    }
}
