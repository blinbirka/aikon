import Foundation

/// The editor's own number for the window a folder is open in.
///
/// A `vscode://` URL goes to the window that last had focus unless it carries
/// `windowId=<n>`. Revealing a folder and sending the session URL a moment
/// later lost that race: the previous window took the URL, said "Couldn't open
/// that session here" and started an empty session before the right window
/// came forward. VS Code keeps no list of window numbers on disk, but every
/// window logs under `logs/<launch>/window<n>/`, and its extension host writes
/// down the workspace storage folder it locks, whose `workspace.json` names
/// the folder. Only read on a click, never on the refresh timer.
enum EditorWindowIDs {
    struct Entry: Hashable {
        let id: Int
        /// The lock line's timestamp, "2026-12-13 11:44:57.110": sorts as text.
        let stamp: String
        let folder: String
    }

    /// Every window of the editor's current launch that names a local folder.
    static func windows(appSupport: URL) -> [Entry] {
        let manager = FileManager.default
        let logs = appSupport.appending(path: "logs")
        guard let launches = try? manager.contentsOfDirectory(atPath: logs.path) else { return [] }
        // Launch folders are named by start time. A `code` shim call leaves one
        // with no windows, so the newest folder is not always the editor's own.
        for launch in launches.sorted(by: >) {
            let folder = logs.appending(path: launch)
            let ids = ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap(windowNumber)
            guard !ids.isEmpty else { continue }
            return ids.compactMap { id in
                let log = folder.appending(path: "window\(id)/exthost/exthost.log")
                guard let text = try? String(contentsOf: log, encoding: .utf8),
                      let lock = lastLock(in: text),
                      let path = workspaceFolder(storage: URL(fileURLWithPath: lock.storage)) else { return nil }
                return Entry(id: id, stamp: lock.stamp, folder: canonical(path))
            }
        }
        return []
    }

    /// The window `canonicalPath` is in: the newest one not in `excluding`.
    /// A launch keeps the logs of closed windows, so a folder opened, closed
    /// and opened again has several; the latest lock is the live one.
    static func newest(for canonicalPath: String, in entries: [Entry], excluding: Set<Entry> = []) -> Int? {
        entries
            .filter { $0.folder == canonicalPath && !excluding.contains($0) }
            .max { ($0.stamp, $0.id) < ($1.stamp, $1.id) }?.id
    }

    static func windowNumber(_ name: String) -> Int? {
        guard name.hasPrefix("window") else { return nil }
        return Int(name.dropFirst("window".count))
    }

    /// The last "… lock for <…>/workspaceStorage/<hash>." line. A window that
    /// opens another folder in place keeps its number and logs a new line.
    static func lastLock(in log: String) -> (stamp: String, storage: String)? {
        for line in log.split(separator: "\n").reversed() {
            guard let range = line.range(of: " lock for ") else { continue }
            var storage = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
            if storage.hasSuffix(".") { storage.removeLast() }
            guard storage.contains("/workspaceStorage/") else { continue }
            return (String(line.prefix(23)), storage)
        }
        return nil
    }

    /// nil for a Remote-SSH or multi-root window: no local folder to match.
    static func workspaceFolder(storage: URL) -> String? {
        guard let data = try? Data(contentsOf: storage.appending(path: "workspace.json")),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let folder = root["folder"] as? String,
              let url = URL(string: folder), url.isFileURL else { return nil }
        return url.path
    }

    static func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }
}
