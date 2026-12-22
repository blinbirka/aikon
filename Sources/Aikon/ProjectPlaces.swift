import Foundation

/// One project and where it lives. Paired means a folder at the same place
/// under the home (`~/Projects/<name>`, or `~/Obsidian/<name>` for her vault)
/// exists on the Mac and on the server: one project, two places.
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

    /// Folders under the home whose subfolders are projects. `Obsidian` is
    /// there because her vault lives in `~/Obsidian/Birka` on both machines
    /// and she wants it paired like any project (22.12).
    static let roots = ["Projects", "Obsidian"]

    /// A listed folder relative to the home; a bare name means `Projects/<name>`.
    static func relative(_ folder: String) -> String {
        folder.contains("/") ? folder : "Projects/" + folder
    }

    /// Pairing is by the folder's place under the home. Sorted by name so the
    /// list is stable.
    static func build(macHome: String, macFolders: [String],
                      serverHome: String, serverFolders: [String],
                      unpaired: Set<String>) -> [ProjectPlaces] {
        let mac = Set(macFolders.map(relative)), server = Set(serverFolders.map(relative))
        func nameOf(_ rel: String) -> String { String(rel.split(separator: "/").last ?? Substring(rel)) }
        func macPath(_ rel: String) -> String { macHome + "/" + rel }
        func serverPath(_ rel: String) -> String { serverHome + "/" + rel }

        var out: [ProjectPlaces] = []
        for rel in mac.union(server).sorted(by: { (nameOf($0), $0) < (nameOf($1), $1) }) {
            let name = nameOf(rel)
            switch (mac.contains(rel), server.contains(rel)) {
            case (true, true) where !unpaired.contains(name):
                out.append(ProjectPlaces(name: name, macPath: macPath(rel),
                                         serverPath: serverPath(rel), unpaired: false))
            case (true, true):
                out.append(ProjectPlaces(name: name, macPath: macPath(rel), serverPath: nil, unpaired: true))
                out.append(ProjectPlaces(name: name, macPath: nil, serverPath: serverPath(rel), unpaired: true))
            case (true, false):
                out.append(ProjectPlaces(name: name, macPath: macPath(rel), serverPath: nil, unpaired: false))
            default:
                out.append(ProjectPlaces(name: name, macPath: nil, serverPath: serverPath(rel), unpaired: false))
            }
        }
        return out
    }

    /// The project folder in a path, relative to the home: `<root>/<name>`.
    /// With `home` given, only paths under `<home>/<root>/` count; without,
    /// any `.../<root>/<name>` does (a server queue entry can carry a path
    /// written on the Mac).
    static func folder(inCwd cwd: String, home: String? = nil) -> String? {
        for root in roots {
            let rest: Substring
            if let home {
                let marker = home + "/" + root + "/"
                guard cwd.hasPrefix(marker) else { continue }
                rest = cwd.dropFirst(marker.count)
            } else if let range = cwd.range(of: "/" + root + "/") {
                rest = cwd[range.upperBound...]
            } else {
                continue
            }
            if let name = rest.split(separator: "/", maxSplits: 1).first, !name.isEmpty {
                return root + "/" + name
            }
        }
        return nil
    }

    /// The project folder name in a path (see `folder(inCwd:home:)`).
    static func projectName(inCwd cwd: String, home: String? = nil) -> String? {
        folder(inCwd: cwd, home: home).map { String($0.split(separator: "/").last!) }
    }

    /// Where a server path belongs in the merged model: the Mac folder when the
    /// project is paired (so both machines' rows share one project), the
    /// server folder for a server-only or unpaired one, and the path itself
    /// when it is not one of the listed projects.
    static func resolve(cwd: String, in places: [ProjectPlaces]) -> String {
        guard let rel = folder(inCwd: cwd) else { return cwd }
        func at(_ path: String?) -> Bool { path?.hasSuffix("/" + rel) == true }
        if let paired = places.first(where: { $0.kind == .paired && at($0.serverPath) }),
           let mac = paired.macPath { return mac }
        if let only = places.first(where: { $0.kind == .serverOnly && at($0.serverPath) }),
           let server = only.serverPath { return server }
        return cwd
    }
}
