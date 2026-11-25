import Foundation

/// What the menu needs to say about the server connection.
struct ServerStatus: Equatable {
    var enabled = false
    var host = ""
    /// The last attempt worked. False before the first answer too.
    var reachable = false
    /// When data was last fetched successfully; nil if it never was.
    var lastSeen: Date?

    static let off = ServerStatus()

    /// Showing the last known data, not live data: the last try failed but an
    /// earlier one worked. Mac data is never affected by this.
    var isStale: Bool { enabled && !reachable && lastSeen != nil }

    /// On, but the last attempt failed (or none has answered yet).
    var isOffline: Bool { enabled && !reachable }

    /// "Server offline · seen 5 min ago". Nothing when the server is off or
    /// reachable. Never says "just now": under a minute reads as 1 min.
    func offlineLine(now: Date = Date()) -> String? {
        guard isOffline else { return nil }
        guard let lastSeen else { return L.string("server.offline") }
        let mins = max(1, Int(now.timeIntervalSince(lastSeen) / 60))
        if mins < 60 { return L.format("server.offline.seenMinutes", mins) }
        if mins < 60 * 24 { return L.format("server.offline.seenHours", mins / 60) }
        return L.format("server.offline.seenDays", mins / (60 * 24))
    }

    /// The Settings line: "Reachable" or the offline text.
    func settingsLine(now: Date = Date()) -> String {
        if !enabled { return L.string("server.status.off") }
        return offlineLine(now: now) ?? L.string("server.status.reachable")
    }
}
