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
    /// `windowID` pins the URL to one editor window (`EditorWindowIDs`).
    nonisolated static func sessionURL(id: String, windowID: Int? = nil) -> URL? {
        let allowed = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard !id.isEmpty,
              let encoded = id.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        let window = windowID.map { "&windowId=\($0)" } ?? ""
        return URL(string: "vscode://anthropic.claude-code/open?session=\(encoded)\(window)")
    }

    /// How long to wait for a window that is still opening to log its number.
    /// A cold window takes a few seconds; past this the URL goes unpinned.
    static let newWindowWait: Duration = .seconds(8)

    /// Brings the folder's window forward, then asks the extension for the
    /// session. Unpinned, the URL goes to whichever VS Code window last had
    /// focus, and the `code` shim switches windows asynchronously, so it could
    /// land in the previous window and fail there; so the URL names the folder's
    /// window. A folder that is not open yet gets a new window: its number is
    /// picked up once it shows in the logs. With no number at all, the old
    /// short delay is all there is.
    static func revealSession(path: String, sessionID: String?) {
        guard let sessionID, let plain = sessionURL(id: sessionID) else { reveal(path: path); return }
        guard let editor = Editor.preferred() else { reveal(path: path); return }
        let appSupport = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/\(editor.storageFolderName)")
        let folder = EditorWindowIDs.canonical(path)
        let isOpen = OpenWindows.folders().contains(folder)
        let before = EditorWindowIDs.windows(appSupport: appSupport)
        reveal(path: path)

        if isOpen {
            let id = EditorWindowIDs.newest(for: folder, in: before)
            let url = id.flatMap { sessionURL(id: sessionID, windowID: $0) } ?? plain
            DispatchQueue.main.asyncAfter(deadline: .now() + (id == nil ? 0.6 : 0)) {
                NSWorkspace.shared.open(url)
            }
            return
        }
        let known = Set(before)
        Task { @MainActor in
            let deadline = ContinuousClock.now + newWindowWait
            var id: Int?
            while id == nil, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(300))
                let now = await Task.detached { EditorWindowIDs.windows(appSupport: appSupport) }.value
                id = EditorWindowIDs.newest(for: folder, in: now, excluding: known)
            }
            NSWorkspace.shared.open(id.flatMap { sessionURL(id: sessionID, windowID: $0) } ?? plain)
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
