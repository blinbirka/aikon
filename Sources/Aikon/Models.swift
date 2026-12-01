import Foundation

enum SessionStatus: Equatable {
    case needsPermission   // ⚠️
    case needsAnswer       // ❓
    case finished          // 🏁
    case working

    var words: String {
        switch self {
        case .needsPermission: L.string("status.needsPermission")
        case .needsAnswer:     L.string("status.needsAnswer")
        case .finished:        L.string("status.finished")
        case .working:         L.string("status.working")
        }
    }

    var waitsForHer: Bool { self == .needsPermission || self == .needsAnswer }

    /// How urgent the status is — used to pick what to show when one folder
    /// has several transcripts.
    var urgency: Int {
        switch self {
        case .needsPermission, .needsAnswer: 3
        case .finished:                      2
        case .working:                       1
        }
    }
}

struct Session: Identifiable, Equatable {
    let id: String          // uuid
    let path: String        // working folder
    let status: SessionStatus
    let since: Date         // when it entered this status
    let touched: Date       // when the transcript was last written to
    var project: Project?
    var branch: String?
    /// Finished, and the session said it needs nothing from her.
    var nothingForYou = false
    /// Which machine runs it. For a server session in a paired project `path`
    /// is the Mac folder (so both machines' sessions sit under one project);
    /// `serverPath` is where it really runs.
    var place: Place = .mac
    var serverPath: String?
    /// The same project's session on the other machine, when there is one.
    var other: PlaceStatus?
    /// The VS Code tab name; only the session board shows it.
    var title: String?
}
