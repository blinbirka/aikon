import Foundation

enum ServerClientError: Error, Equatable {
    case busy
    case invalidHost
    case failed
}

/// The only door to the server: at most one ssh process at a time. A poll that
/// finds the door taken gives up at once (the next tick tries again); a delete
/// waits its turn, because the user asked for it.
actor ServerClient {
    static let timeout: TimeInterval = 20

    private let runner: SSHRunning
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(runner: SSHRunning = ProcessSSHRunner()) { self.runner = runner }

    func fetchDump(host: String) async -> Result<String, ServerClientError> {
        guard ServerCommand.isValidHost(host) else { return .failure(.invalidHost) }
        guard !busy else { return .failure(.busy) }
        busy = true
        defer { release() }
        do {
            return .success(try await runner.run(host: host, script: ServerDump.script, timeout: Self.timeout))
        } catch { return .failure(.failed) }
    }

    /// True when the file is gone from the server (or was not there).
    func deleteQueueEntry(host: String, id: String) async -> Bool {
        guard ServerCommand.isValidHost(host), let script = ServerCommand.removeEntryScript(id: id) else { return false }
        await acquire()
        defer { release() }
        return (try? await runner.run(host: host, script: script, timeout: Self.timeout)) != nil
    }

    private func acquire() async {
        if !busy { busy = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }
}
