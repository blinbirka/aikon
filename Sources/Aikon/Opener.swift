import AppKit

@MainActor
enum Opener {
    static func reveal(path: String) {
        open(absolute: path)
    }

    /// The Claude Code extension's own handler: focuses the tab of a session
    /// that is already open, otherwise opens that conversation. Local URL, no
    /// network. nil for an empty id. The id is percent-encoded to the
    /// unreserved set so nothing in it can add a query parameter.
    nonisolated static func sessionURL(id: String) -> URL? {
        let allowed = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard !id.isEmpty,
              let encoded = id.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "vscode://anthropic.claude-code/open?session=\(encoded)")
    }

    /// Brings the folder's window forward, then asks the extension for the
    /// session. The URL goes to whichever VS Code window is frontmost when it
    /// arrives, and the `code` shim switches windows asynchronously, so sent at
    /// once it can land in the previous window and open the session there.
    static func revealSession(path: String, sessionID: String?) {
        reveal(path: path)
        guard let sessionID, let url = sessionURL(id: sessionID) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            NSWorkspace.shared.open(url)
        }
    }

    static func revealProject(_ project: Project) {
        open(absolute: project.path)
    }

    // MARK: - Server (Remote-SSH)

    /// `<host>` must be a plain ssh alias and `path` an absolute path with no
    /// control characters. Both go to a process as separate arguments, never
    /// through a shell, but a bad value is still refused here: the host is the
    /// user's own setting and the path comes from the server.
    nonisolated static func isSafeRemote(host: String, path: String) -> Bool {
        guard ServerCommand.isValidHost(host), path.hasPrefix("/"), path.utf8.count <= 1024 else { return false }
        return !path.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }

    /// The editor CLI's arguments for a folder on the server, nil if unsafe.
    nonisolated static func remoteArguments(host: String, path: String) -> [String]? {
        guard isSafeRemote(host: host, path: path) else { return nil }
        return ["--remote", "ssh-remote+\(host)", path]
    }

    /// The fallback when the CLI shim is missing: the editor's own URL handler.
    nonisolated static func remoteURL(host: String, path: String, scheme: String = "vscode") -> URL? {
        guard isSafeRemote(host: host, path: path),
              let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "\(scheme)://vscode-remote/ssh-remote+\(host)\(encoded)")
    }

    /// Opens a folder on the server in a Remote-SSH window.
    static func revealServer(host: String, path: String) {
        let host = OpenWindows.remoteHost(for: path) ?? host
        guard let arguments = remoteArguments(host: host, path: path) else {
            FileHandle.standardError.write(Data("panel: refusing to open an unsafe server target\n".utf8))
            return
        }
        guard let editor = Editor.preferred() else {
            FileHandle.standardError.write(Data("panel: no VS Code-family editor installed\n".utf8))
            return
        }
        let cli = editor.appURL.appending(path: "Contents/Resources/app/bin/\(editor.cliName)")
        if FileManager.default.isExecutableFile(atPath: cli.path) {
            let process = Process()
            process.executableURL = cli
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            if (try? process.run()) != nil {
                bringForward(editor)
                return
            }
        }
        if let url = remoteURL(host: host, path: path, scheme: editor.urlScheme) {
            NSWorkspace.shared.open(url)
        }
    }

    /// The server twin of `revealSession`: the remote folder first, then, after
    /// the same delay, the extension's URL for the session.
    static func revealServerSession(host: String, path: String, sessionID: String?) {
        revealServer(host: host, path: path)
        guard let sessionID, let url = sessionURL(id: sessionID) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            NSWorkspace.shared.open(url)
        }
    }

    /// Which path to use to call VS Code. nil means the folder is no longer on
    /// disk: it could have been renamed or deleted while the window was open, and
    /// in that case `code` would open an empty window at a nonexistent path
    /// instead of switching to it.
    static func target(for path: String) -> String? {
        let canonical = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonical, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        // VS Code treats a symlink and its target as different folders, so the
        // window must be called with exactly the path it's open with, or a second
        // one will open.
        return OpenWindows.pathAsOpened(canonical)
    }

    private static func open(absolute path: String) {
        guard let path = target(for: path) else {
            FileHandle.standardError.write(
                Data("panel: folder \(path) no longer exists, navigation canceled\n".utf8))
            return
        }

        guard let editor = Editor.preferred() else {
            // Nothing to hand the folder to. Opening it in Finder means the
            // click still does something visible instead of silently nothing.
            FileHandle.standardError.write(
                Data("panel: no VS Code-family editor installed, opening \(path) in Finder\n"
                    .utf8))
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
            return
        }

        // `<scheme>://file/…` opens the folder as a new document — the editor
        // would open ANOTHER window even when the project was already open in
        // one. The CLI shim doesn't do that: it finds the window with that
        // folder and switches to it. Verified against live windows.
        let cli = editor.appURL.appending(path: "Contents/Resources/app/bin/\(editor.cliName)")
        if FileManager.default.isExecutableFile(atPath: cli.path) {
            let process = Process()
            process.executableURL = cli
            process.arguments = [path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            if (try? process.run()) != nil {
                bringForward(editor)
                return
            }
        }

        // fallback path, in case the CLI shim is missing or fails to launch
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        guard let url = URL(string: "\(editor.urlScheme)://file/\(encoded)") else { return }
        NSWorkspace.shared.open(url)
    }

    private static func bringForward(_ editor: Editor) {
        let running = NSRunningApplication.runningApplications(
            withBundleIdentifier: editor.bundleID)
        running.first?.activate()
    }
}
