import Foundation
import Darwin

/// Which Claude Code sessions have a running process right now.
///
/// A folder's window being open says nothing about one session in it: on
/// 01.12 six sessions whose tabs had been closed stayed in the menu because
/// their folders were still open. Every open tab and every terminal session
/// is a live `claude` process, and Claude Code leaves two traces of which
/// session it holds: `~/.claude/sessions/<pid>.json` with `sessionId`, and,
/// for a tab restored or reopened from history, `--resume=<id>` in its
/// arguments. A restored tab nobody has typed in yet has only the second.
enum LiveSessions {
    /// nil — this Claude Code keeps no records next to the transcripts (older
    /// versions, or a custom transcripts folder), so nothing can be said and
    /// the caller keeps its old rule.
    static func ids(projectsRoot: URL) -> Set<String>? {
        let files = recordFolders(projectsRoot: projectsRoot, home: FileManager.default.homeDirectoryForCurrentUser)
            .flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
        var records = 0
        var ids = Set<String>()
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pid = (object["pid"] as? NSNumber)?.int32Value,
                  let id = object["sessionId"] as? String
            else { continue }
            records += 1
            if isAlive(pid) { ids.insert(id) }
        }
        guard records > 0 else { return nil }
        for arguments in allArguments() { ids.formUnion(resumed(in: arguments)) }
        return ids
    }

    /// Where running sessions leave their records. A project started with its
    /// own `CLAUDE_CONFIG_DIR` (`~/.claude-upjob` on 01.12) writes them into
    /// that folder while its transcripts go, through a `projects` link, into
    /// the shared one: three running upjob sessions looked closed because only
    /// `~/.claude/sessions` was read. Any `~/.claude*` folder whose `projects`
    /// leads to the same transcripts counts.
    static func recordFolders(projectsRoot: URL, home: URL) -> [URL] {
        let target = projectsRoot.resolvingSymlinksInPath().standardizedFileURL.path
        var out = [projectsRoot.deletingLastPathComponent().appending(path: "sessions")]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        for name in names.sorted() where name.hasPrefix(".claude") {
            let config = home.appending(path: name)
            guard config.appending(path: "projects").resolvingSymlinksInPath().standardizedFileURL.path == target
            else { continue }
            let sessions = config.appending(path: "sessions")
            if !out.contains(where: { $0.standardizedFileURL.path == sessions.standardizedFileURL.path }) {
                out.append(sessions)
            }
        }
        return out
    }

    /// Session ids a process was started to resume, in both spellings.
    static func resumed(in arguments: [String]) -> [String] {
        var out: [String] = []
        for (index, argument) in arguments.enumerated() {
            if argument.hasPrefix("--resume=") {
                out.append(String(argument.dropFirst("--resume=".count)))
            } else if argument == "--resume", index + 1 < arguments.count {
                out.append(arguments[index + 1])
            }
        }
        return out
    }

    private static func isAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// Arguments of every process this user can see, without spawning `ps`.
    private static func allArguments() -> [[String]] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { return [] }
        return pids.prefix(Int(filled)).compactMap { $0 > 0 ? arguments(of: $0) : nil }
    }

    private static func arguments(of pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size
        else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        // Layout: argc, the executable path, padding zeros, then argc strings.
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var out: [String] = []
        while out.count < Int(argc), index < size {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            out.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return out
    }
}
