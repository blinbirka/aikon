import Testing
@testable import Aikon
import AppKit
import SwiftUI

// With the sessions window open Aikon is a regular app, and the menu would not
// open over another app's full-screen space. The popover's window has to be
// allowed onto every space, full-screen ones included, by the time it shows.

@Test @MainActor
func theMenuWindowMayShowOnAFullScreenSpace() {
    let controller = MenuPopoverController(rootView: Text("menu"))
    let window = NSWindow(contentViewController: controller)
    controller.viewWillAppear()
    #expect(window.collectionBehavior.contains(.fullScreenAuxiliary))
    #expect(window.collectionBehavior.contains(.canJoinAllSpaces))
}
