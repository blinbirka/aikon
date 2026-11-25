import Foundation

/// Runs a shell script on the server and returns what it printed. A protocol so
/// tests can answer without touching the network.
protocol SSHRunning: Sendable {
    func run(host: String, script: String, timeout: TimeInterval) async throws -> String
}

enum SSHRunError: Error, Equatable {
    case launchFailed
    case timedOut
    case exitStatus(Int32)
}
