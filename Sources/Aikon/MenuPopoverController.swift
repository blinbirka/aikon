import AppKit
import SwiftUI

/// Hosts the menu inside the status item's popover and lets the popover's
/// window show on whatever desktop is in front — another app's full-screen
/// space included.
///
/// While the sessions window or Settings is open Aikon is a regular app with a
/// Dock icon (`AppActivation`). A regular app's windows stay off another app's
/// full-screen space unless they say otherwise, so clicking the menu bar icon
/// over a full-screen VS Code did nothing at all. As a menu bar accessory the
/// system had been letting the popover through on its own, which is why this
/// only appeared once the sessions window arrived.
///
/// Set in `viewWillAppear`, because the popover makes its window on every
/// show and the behaviour has to be in place before the window is ordered in.
final class MenuPopoverController<Content: View>: NSHostingController<Content> {
    static var spaceBehaviour: NSWindow.CollectionBehavior {
        [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        view.window?.collectionBehavior.formUnion(Self.spaceBehaviour)
    }
}
