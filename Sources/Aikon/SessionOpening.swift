import Foundation

/// Opening a session, shared by the menu and the session board so a tap on
/// the small screen lands exactly where a click in the menu would.
extension PanelModel {
    /// Opens a project where `place` says, or where a plain click goes when it
    /// is nil. The server is only ever opened while it answers.
    func open(_ targets: OpenTargets, place: Place?) {
        // A button pick is taken as is, except the server while it is down.
        let picked = place.flatMap { $0 == .server && !serverOnline ? nil : $0 }
        guard let place = picked ?? targets.clickPlace(serverOnline: serverOnline) else { return }
        switch place {
        case .mac:
            if let path = targets.macPath { Opener.reveal(path: path) }
        case .server:
            if let path = targets.serverPath {
                Opener.revealServer(host: serverStatus.host, path: path)
            }
        }
    }

    func open(_ session: Session) {
        markSeen(session)
        guard serverStatus.enabled else { Opener.reveal(path: session.path); return }
        open(targets(path: session.path, primary: session.place, serverPath: session.serverPath), place: nil)
    }

    func open(_ entry: ReviewEntry, in group: QueueGroup) {
        guard serverStatus.enabled, entry.place == .server else {
            Opener.revealSession(path: group.path, sessionID: entry.sessionID)
            return
        }
        guard serverOnline else { return }
        Opener.revealServerSession(host: serverStatus.host,
                                   path: entry.serverPath ?? group.path,
                                   sessionID: entry.sessionID)
    }

    func openFolder(of group: QueueGroup) {
        guard let first = group.entries.first else { return }
        guard serverStatus.enabled, first.place == .server else { Opener.reveal(path: group.path); return }
        guard serverOnline else { return }
        Opener.revealServer(host: serverStatus.host, path: first.serverPath ?? group.path)
    }

    /// The session itself, not just its folder: the board has a row per
    /// session, so two sessions of one project must land on different tabs.
    func openSession(_ session: Session) {
        markSeen(session)
        guard serverStatus.enabled, session.place == .server else {
            Opener.revealSession(path: session.path, sessionID: session.id)
            return
        }
        guard serverOnline else { return }
        Opener.revealServerSession(host: serverStatus.host, path: session.serverPath ?? session.path,
                                   sessionID: session.id)
    }

    func open(_ item: BoardItem) {
        switch item.target {
        case .session(let session): openSession(session)
        case .queued(let entry, let group): open(entry, in: group)
        }
    }
}
