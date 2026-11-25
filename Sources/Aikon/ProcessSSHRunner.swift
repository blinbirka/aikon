import Foundation

/// The real runner: `/usr/bin/ssh` with the script on stdin, so nothing needs
/// quoting. It never prompts (BatchMode) and is killed when it overruns.
struct ProcessSSHRunner: SSHRunning {
    private final class Box: @unchecked Sendable {
        let process = Process()
        var timedOut = false
        let lock = NSLock()
    }

    func run(host: String, script: String, timeout: TimeInterval) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                cont.resume(with: Result { try Self.runBlocking(host: host, script: script, timeout: timeout) })
            }
        }
    }

    private static func runBlocking(host: String, script: String, timeout: TimeInterval) throws -> String {
        let box = Box()
        let p = box.process
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        p.arguments = ServerCommand.sshArguments(host: host)
        let input = Pipe(), output = Pipe()
        p.standardInput = input
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { throw SSHRunError.launchFailed }

        // Terminate first, then force-kill: a hung connection can ignore SIGTERM.
        let killer = DispatchWorkItem {
            box.lock.lock(); box.timedOut = true; box.lock.unlock()
            p.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

        // Feed stdin from another thread so a full pipe in either direction
        // cannot deadlock us.
        DispatchQueue.global().async {
            try? input.fileHandleForWriting.write(contentsOf: Data(script.utf8))
            try? input.fileHandleForWriting.close()
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()

        box.lock.lock(); let timedOut = box.timedOut; box.lock.unlock()
        if timedOut { throw SSHRunError.timedOut }
        guard p.terminationStatus == 0 else { throw SSHRunError.exitStatus(p.terminationStatus) }
        return String(decoding: data, as: UTF8.self)
    }
}
