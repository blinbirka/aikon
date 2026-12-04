import Testing
@testable import Aikon
import Foundation
import AppKit
import SwiftUI

// The menu lives in a popover hanging off the menu bar. A popover taller than
// the screen is cut off, and with no scrolling the bottom of the menu
// (Settings, Quit) could not be reached at all.

@MainActor
struct MenuViewTests {
    @Test func aLongMenuStaysInsideTheScreen() throws {
        let box = FileManager.default.temporaryDirectory.appendingPathComponent("aikon-menu-\(UUID())")
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: box) }
        let saved = (TranscriptIndex.root, StateReader.dir, ReviewQueue.dir, LimitsReader.file,
                     OpenWindows.isVSCodeRunning, MenuView.availableHeight)
        TranscriptIndex.root = box.appendingPathComponent("projects")
        StateReader.dir = box.appendingPathComponent("state")
        ReviewQueue.dir = box.appendingPathComponent("rq")
        LimitsReader.file = box.appendingPathComponent("limits")
        OpenWindows.isVSCodeRunning = { false }
        OpenWindows.forgetCache()
        MenuView.availableHeight = { 600 }
        defer {
            (TranscriptIndex.root, StateReader.dir, ReviewQueue.dir, LimitsReader.file,
             OpenWindows.isVSCodeRunning, MenuView.availableHeight) = saved
            OpenWindows.forgetCache()
        }
        let store = ConfigStore(fileURL: box.appendingPathComponent("config.json"),
                                openFolders: { [] }, sessionFolders: { [] })
        store.setCheckForUpdates(false)
        for i in 0..<80 {
            store.upsertProject(ProjectConfig(path: "/Users/me/Projects/p\(i)", name: "Project \(i)", emoji: "🟢", pinned: true))
        }
        let model = PanelModel(configStore: store, defaults: InMemoryUnreadStore(),
                               macProjects: { ("/Users/me/Projects", []) }, startRefreshing: false)
        model.refresh()
        #expect(model.pinnedProjects.count == 80)

        let host = NSHostingView(rootView: MenuView(model: model))
        let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 300, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        // No awaiting here: the statics above are shared with other suites,
        // and a suspension would let one of them swap them mid-test.
        for _ in 0..<3 { host.layoutSubtreeIfNeeded() }
        let height = host.fittingSize.height
        #expect(height > 200, "the menu collapsed to \(height) pt")
        #expect(height <= 600, "the menu is \(height) pt tall on a 600 pt screen")
    }

    // The height used to be measured after the menu was shown and fed back,
    // so a menu whose rows changed while it was closed opened at the old height
    // and jumped. The very first measurement has to be the right one.
    @Test func aShortMenuKnowsItsHeightOnTheFirstMeasurement() throws {
        let box = FileManager.default.temporaryDirectory.appendingPathComponent("aikon-menu-\(UUID())")
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: box) }
        let saved = (TranscriptIndex.root, StateReader.dir, ReviewQueue.dir, LimitsReader.file,
                     OpenWindows.isVSCodeRunning, MenuView.availableHeight)
        TranscriptIndex.root = box.appendingPathComponent("projects")
        StateReader.dir = box.appendingPathComponent("state")
        ReviewQueue.dir = box.appendingPathComponent("rq")
        LimitsReader.file = box.appendingPathComponent("limits")
        OpenWindows.isVSCodeRunning = { false }
        OpenWindows.forgetCache()
        MenuView.availableHeight = { 900 }
        defer {
            (TranscriptIndex.root, StateReader.dir, ReviewQueue.dir, LimitsReader.file,
             OpenWindows.isVSCodeRunning, MenuView.availableHeight) = saved
            OpenWindows.forgetCache()
        }
        let store = ConfigStore(fileURL: box.appendingPathComponent("config.json"),
                                openFolders: { [] }, sessionFolders: { [] })
        store.setCheckForUpdates(false)
        for i in 0..<4 {
            store.upsertProject(ProjectConfig(path: "/Users/me/Projects/p\(i)", name: "Project \(i)", emoji: "🟢", pinned: true))
        }
        let model = PanelModel(configStore: store, defaults: InMemoryUnreadStore(),
                               macProjects: { ("/Users/me/Projects", []) }, startRefreshing: false)
        model.refresh()

        let natural = NSHostingView(rootView: MenuView(model: model, scrolls: false)).fittingSize.height
        let first = NSHostingView(rootView: MenuView(model: model)).fittingSize.height
        #expect(abs(first - natural) < 1, "opened at \(first) pt, its rows need \(natural) pt")
    }
}
