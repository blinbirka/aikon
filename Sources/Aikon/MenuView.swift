import SwiftUI
import AppKit

/// Project glyph: custom image if there is one, otherwise the emoji from the table.
struct ProjectGlyph: View {
    let project: Project?

    var body: some View {
        if let image = ProjectIcon.image(for: project?.iconPath) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: 19, height: 19)
                .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
        } else {
            Text(project?.emoji ?? ProjectMatching.defaultEmoji)
                .font(.system(size: 16))
                .frame(width: 19, height: 19)
        }
    }
}

struct MenuView: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let blocks = nonEmptyBlocks
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                if index > 0 {
                    Divider().padding(.vertical, 5).padding(.horizontal, 8)
                }
                block
            }
        }
        .padding(5)
        .frame(width: 300)
    }

    private var nonEmptyBlocks: [AnyView] {
        var out: [AnyView] = []
        func add(_ view: some View) { out.append(AnyView(view)) }

        if !model.queued.isEmpty       { add(queueSection(model.queued)) }
        if !model.waiting.isEmpty      { add(sessions(model.waiting)) }
        if !model.finished.isEmpty     { add(sessions(model.finished)) }
        if !model.working.isEmpty      { add(sessions(model.working)) }
        if !model.idleProjects.isEmpty { add(projects(model.idleProjects)) }
        // Pinned projects close the menu, and only the quiet ones: a pinned
        // project with a live session is already in a group above.
        if !model.pinnedProjects.isEmpty { add(pinned(model.pinnedProjects)) }
        if let limits = model.limits   { add(LimitsBlock(limits: limits)) }
        if out.isEmpty                 { add(emptyState()) }
        add(footer())
        return out
    }

    /// The menu with nothing in it at all. Without this block a fresh install
    /// opens on Settings… and Quit alone, which reads as broken rather than as
    /// empty — and says nothing about the one setup step that may be missing.
    ///
    /// The mark is Aikon's own, not Claude's: pointing at compatibility with
    /// someone else's logo is a trademark question this app doesn't need to
    /// open, and the body text already names Claude Code in words.
    private func emptyState() -> some View {
        VStack(spacing: 0) {
            BrandMark(size: 40, cornerRadius: Theme.Radius.lg, markSize: 17)

            Text(L.string("menu.empty.title"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, Theme.Spacing.md)

            Text(L.string("menu.empty.body"))
                .font(.system(size: 12))
                .foregroundStyle(Theme.textDim)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Theme.Spacing.xs)

            if model.needsHookSetup {
                Button {
                    NotificationCenter.default.post(name: .aikonClosePanel, object: nil)
                    NotificationCenter.default.post(name: .aikonOpenSettings, object: nil)
                } label: {
                    Text(L.string("menu.empty.installHook"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
                .padding(.top, Theme.Spacing.md)
            }

            // A footnote to the empty state, not a section of its own: no
            // divider above it, and dimmer than the sentence it sits under.
            // It answers "will it see my editor?" without a trip to Settings.
            Text(L.string("menu.empty.editors"))
                .font(.system(size: 11))
                .foregroundStyle(Theme.textFaint)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Theme.Spacing.lg)
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.top, Theme.Spacing.xl)
        .padding(.bottom, Theme.Spacing.lg)
        .frame(maxWidth: .infinity)
    }

    /// Settings… and Quit always sit at the very bottom, regardless of
    /// what else the menu is showing right now.
    private func footer() -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let version = model.availableUpdate {
                Button {
                    NotificationCenter.default.post(name: .aikonClosePanel, object: nil)
                    NSWorkspace.shared.open(UpdateChecker.releasePageURL)
                } label: {
                    Text(L.format("menu.updateAvailable", version))
                        .font(.system(size: 13))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(FooterRowStyle())
            }

            Button {
                NotificationCenter.default.post(name: .aikonClosePanel, object: nil)
                NotificationCenter.default.post(name: .aikonOpenSettings, object: nil)
            } label: {
                Text(L.string("menu.settings"))
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(FooterRowStyle())
            .keyboardShortcut(",", modifiers: .command)

            Button {
                NSApp.terminate(nil)
            } label: {
                Text(L.string("menu.quit"))
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(FooterRowStyle())
        }
    }

    /// Pinned projects close the menu, below everything that's actually
    /// happening. Only the quiet ones land here: a pinned project with a live
    /// session is already in a group above and must not be listed twice. No pin
    /// glyph on the row itself — the group they're in already says it.
    private func pinned(_ list: [Project]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L.string("pinned.title"))
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .opacity(0.42)
                .padding(.horizontal, 7)
                .padding(.bottom, 2)
            ForEach(list, id: \.path) { ProjectRow(project: $0) }
        }
    }

    /// Same small header style as "Pinned" and "Usage"; only the queue has one
    /// among the session groups, since it is the one group that is not by status.
    private func queueSection(_ list: [QueueGroup]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L.string("queue.title"))
                .textCase(.uppercase)
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .opacity(0.42)
                .padding(.horizontal, 7)
                .padding(.bottom, 2)
            ForEach(list) { group in
                QueueFolderRow(group: group)
                ForEach(group.entries, id: \.stableKey) { entry in
                    QueueSessionRow(entry: entry,
                                    onReviewed: { model.markReviewed(entry) },
                                    onOpen: {
                                        Opener.revealSession(path: group.path,
                                                             sessionID: entry.sessionID)
                                    })
                }
            }
        }
    }

    private func sessions(_ list: [Session]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(list) { session in
                SessionRow(session: session,
                           unread: model.isUnread(session),
                           onOpen: {
                               model.markSeen(session)
                               Opener.reveal(path: session.path)
                           })
            }
        }
    }

    private func projects(_ list: [Project]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(list, id: \.path) { ProjectRow(project: $0) }
        }
    }
}

/// Shared row background: hover, rounded corners, click.
private struct RowSkin: ViewModifier {
    let onClick: () -> Void
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .padding(.vertical, 5)
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(hovered ? Color.accentColor : Color.clear)
            )
            .foregroundStyle(hovered ? Color.white : Color.primary)
            .environment(\.rowHighlighted, hovered)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .onTapGesture(perform: onClick)
    }
}

/// Lets marks inside a row switch to white on the blue hover fill, where
/// secondary grey and orange both drop below a readable contrast.
private struct RowHighlightedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var rowHighlighted: Bool {
        get { self[RowHighlightedKey.self] }
        set { self[RowHighlightedKey.self] = newValue }
    }
}

/// Same look as `RowSkin` (hover highlight, rounded corners) for the footer's
/// real buttons, without `RowSkin`'s tap gesture racing the button's action.
///
/// A button style, not a modifier wrapped around the button: from outside,
/// the padding and highlight belonged to the row but not to the button, so
/// the whole row lit up on hover while only a click on the text itself did
/// anything. Inside the style they are part of what the button hit-tests.
private struct FooterRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FooterRow(label: configuration.label)
    }

    private struct FooterRow: View {
        let label: ButtonStyleConfiguration.Label
        @State private var hovered = false

        var body: some View {
            label
                .padding(.vertical, 5)
                .padding(.horizontal, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(hovered ? Color.accentColor : Color.clear)
                )
                .foregroundStyle(hovered ? Color.white : Color.primary)
                .contentShape(Rectangle())
                .onHover { hovered = $0 }
        }
    }
}

struct SessionRow: View {
    let session: Session
    let unread: Bool
    let onOpen: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            Image(systemName: session.status.symbolName)
                .font(.system(size: session.status == .working ? 7 : 13))
                .foregroundStyle(session.status.symbolColor)
                .opacity(session.status == .working ? 0.75 : 1)
                .frame(width: 20)

            ProjectGlyph(project: session.project)

            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(session.project?.name
                         ?? URL(fileURLWithPath: session.path).lastPathComponent)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if let branch = session.branch {
                        Text("· \(branch)")
                            .font(.system(size: 12))
                            .opacity(0.62)
                            .lineLimit(1)
                    }
                }
                Text(statusLine)
                    .font(.system(size: 11))
                    .opacity(0.62)
                    .monospacedDigit()
            }

            Spacer(minLength: 4)

            // Done, but not opened yet — like an unread letter.
            if unread {
                Circle()
                    .fill(Color.themed(light: 0x1c6cf0, dark: 0x4f9bff))
                    .frame(width: 7, height: 7)
            }
        }
        .modifier(RowSkin(onClick: onOpen))
    }

    /// "Done · nothing for you · 1 h" keeps the age and still fits one line in
    /// the 300 pt menu in Russian, the longer locale.
    private var statusLine: String {
        let age = Age.words(since: session.since)
        return session.nothingForYou
            ? "\(session.status.words) · \(L.string("status.nothingForYou")) · \(age)"
            : "\(session.status.words) · \(age)"
    }
}

/// The folder line of a queue group: icon, name, and the mark of its most
/// urgent session. No checkmark — "Reviewed" belongs to a session, not a folder.
private struct QueueFolderRow: View {
    let group: QueueGroup

    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            if let status = group.liveStatus {
                // Same symbol, size and column as `SessionRow`.
                Image(systemName: status.symbolName)
                    .font(.system(size: status == .working ? 7 : 13))
                    .foregroundStyle(status.symbolColor)
                    .opacity(status == .working ? 0.75 : 1)
                    .frame(width: 20)
            } else {
                Color.clear.frame(width: 20, height: 19)
            }
            ProjectGlyph(project: group.project)
            Text(group.project.name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 4)
            // Same 16 x 16 box as the session rows' mark column, so the
            // icons line up vertically.
            PriorityMark(priority: group.priority)
                .frame(width: 16, height: 16)
        }
        .modifier(RowSkin { Opener.reveal(path: group.path) })
    }
}

/// One queued session under its folder. The text starts under the folder's
/// name: status column 20 + glyph 19 + two gaps of 7 = 53 pt from the left.
private struct QueueSessionRow: View {
    let entry: ReviewEntry
    let onReviewed: () -> Void
    let onOpen: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            Color.clear.frame(width: 46, height: 1)

            VStack(alignment: .leading, spacing: 1) {
                // A step below the folder name (13 semibold): same family,
                // lighter, so the folder still reads as the parent.
                Text(entry.sessionTitle.isEmpty ? L.string("queue.session") : entry.sessionTitle)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(entry.title)
                    .font(.system(size: 11))
                    .opacity(0.62)
                    // Wraps instead of a one-line cut: a cut-off ask defeats
                    // the point of reminding her what she asked for. The queue
                    // tool caps titles at ~3 lines; the limit is only a guard
                    // for files written by hand.
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 4)

            // The button takes the mark's place while hovered, in the same
            // fixed box, so the row never changes width. A Button wins over
            // the row's tap gesture, so it does not open the window.
            ZStack {
                if hovered {
                    Button(action: onReviewed) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            // The row is highlighted blue while hovered, so
                            // the same white as the row's text (see RowSkin).
                            .foregroundStyle(Color.white)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L.string("queue.reviewed"))
                } else {
                    PriorityMark(priority: entry.priority)
                }
            }
            .frame(width: 16, height: 16)
        }
        .onHover { hovered = $0 }
        .modifier(RowSkin(onClick: onOpen))
    }
}

/// Monochrome so the queue stays quiet; only "people" is allowed colour,
/// because a deadline or someone waiting is the one thing that must stand out.
private struct PriorityMark: View {
    let priority: ReviewEntry.Priority
    @Environment(\.rowHighlighted) private var highlighted

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11))
            .foregroundStyle(highlighted ? AnyShapeStyle(Color.white)
                             : priority == .people ? AnyShapeStyle(Color.orange)
                             : AnyShapeStyle(.secondary))
            .help(L.string(helpKey))
    }

    private var symbol: String {
        switch priority {
        case .people:   "flag.fill"
        case .blocking: "hourglass"
        case .quick:    "bolt.fill"
        }
    }

    private var helpKey: String {
        switch priority {
        case .people:   "queue.people"
        case .blocking: "queue.blocking"
        case .quick:    "queue.quick"
        }
    }
}

struct ProjectRow: View {
    let project: Project

    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            // empty status column — so names line up with active rows
            Color.clear.frame(width: 20, height: 19)
            ProjectGlyph(project: project)
            Text(project.name).font(.system(size: 13)).opacity(0.62).lineLimit(1)
        }
        .modifier(RowSkin { Opener.revealProject(project) })
    }
}

struct LimitsBlock: View {
    let limits: Limits

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(L.string("limits.title"))
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .opacity(0.42)
                .padding(.bottom, -2)

            bar("limits.session", limits.fiveHourPercent, limits.fiveHourResetsAt)
            bar("limits.week", limits.sevenDayPercent, limits.sevenDayResetsAt)
        }
        .padding(.horizontal, 7)
        .padding(.top, 3)
        .padding(.bottom, 4)
    }

    private func bar(_ labelKey: String, _ percent: Int, _ resetsAt: Date?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L.string(labelKey)).font(.system(size: 12)).opacity(0.62)
                Spacer()
                Text("\(percent)%")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.14))
                    Capsule()
                        .fill(color(percent))
                        .frame(width: geo.size.width * CGFloat(min(100, max(0, percent))) / 100)
                }
            }
            .frame(height: 4)

            if let resetsAt {
                Text(L.format("limits.resetsIn", Age.words(since: Date(), now: resetsAt)))
                    .font(.system(size: 10))
                    .opacity(0.42)
                    .monospacedDigit()
            }
        }
    }

    /// Thresholds and colors match the design mockup, including separate
    /// values for light and dark mode.
    private func color(_ percent: Int) -> Color {
        if percent >= 85 { return .themed(light: 0xd8412f, dark: 0xff6b5c) }
        if percent >= 60 { return .themed(light: 0xd98b0a, dark: 0xf0b429) }
        return .themed(light: 0x1c6cf0, dark: 0x4f9bff)
    }
}

extension Color {
    /// A color that switches automatically with the system appearance.
    static func themed(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(rgb: isDark ? dark : light)
        })
    }
}

extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 0xff) / 255,
                  green:   CGFloat((rgb >> 8)  & 0xff) / 255,
                  blue:    CGFloat(rgb & 0xff) / 255,
                  alpha: 1)
    }
}
