import Foundation

extension ServerDump {
    /// A transcript whose lines are still arriving.
    private struct Pending {
        var id: String
        var mtime: Double
        var cwd: String?
        var tail: [String]
        var titles: [String] = []
        var byProgram = false
        var stamp: Date?
    }

    /// nil when the dump is not complete (no start or no end line): half a dump
    /// must never replace a good one. `now` is the Mac's clock at the moment the
    /// answer arrived.
    static func parse(_ text: String, host: String, now: Date) -> ServerSnapshot? {
        var serverNow: TimeInterval?
        var home: String?
        var ended = false
        var projectNames: [String] = []
        var colors: [String: Int] = [:]
        var stateRows: [(name: String, content: String, mtime: Double)] = []
        var queue: [ReviewEntry] = []
        var clearRows: [(cwd: String, at: Double)] = []
        var records = 0
        var live = Set<String>()

        var current: Pending?
        var finished: [Pending] = []
        func close() { if let c = current { finished.append(c) }; current = nil }

        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
            guard let kind = parts.first else { continue }
            func field(_ i: Int) -> String { parts.count > i ? String(parts[i]) : "" }
            switch kind {
            case "T": serverNow = Double(field(1))
            case "H": home = field(1)
            case "D": if !field(1).isEmpty { projectNames.append(field(1)) }
            case "V": if let hex = ProjectTint.editorHex(field(2)) { colors[field(1)] = hex }
            case "S": stateRows.append((field(3), field(2), Double(field(1)) ?? 0))
            case "F":
                close()
                let id = URL(fileURLWithPath: field(2)).deletingPathExtension().lastPathComponent
                current = Pending(id: id, mtime: Double(field(1)) ?? 0, cwd: nil, tail: [])
            case "C":
                if current != nil, current?.cwd == nil {
                    current?.cwd = TranscriptIndex.findCWD(in: Data(field(1).utf8))
                }
            case "L": if current != nil { current?.tail.append(field(1)) }
            case "N": if current != nil { current?.titles.append(field(1)) }
            case "A": if current != nil { current?.stamp = TranscriptIndex.lastStamp(inTail: Data(field(1).utf8)) }
            case "P": if current != nil { current?.byProgram = TranscriptIndex.startedByProgram(in: Data(field(1).utf8)) }
            case "Q":
                // The entry id is the file name; it must be safe to put in a
                // shell later, so an odd name stays readable but undeletable.
                let file = field(1)
                guard file.hasSuffix(".json"),
                      var entry = ReviewQueue.decode(Data(field(2).utf8)) else { continue }
                let id = String(file.dropLast(".json".count))
                entry.place = .server
                entry.remoteID = ServerCommand.isValidEntryID(id) ? id : nil
                queue.append(entry)
            case "K":
                if let m = ReviewQueue.decodeMarker(Data(field(1).utf8)) { clearRows.append((m.cwd, m.at)) }
            case "R":
                // A session Claude Code has a record of; "1" while its process
                // runs (see `LiveSessions` for why the folder isn't enough).
                records += 1
                if field(2) == "1" { live.insert(field(1)) }
            case "E": ended = true
            default: continue
            }
        }
        close()
        guard ended, let serverNow, let home else { return nil }

        let skew = now.timeIntervalSince1970 - serverNow
        func local(_ epoch: Double) -> Date { Date(timeIntervalSince1970: epoch + skew) }

        var transcripts: [String: ServerSnapshot.Transcript] = [:]
        for t in finished {
            guard let cwd = t.cwd else { continue }
            // Bookkeeping lines refresh the file date of an idle session
            // (see `TranscriptIndex.index`); its last stamped entry is its time.
            let touched = min(t.stamp.map { local($0.timeIntervalSince1970) } ?? local(t.mtime), local(t.mtime))
            if let old = transcripts[t.id], old.touched > touched { continue }
            transcripts[t.id] = .init(id: t.id, cwd: cwd, touched: touched,
                                      working: TranscriptIndex.working(inTail: Data(t.tail.joined(separator: "\n").utf8)),
                                      title: TranscriptIndex.title(inTail: Data(t.titles.joined(separator: "\n").utf8)),
                                      byProgram: t.byProgram)
        }

        var latest: [String: [StateFile]] = [:]
        var quiets: [String: Date] = [:]
        for row in stateRows {
            let at = local(StateReader.eventTime(content: row.content,
                                                 modified: Date(timeIntervalSince1970: row.mtime))
                .timeIntervalSince1970)
            if row.name.hasSuffix(".quiet") {
                quiets[String(row.name.dropLast(".quiet".count))] = at
            } else if let status = StateReader.status(fromFileName: row.name),
                      let id = StateReader.uuid(fromFileName: row.name) {
                latest[id, default: []].append(StateFile(uuid: id, status: status, at: at))
            }
        }

        var clear: [String: Date] = [:]
        for row in clearRows {
            let at = local(row.at)
            clear[row.cwd] = max(clear[row.cwd] ?? .distantPast, at)
        }

        // Entry times follow the Mac's clock too, so server and Mac entries of
        // one rank order by when they were really added.
        let shifted = queue.map { e -> ReviewEntry in
            var copy = ReviewEntry(cwd: e.cwd, project: e.project, title: e.title, priority: e.priority,
                                   rank: e.rank, added: e.added + skew,
                                   sessionID: e.sessionID, sessionTitle: e.sessionTitle)
            copy.place = .server
            copy.remoteID = e.remoteID
            return copy
        }

        return ServerSnapshot(host: host, fetchedAt: now, home: home,
                              projectNames: projectNames,
                              transcripts: transcripts.values.sorted { $0.id < $1.id },
                              states: latest.compactMapValues(StateReader.latest),
                              quiets: quiets, queue: shifted, clear: clear,
                              live: records > 0 ? live : nil, colors: colors)
    }
}
