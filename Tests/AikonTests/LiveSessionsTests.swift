import Testing
@testable import Aikon
import Foundation

/// A project with its own config folder keeps its records there, while its
/// transcripts reach the shared folder through a link (upjob, 01.12).
@Test func recordsAreReadFromEveryConfigFolderSharingTheTranscripts() throws {
    let home = FileManager.default.temporaryDirectory.appending(path: "live-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    let fm = FileManager.default
    let main = home.appending(path: ".claude")
    try fm.createDirectory(at: main.appending(path: "projects"), withIntermediateDirectories: true)
    let other = home.appending(path: ".claude-upjob")
    try fm.createDirectory(at: other, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: other.appending(path: "projects"), withDestinationURL: main.appending(path: "projects"))
    // A config folder with transcripts of its own is someone else's sessions.
    let unrelated = home.appending(path: ".claude-work")
    try fm.createDirectory(at: unrelated.appending(path: "projects"), withIntermediateDirectories: true)

    let folders = LiveSessions.recordFolders(projectsRoot: main.appending(path: "projects"), home: home)
        .map { $0.standardizedFileURL.path }
    #expect(folders == [main, other].map { $0.appending(path: "sessions").standardizedFileURL.path })
}
