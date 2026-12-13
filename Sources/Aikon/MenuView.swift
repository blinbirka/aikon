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
    /// Off for the README picture: `ImageRenderer` draws a `ScrollView` empty,
    /// and the picture's demo menu is short anyway.
    var scrolls = true

    /// Height of the screen area the menu may use. A popover taller than the
    /// screen is cut off with no way to reach the bottom, so the menu scrolls
    /// once its content would pass this. A seam for tests.
    static var availableHeight: () -> CGFloat = { NSScreen.main?.visibleFrame.height ?? 800 }
    /// The popover's arrow and frame, plus a little air under the menu.
    private static let popoverChrome: CGFloat = 40

    var body: some View {
        let blocks = nonEmptyBlocks
        if !scrolls {
            stack(blocks).padding(5).frame(width: 300)
        } else {
            scrollingBody(blocks)
        }
    }

    private func scrollingBody(_ blocks: [AnyView]) -> some View {
        let list = Array(blocks.dropLast())
        return MenuColumn(limit: Self.availableHeight() - Self.popoverChrome) {
            ScrollView(.vertical) {
                stack(list)
                    .padding([.horizontal, .top], 5)
            }
            .scrollIndicators(.automatic)
            VStack(alignment: .leading, spacing: 0) {
                Divider().padding(.vertical, 5).padding(.horizontal, 8)
                blocks.last
            }
            .padding([.horizontal, .bottom], 5)
        }
        .frame(width: 300)
    }

    private func stack(_ blocks: [AnyView]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                if index > 0 {
                    Divider().padding(.vertical, 5).padding(.horizontal, 8)
                }
                block
            }
        }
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
        if let line = model.serverStatus.offlineLine() { add(ServerOfflineNote(text: line)) }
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
                NotificationCenter.default.post(name: .aikonOpenBoard, object: nil)
            } label: {
                Text(L.string("menu.board"))
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(FooterRowStyle())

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
            ForEach(list, id: \.path) { projectRow($0) }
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
                QueueFolderRow(group: group, onOpen: { openQueuedFolder(group) })
                ForEach(group.entries, id: \.stableKey) { entry in
                    QueueSessionRow(entry: entry,
                                    showPlace: showPlaces,
                                    offline: showPlaces && entry.place == .server && model.serverStatus.isOffline,
                                    onReviewed: { model.markReviewed(entry) },
                                    onOpen: { openQueued(entry, in: group) })
                }
                ForEach(model.sessionsBeside(group)) { tab in
                    TabSessionRow(session: tab,
                                  unread: model.isUnread(tab),
                                  showPlace: showPlaces,
                                  offline: showPlaces && tab.place == .server && model.serverStatus.isOffline,
                                  onOpen: { model.openSession(tab) })
                }
            }
        }
    }

    private func sessions(_ list: [Session]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(list) { session in
                let tabs = model.sessionsUnder(session)
                let targets = showPlaces
                    ? model.targets(path: session.path, primary: session.place, serverPath: session.serverPath)
                    : nil
                SessionRow(session: session,
                           unread: model.isUnread(session),
                           showPlaces: showPlaces,
                           offline: model.serverStatus.isOffline,
                           targets: targets,
                           headerOnly: !tabs.isEmpty,
                           onOpen: { openSession(session) },
                           onOpenPlace: { place in
                               model.markSeen(session)
                               if let targets { openTargets(targets, place: place) }
                           })
                ForEach(tabs) { tab in
                    TabSessionRow(session: tab,
                                  unread: model.isUnread(tab),
                                  showPlace: showPlaces,
                                  offline: showPlaces && tab.place == .server && model.serverStatus.isOffline,
                                  onOpen: { model.openSession(tab) })
                }
            }
        }
    }

    private func projects(_ list: [Project]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(list, id: \.path) { projectRow($0) }
        }
    }

    // MARK: Places

    /// Server switched on: rows carry place marks. Off, the menu is exactly
    /// what it was before the server existed.
    private var showPlaces: Bool { model.serverStatus.enabled }

    private func projectRow(_ project: Project) -> some View {
        let targets: OpenTargets? = !showPlaces ? nil
            : project.onServer
                ? OpenTargets(macPath: nil, serverPath: project.path, preferred: .server)
                : model.targets(path: project.path)
        return ProjectRow(project: project,
                          showPlaces: showPlaces,
                          offline: model.serverStatus.isOffline,
                          targets: targets,
                          onOpen: {
                              if let targets { openTargets(targets, place: nil) }
                              else { Opener.revealProject(project) }
                          },
                          onOpenPlace: { place in
                              if let targets { openTargets(targets, place: place) }
                          })
    }

    // The opening itself lives on the model (`SessionOpening.swift`), shared
    // with the session board.
    private func openTargets(_ targets: OpenTargets, place: Place?) { model.open(targets, place: place) }
    private func openSession(_ session: Session) { model.open(session) }
    private func openQueued(_ entry: ReviewEntry, in group: QueueGroup) { model.open(entry, in: group) }
    private func openQueuedFolder(_ group: QueueGroup) { model.openFolder(of: group) }
}

/// "Server offline · seen 5 min ago": a quiet line above the footer.
private struct ServerOfflineNote: View {
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "server.rack").font(.system(size: 10))
            Text(text).font(.system(size: 11)).lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The mark in front of a row's state: this Mac or the server. Monochrome and
/// quiet; on the blue hover fill it turns white like every other mark.
struct PlaceBadge: View {
    let place: Place
    var size: CGFloat = 10
    @Environment(\.rowHighlighted) private var highlighted

    var body: some View {
        Image(systemName: place == .mac ? "apple.logo" : "server.rack")
            .font(.system(size: size))
            .foregroundStyle(highlighted ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
            .frame(width: 12)
            .help(L.string(place == .mac ? "place.mac" : "place.server"))
    }
}

/// Two small buttons on the right of a hovered row: open on the Mac, open on
/// the server. The one a plain click would use is filled. Real `Button`s, so a
/// click here never reaches the row's own tap.
private struct PlaceButtons: View {
    let selected: Place
    let serverOnline: Bool
    let onPick: (Place) -> Void

    var body: some View {
        HStack(spacing: 2) {
            button(.mac)
            button(.server)
        }
    }

    private func button(_ place: Place) -> some View {
        let disabled = place == .server && !serverOnline
        return Button { onPick(place) } label: {
            Image(systemName: place == .mac ? "apple.logo" : "server.rack")
                .font(.system(size: 10))
                .foregroundStyle(Color.white.opacity(disabled ? 0.4 : 1))
                .frame(width: 18, height: 16)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.white.opacity(place == selected ? 0.28 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(L.string(place == .mac ? "place.openMac" : "place.openServer"))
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
    /// Server switched on: the state line starts with a place mark.
    var showPlaces = false
    var offline = false
    var targets: OpenTargets?
    /// Its tabs are listed under it with their own states: no state line here.
    var headerOnly = false
    let onOpen: () -> Void
    var onOpenPlace: (Place) -> Void = { _ in }
    @State private var hovered = false

    /// This row's main state comes from the server, which cannot be reached.
    private var mainIsStale: Bool { showPlaces && offline && session.place == .server }
    /// Nothing of it is on the Mac: the whole row is old news and cannot open.
    private var wholeRowStale: Bool { mainIsStale && !(targets?.isPaired ?? false) }

    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            Image(systemName: session.status.symbolName)
                .font(.system(size: session.status == .working ? 7 : 13))
                .foregroundStyle(session.status.symbolColor)
                .opacity(headerOnly ? 0 : mainIsStale ? 0.4 : (session.status == .working ? 0.75 : 1))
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
                if headerOnly {
                    EmptyView()
                } else if showPlaces {
                    placedStatusLine
                } else {
                    Text(statusLine)
                        .font(.system(size: 11))
                        .opacity(0.62)
                        .monospacedDigit()
                }
            }

            Spacer(minLength: 4)

            if hovered, let targets, targets.isPaired {
                PlaceButtons(selected: targets.clickPlace(serverOnline: !offline) ?? .mac,
                             serverOnline: !offline, onPick: onOpenPlace)
            } else if unread, !headerOnly {
                // Done, but not opened yet — like an unread letter.
                Circle()
                    .fill(Color.themed(light: 0x1c6cf0, dark: 0x4f9bff))
                    .frame(width: 7, height: 7)
            }
        }
        .opacity(wholeRowStale ? 0.5 : 1)
        .onHover { hovered = $0 }
        .modifier(RowSkin(onClick: onOpen))
    }

    /// One line, cut by width: the main place first, the other place after it.
    /// Server parts go dim while the server cannot be reached.
    private var placedStatusLine: some View {
        HStack(spacing: 4) {
            PlaceBadge(place: session.place)
            // The urgent place keeps its words; only the other place gets cut.
            Text(statusLine).lineLimit(1).layoutPriority(1)
            if let other = session.other {
                Text("·")
                PlaceBadge(place: other.place)
                Text("\(other.status.words) · \(Age.words(since: other.since))")
                    .lineLimit(1)
                    .opacity(offline && other.place == .server ? 0.45 : 1)
            }
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .opacity(mainIsStale ? 0.4 : 0.62)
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

/// One tab of a folder that has several, under the folder's row: the same
/// indent and type as a queue session, its own status symbol in the indent.
/// Opens that tab, not just the folder.
private struct TabSessionRow: View {
    let session: Session
    var unread = false
    /// Server switched on: the mark of where it runs, as on a queue session.
    var showPlace = false
    /// A server session while the server cannot be reached: dim, cannot open.
    var offline = false
    let onOpen: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            // 27 + 7 + 12 + 7 = 53 pt: the text starts under the folder's name.
            Color.clear.frame(width: 27, height: 1)
            Image(systemName: session.status.symbolName)
                .font(.system(size: session.status == .working ? 6 : 10))
                .foregroundStyle(session.status.symbolColor)
                .opacity(session.status == .working ? 0.75 : 1)
                .frame(width: 12)

            VStack(alignment: .leading, spacing: 1) {
                Text(session.title ?? L.string("queue.session"))
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if showPlace { PlaceBadge(place: session.place) }
                    Text("\(session.status.words) · \(Age.words(since: session.since))")
                        .lineLimit(1)
                }
                .font(.system(size: 11))
                .opacity(0.62)
                .monospacedDigit()
            }

            Spacer(minLength: 4)

            if unread {
                Circle()
                    .fill(Color.themed(light: 0x1c6cf0, dark: 0x4f9bff))
                    .frame(width: 7, height: 7)
            }
        }
        .opacity(offline ? 0.45 : 1)
        .modifier(RowSkin(onClick: offline ? {} : onOpen))
    }
}

/// The folder line of a queue group: icon, name, and the mark of its most
/// urgent session. No checkmark — "Reviewed" belongs to a session, not a folder.
private struct QueueFolderRow: View {
    let group: QueueGroup
    let onOpen: () -> Void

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
        .modifier(RowSkin(onClick: onOpen))
    }
}

/// One queued session under its folder. The text starts under the folder's
/// name: status column 20 + glyph 19 + two gaps of 7 = 53 pt from the left.
private struct QueueSessionRow: View {
    let entry: ReviewEntry
    /// Server switched on: every session starts with where it lives.
    var showPlace = false
    /// A server session while the server cannot be reached: dim, cannot open.
    var offline = false
    let onReviewed: () -> Void
    let onOpen: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            // The mark sits in the indent, right before the session's name, so
            // the text keeps its place: 27 + 7 + 12 + 7 = the usual 53 pt.
            if showPlace {
                Color.clear.frame(width: 27, height: 1)
                PlaceBadge(place: entry.place)
            } else {
                Color.clear.frame(width: 46, height: 1)
            }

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
        .opacity(offline ? 0.45 : 1)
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
    var showPlaces = false
    var offline = false
    var targets: OpenTargets?
    let onOpen: () -> Void
    var onOpenPlace: (Place) -> Void = { _ in }
    @State private var hovered = false

    private var stale: Bool { showPlaces && offline && project.onServer }

    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            // empty status column — so names line up with active rows
            Color.clear.frame(width: 20, height: 19)
            ProjectGlyph(project: project)
            Text(project.name).font(.system(size: 13)).opacity(0.62).lineLimit(1)
            // A small server mark after the name: this folder is not on the Mac.
            if showPlaces && project.onServer {
                PlaceBadge(place: .server, size: 9).opacity(0.62)
            }
            Spacer(minLength: 4)
            if hovered, let targets, targets.isPaired {
                PlaceButtons(selected: targets.clickPlace(serverOnline: !offline) ?? .mac,
                             serverOnline: !offline, onPick: onOpenPlace)
            }
        }
        .opacity(stale ? 0.5 : 1)
        .onHover { hovered = $0 }
        .modifier(RowSkin(onClick: onOpen))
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

/// The list on top, as tall as its rows up to whatever the footer leaves of
/// `limit`, then scrolling; the footer under it.
///
/// Sized in the same pass that lays the menu out. It used to be measured
/// afterwards and fed back through state, so a menu whose rows had changed
/// while it was closed opened at the old height and then jumped to the new one.
/// A `ScrollView` asked for its height with none proposed answers with its
/// content's, which is the list's natural height.
private struct MenuColumn: Layout {
    let limit: CGFloat

    private func heights(width: CGFloat?, _ subviews: Subviews) -> (list: CGFloat, footer: CGFloat) {
        guard subviews.count == 2 else { return (0, 0) }
        let footer = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        let natural = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        return (min(natural, max(0, limit - footer)), footer)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (list, footer) = heights(width: proposal.width, subviews)
        return CGSize(width: proposal.width ?? 300, height: list + footer)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (list, footer) = heights(width: bounds.width, subviews)
        guard subviews.count == 2 else { return }
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: list))
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + list),
                          proposal: ProposedViewSize(width: bounds.width, height: footer))
    }
}
