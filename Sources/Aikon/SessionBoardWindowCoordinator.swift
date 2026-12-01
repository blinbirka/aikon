import SwiftUI
import AppKit
import CoreGraphics

extension Notification.Name {
    /// Posted by the menu's "Sessions window" row, handled by
    /// `SessionBoardWindowCoordinator`.
    static let aikonOpenBoard = Notification.Name("aikonOpenBoard")
}

/// The 7" touch display the board is made for: any external display that
/// isn't the Lenovo monitor. The 7" reports a different maker's number
/// depending on how it is plugged in (10832 one day, 38454 the next), so it
/// is recognised by what it isn't (her call, 01.12).
enum TouchScreen {
    /// Lenovo L27e-30, the big monitor.
    static let lenovo: UInt32 = 12462

    struct Display: Equatable {
        let vendor: UInt32
        let builtIn: Bool
    }

    static func find(in screens: [NSScreen] = NSScreen.screens) -> NSScreen? {
        firstIndex(in: screens.map(display(of:))).map { screens[$0] }
    }

    static func firstIndex(in displays: [Display?]) -> Int? {
        displays.firstIndex { $0.map { !$0.builtIn && $0.vendor != lenovo } ?? false }
    }

    private static func display(of screen: NSScreen) -> Display? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { return nil }
        let id = CGDirectDisplayID(number.uint32Value)
        return Display(vendor: CGDisplayVendorNumber(id), builtIn: CGDisplayIsBuiltin(id) != 0)
    }
}

/// Back to a menu-bar-only app once none of Aikon's own windows is left.
/// Each window coordinator used to flip to `.accessory` on its own close,
/// which with two windows would drop the Dock icon the other still needs.
enum AppActivation {
    @MainActor
    static func windowWillClose(_ closing: NSWindow) {
        let othersOpen = NSApp.windows.contains {
            $0 !== closing && $0.isVisible && $0.styleMask.contains(.titled)
        }
        if !othersOpen { NSApp.setActivationPolicy(.accessory) }
    }
}

/// Takes the first click even while the window is in the background. Every
/// tap opens VS Code, which leaves this window inactive; without this the
/// next tap would only bring the board forward and she'd have to tap twice.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The board as the window shows it, sized by the window.
struct SessionBoardWindowView: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        GeometryReader { geo in
            SessionBoardView(items: BoardItem.items(from: model), size: geo.size,
                             offlineLine: model.serverStatus.offlineLine(),
                             onOpen: { model.open($0) })
        }
    }
}

/// Owns the "Sessions" window. On the touch display it goes full screen, so
/// macOS gives it a desktop of its own to swipe to.
@MainActor
final class SessionBoardWindowCoordinator: NSObject, NSWindowDelegate {
    private let panel: PanelModel
    private var window: NSWindow?
    private var observer: NSObjectProtocol?
    /// Set between asking for full screen and getting there. A second tap on
    /// the menu row in that gap would otherwise toggle it straight back out.
    private var enteringFullScreen = false

    init(panel: PanelModel) {
        self.panel = panel
        super.init()
        observer = NotificationCenter.default.addObserver(
            forName: .aikonOpenBoard, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.show(on: TouchScreen.find()) }
        }
    }

    /// Full screen on `screen` when given; otherwise a plain window wherever
    /// it was last.
    func show(on screen: NSScreen?) {
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.setActivationPolicy(.regular)
        let isFull = window.styleMask.contains(.fullScreen)
        if let screen, !isFull {
            window.setFrame(screen.visibleFrame, display: false)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if screen != nil, !isFull, !enteringFullScreen {
            enteringFullScreen = true
            // Full screen needs the window on screen first; one turn of the
            // run loop gets it there.
            DispatchQueue.main.async { window.toggleFullScreen(nil) }
        }
    }

    func windowDidEnterFullScreen(_ notification: Notification) { enteringFullScreen = false }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { enteringFullScreen = false }

    func windowWillClose(_ notification: Notification) {
        enteringFullScreen = false
        guard let window = notification.object as? NSWindow else { return }
        AppActivation.windowWillClose(window)
    }

    private func makeWindow() -> NSWindow {
        // The touch display's own size; full screen there takes whatever
        // macOS gives it (1024×576 when it scales the panel).
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1024, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.contentView = FirstClickHostingView(rootView: SessionBoardWindowView(model: panel))
        window.title = L.string("board.window.title")
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.minSize = NSSize(width: 640, height: 400)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }
}
