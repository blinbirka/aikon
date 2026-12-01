import Foundation

/// How three sources — the marker in notify/state, the .quiet sentinel, and the
/// last transcript write — collapse into a single menu row status.
/// Kept separate because this is the one place where the panel makes a
/// decision, and it needs to be testable without a filesystem.
enum StatusRules {
    /// A marker is trusted only if nothing was written to the transcript after
    /// it: notify.sh never deletes ⚠️ and ❓, and they can stick around for hours.
    /// The 10-second slack accounts for the gap between the transcript write and
    /// the hook firing.
    static let markerSlack: TimeInterval = 10

    struct Input {
        let touched: Date        // last write to the transcript
        let marker: StateFile?   // this session's freshest ⚠️ / ❓ / 🏁
        let quiet: Date?         // {uuid}.quiet sentinel
        let working: Bool?       // what the transcript tail says; nil — nothing to say
        var backgroundWork = false  // launched in the background, not reported back yet
    }

    /// nil means "there is no session": the transcript had no Claude entries at
    /// all. Such files do occur — a window opened, a prompt was written, no reply
    /// ever came — and they used to show up as "working" for hours.
    static func decide(_ input: Input) -> (status: SessionStatus, since: Date)? {
        var marker = input.marker
        // Claude Code sends idle_prompt when a finished turn has sat a minute
        // without input, and the hook files it as ❓. It is a reminder, not a
        // question: on 01.12 jezik showed "needs answer" 76 s after its turn
        // ended, while its agent was still checking the work. A real question
        // (Elicitation, agent_needs_input) comes mid-turn, so a ❓ written after
        // the turn's end (.quiet, written with 🏁) with the turn not resumed
        // counts as that end.
        if let m = marker, m.status == .needsAnswer, let end = input.quiet, m.at > end,
           input.working != .some(true) {
            marker = StateFile(uuid: m.uuid, status: .finished, at: end)
        }
        if let marker,
           marker.at.addingTimeInterval(markerSlack) >= input.touched {
            // 🏁 fires at the end of every turn, including one that has just
            // launched background work, and one a Stop hook sends straight
            // back to work: the hook's feedback lands as a user entry, and
            // Claude can think for half a minute before writing again. In two
            // days of real sessions that happened 246 times, and the menu
            // flipped to "done" and back. So 🏁 has to agree with the
            // transcript. ⚠️ and ❓ still win: they need her.
            if marker.status == .finished,
               input.backgroundWork || input.working == .some(true) {
                return (.working, input.touched)
            }
            return (marker.status, marker.at)
        }
        // Spelled `.some`/`.none` rather than `true`/`false`/`nil`: Swift 6.3
        // accepts the short form as exhaustive, Swift 6.1 does not, and the
        // short form made the package impossible to build on Xcode 16.
        switch input.working {
        case .some(true):
            return (.working, input.touched)
        case .some(false) where input.backgroundWork:
            return (.working, input.touched)
        case .some(false):
            // The sentinel can be left over from a previous turn if its process
            // was killed. It shows the correct end time only when it isn't older
            // than the last transcript write — a stale .quiet can lag hours
            // behind the actual last activity.
            let since = (input.quiet.map { $0 >= input.touched ? $0 : input.touched })
                ?? input.touched
            return (.finished, since)
        case .none:
            return nil
        }
    }
}
