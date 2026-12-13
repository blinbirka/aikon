import Testing
@testable import Aikon
import Foundation

/// An editor's Application Support folder in miniature: `workspaceStorage`
/// entries naming folders, and launch log folders with window logs.
private struct FakeEditor {
    let root = FileManager.default.temporaryDirectory.appending(path: "editor support \(UUID())")

    /// Returns the storage folder path the way the extension host logs it.
    func storage(_ hash: String, folder: String) -> String {
        let dir = root.appending(path: "User/workspaceStorage/\(hash)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let json = #"{"folder": "\#(URL(fileURLWithPath: folder).absoluteString)"}"#
        try? Data(json.utf8).write(to: dir.appending(path: "workspace.json"))
        return dir.path
    }

    func window(_ id: Int, launch: String, lines: [String]) {
        let dir = root.appending(path: "logs/\(launch)/window\(id)/exthost")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? Data(lines.joined(separator: "\n").utf8).write(to: dir.appending(path: "exthost.log"))
    }

    func emptyLaunch(_ launch: String) {
        try? FileManager.default.createDirectory(
            at: root.appending(path: "logs/\(launch)"), withIntermediateDirectories: true)
    }

    static func lock(_ stamp: String, _ storage: String) -> String {
        "\(stamp) [info] Skipping acquiring lock for \(storage)."
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

@Test func windowLogNamesTheFolderItHolds() {
    let editor = FakeEditor()
    defer { editor.remove() }
    let jezik = editor.storage("aaa", folder: "/Users/example/Projects/jezik")
    let aikon = editor.storage("bbb", folder: "/Users/example/Projects/aikon")
    editor.window(14, launch: "20261205T113930", lines: [
        "2026-12-13 11:35:17.192 [info] Extension host with pid 1 started",
        FakeEditor.lock("2026-12-13 11:35:17.192", jezik),
    ])
    editor.window(15, launch: "20261205T113930", lines: [FakeEditor.lock("2026-12-13 11:44:57.110", aikon)])
    let entries = EditorWindowIDs.windows(appSupport: editor.root)
    #expect(EditorWindowIDs.newest(for: "/Users/example/Projects/jezik", in: entries) == 14)
    #expect(EditorWindowIDs.newest(for: "/Users/example/Projects/aikon", in: entries) == 15)
    #expect(EditorWindowIDs.newest(for: "/Users/example/Projects/other", in: entries) == nil)
}

@Test func emptyLaunchFolderFromTheShimIsSkipped() {
    // every `code` call leaves a newer launch folder with no windows in it
    let editor = FakeEditor()
    defer { editor.remove() }
    let jezik = editor.storage("aaa", folder: "/Users/example/Projects/jezik")
    editor.window(3, launch: "20261205T113930", lines: [FakeEditor.lock("2026-12-05 11:40:00.000", jezik)])
    editor.emptyLaunch("20261213T114613")
    let entries = EditorWindowIDs.windows(appSupport: editor.root)
    #expect(EditorWindowIDs.newest(for: "/Users/example/Projects/jezik", in: entries) == 3)
}

@Test func onlyTheNewestLaunchCounts() {
    // window numbers start over with every launch of the editor
    let editor = FakeEditor()
    defer { editor.remove() }
    let jezik = editor.storage("aaa", folder: "/Users/example/Projects/jezik")
    editor.window(9, launch: "20261101T090000", lines: [FakeEditor.lock("2026-11-01 09:00:00.000", jezik)])
    editor.window(2, launch: "20261205T113930", lines: [FakeEditor.lock("2026-12-05 11:40:00.000", jezik)])
    let entries = EditorWindowIDs.windows(appSupport: editor.root)
    #expect(entries.map(\.id) == [2])
}

@Test func latestLockWinsOverClosedWindowsOfTheSameFolder() {
    // a launch keeps the logs of closed windows: jezik was in 1 and 10, now in 14
    let editor = FakeEditor()
    defer { editor.remove() }
    let jezik = editor.storage("aaa", folder: "/Users/example/Projects/jezik")
    editor.window(1, launch: "L", lines: [FakeEditor.lock("2026-12-05 11:39:31.000", jezik)])
    editor.window(14, launch: "L", lines: [FakeEditor.lock("2026-12-13 11:42:07.283", jezik)])
    editor.window(10, launch: "L", lines: [FakeEditor.lock("2026-12-10 12:07:03.000", jezik)])
    let entries = EditorWindowIDs.windows(appSupport: editor.root)
    #expect(EditorWindowIDs.newest(for: "/Users/example/Projects/jezik", in: entries) == 14)
}

@Test func windowThatOpenedAnotherFolderInPlaceCountsByItsLastLine() {
    let editor = FakeEditor()
    defer { editor.remove() }
    let jezik = editor.storage("aaa", folder: "/Users/example/Projects/jezik")
    let aikon = editor.storage("bbb", folder: "/Users/example/Projects/aikon")
    editor.window(4, launch: "L", lines: [
        FakeEditor.lock("2026-12-13 10:00:00.000", jezik),
        FakeEditor.lock("2026-12-13 11:00:00.000", aikon),
    ])
    let entries = EditorWindowIDs.windows(appSupport: editor.root)
    #expect(EditorWindowIDs.newest(for: "/Users/example/Projects/aikon", in: entries) == 4)
    #expect(EditorWindowIDs.newest(for: "/Users/example/Projects/jezik", in: entries) == nil)
}

@Test func aFolderOpeningNowIsFoundOnlyInItsNewWindow() {
    // before the click jezik had a closed window 10; the new window is 16
    let old = EditorWindowIDs.Entry(id: 10, stamp: "2026-12-10 12:07:03.000", folder: "/p/jezik")
    let new = EditorWindowIDs.Entry(id: 16, stamp: "2026-12-13 12:00:00.000", folder: "/p/jezik")
    #expect(EditorWindowIDs.newest(for: "/p/jezik", in: [old], excluding: [old]) == nil)
    #expect(EditorWindowIDs.newest(for: "/p/jezik", in: [old, new], excluding: [old]) == 16)
}

@Test func remoteWindowHasNoLocalFolder() {
    let editor = FakeEditor()
    defer { editor.remove() }
    let dir = editor.root.appending(path: "User/workspaceStorage/ccc")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try? Data(#"{"folder": "vscode-remote://ssh-remote%2Bserver/home/anya/x"}"#.utf8)
        .write(to: dir.appending(path: "workspace.json"))
    #expect(EditorWindowIDs.workspaceFolder(storage: dir) == nil)
}

@Test func lockLineWithSpacesInThePathIsReadWhole() {
    let line = "2026-12-13 11:44:57.110 [info] Skipping acquiring lock for "
        + "/Users/example/Library/Application Support/Code/User/workspaceStorage/a2b6."
    let lock = EditorWindowIDs.lastLock(in: "noise\n" + line + "\nmore noise")
    #expect(lock?.stamp == "2026-12-13 11:44:57.110")
    #expect(lock?.storage == "/Users/example/Library/Application Support/Code/User/workspaceStorage/a2b6")
}

@Test func sessionURLCanBePinnedToAWindow() {
    #expect(Opener.sessionURL(id: "abc", windowID: 14)?.absoluteString
        == "vscode://anthropic.claude-code/open?session=abc&windowId=14")
    #expect(Opener.sessionURL(id: "abc")?.absoluteString
        == "vscode://anthropic.claude-code/open?session=abc")
}
