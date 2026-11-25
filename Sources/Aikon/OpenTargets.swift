import Foundation

/// Where a project row can be opened, and where a plain click goes.
struct OpenTargets: Equatable {
    var macPath: String?
    var serverPath: String?
    /// The machine of the most urgent session: where a plain click goes.
    var preferred: Place

    /// Both places exist: the row offers a Mac button and a server button.
    var isPaired: Bool { macPath != nil && serverPath != nil }

    /// The place a plain click opens, or nil when nothing can be opened right
    /// now (a server-only project while the server cannot be reached). A
    /// paired project falls back to the Mac when the server is down.
    func clickPlace(serverOnline: Bool) -> Place? {
        func available(_ p: Place) -> Bool {
            p == .mac ? macPath != nil : (serverPath != nil && serverOnline)
        }
        if available(preferred) { return preferred }
        let other: Place = preferred == .mac ? .server : .mac
        return available(other) ? other : nil
    }

    /// `path` is what the row carries (the Mac folder for a paired project);
    /// `serverPath` is the real server folder when the session runs there.
    static func make(path: String, primary: Place, serverPath: String?,
                     places: [ProjectPlaces]) -> OpenTargets {
        let entry = places.first { $0.macPath == path }
            ?? places.first { $0.macPath == nil && $0.serverPath == path }
        var mac = entry?.macPath
        var server = entry?.serverPath
        if entry == nil {
            if primary == .mac { mac = path } else { server = serverPath ?? path }
        }
        return OpenTargets(macPath: mac, serverPath: server, preferred: primary)
    }
}
