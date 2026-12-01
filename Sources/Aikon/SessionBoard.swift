import SwiftUI
import AppKit

/// One session as the board shows it: everything a row needs, already
/// resolved, plus what a tap should open.
struct BoardItem: Identifiable, Equatable {
    enum Target: Equatable {
        case session(Session)
        case queued(ReviewEntry, QueueGroup)
    }

    let id: String
    let status: SessionStatus
    let project: Project?
    /// Folder the row is grouped under: a paired project's Mac and server
    /// sessions share one.
    let folder: String
    let name: String
    /// The VS Code tab name, or the branch when the tab name is unknown.
    let title: String?
    /// What the session asks of her, from the review queue.
    let ask: String?
    /// Which machine; nil while the server is switched off, when the menu
    /// shows no place marks either.
    let place: Place?
    let since: Date
    /// A server session while the server doesn't answer: its status is old.
    let stale: Bool
    let target: Target

    var needsHer: Bool { status != .working }
}

/// A project's sessions, kept together on the board (her call, 01.12: a row
/// per session, grouped by project).
struct BoardGroup: Identifiable, Equatable {
    let id: String
    let items: [BoardItem]
    var project: Project? { items[0].project }
    var name: String { items[0].name }
}

extension BoardItem {
    /// Every running session, one row each, the menu's order: waiting for her,
    /// then done, then working; newest first inside each. A session in the
    /// review queue takes its ask; it counts as done unless it waits for her.
    static func items(sessions: [Session], queued: [QueueGroup], server: ServerStatus) -> [BoardItem] {
        func place(_ p: Place) -> Place? { server.enabled ? p : nil }
        func stale(_ p: Place) -> Bool { p == .server && server.isOffline }
        func name(_ project: Project?, _ path: String) -> String {
            project?.name ?? URL(fileURLWithPath: path).lastPathComponent
        }

        var live = Dictionary(sessions.map { ("\($0.place)|\($0.id)", $0) }, uniquingKeysWith: { a, _ in a })
        func folderSession(_ group: QueueGroup, _ place: Place) -> String? {
            live.values.filter { $0.place == place && ProjectMatching.normalize($0.path) == group.key }
                .min { a, b in a.status.urgency != b.status.urgency ? a.status.urgency > b.status.urgency
                                                                     : a.touched > b.touched }
                .map { "\($0.place)|\($0.id)" }
        }
        var all: [BoardItem] = []
        for group in queued {
            for entry in group.entries {
                let session = entry.sessionID.map { live.removeValue(forKey: "\(entry.place)|\($0)") }
                    // An old per-folder entry names no session: it stands in for
                    // the folder's most urgent one, as it does in the menu.
                    ?? folderSession(group, entry.place).flatMap { live.removeValue(forKey: $0) }
                let tab = entry.sessionTitle.isEmpty ? nil : entry.sessionTitle
                all.append(BoardItem(
                    id: entry.sessionID ?? entry.file?.path ?? "\(group.key)#\(entry.added)",
                    status: session.flatMap { $0.status.waitsForHer ? $0.status : nil } ?? .finished,
                    project: group.project, folder: group.key, name: group.project.name,
                    title: tab ?? session?.title, ask: entry.title,
                    place: place(entry.place), since: Date(timeIntervalSince1970: entry.added),
                    stale: stale(entry.place), target: .queued(entry, group)))
            }
        }
        for s in live.values {
            all.append(BoardItem(id: s.id, status: s.status, project: s.project,
                                 folder: ProjectMatching.normalize(s.path), name: name(s.project, s.path),
                                 title: s.title ?? s.branch, ask: nil, place: place(s.place), since: s.since,
                                 stale: stale(s.place), target: .session(s)))
        }
        return all.sorted(by: moreUrgent)
    }

    static func moreUrgent(_ a: BoardItem, _ b: BoardItem) -> Bool {
        if a.status.urgency != b.status.urgency { return a.status.urgency > b.status.urgency }
        if a.since != b.since { return a.since > b.since }
        return a.id < b.id
    }

    /// Projects ordered by their most urgent session, as the menu orders folders.
    static func groups(_ items: [BoardItem]) -> [BoardGroup] {
        var order: [String] = []
        var byFolder: [String: [BoardItem]] = [:]
        for item in items.sorted(by: moreUrgent) {
            if byFolder[item.folder] == nil { order.append(item.folder) }
            byFolder[item.folder, default: []].append(item)
        }
        return order.map { BoardGroup(id: $0, items: byFolder[$0]!) }
    }

    @MainActor
    static func items(from model: PanelModel) -> [BoardItem] {
        items(sessions: model.boardSessions, queued: model.queued, server: model.serverStatus)
    }
}

/// The session board: every running session on one screen, sized for a
/// finger on the 7" touch display (1024×600; macOS sometimes scales it to
/// 1024×576). Two columns, the most urgent project at the top left. Nothing
/// depends on hover and nothing scrolls; a tap anywhere on a row opens that
/// session.
struct SessionBoardView: View {
    let groups: [BoardGroup]
    let size: CGSize
    var offlineLine: String? = nil
    var onOpen: (BoardItem) -> Void = { _ in }

    init(items: [BoardItem], size: CGSize, offlineLine: String? = nil,
         onOpen: @escaping (BoardItem) -> Void = { _ in }) {
        self.groups = BoardItem.groups(items)
        self.size = size
        self.offlineLine = offlineLine
        self.onOpen = onOpen
    }

    private static let pad = Theme.Spacing.lg
    static let gap = Theme.Spacing.sm
    private static let footer: CGFloat = 24

    /// A run of one project's sessions inside a column. A project cut by the
    /// column break starts a new run under its own band.
    struct Segment: Identifiable, Equatable {
        let group: BoardGroup
        let items: [BoardItem]
        var id: String { group.id + "#" + (items.first?.id ?? "") }
    }

    /// Rows in the left column. Rows grow to fill the screen when there are
    /// few sessions (her call, 01.12: four sessions are two by two).
    static func rowsPerColumn(count: Int) -> Int { max(1, (count + 1) / 2) }

    /// Splits the sessions in two, in order, where the two columns come out
    /// closest in height: every project run brings its band, so an even count
    /// of rows left one column visibly shorter. Of equal splits, one that
    /// keeps a project whole wins, then the one nearest the middle.
    static func columns(_ groups: [BoardGroup]) -> [[Segment]] {
        let flat = groups.flatMap { g in g.items.map { (g, $0) } }
        func runs(_ column: ArraySlice<(BoardGroup, BoardItem)>) -> [Segment] {
            var out: [Segment] = []
            for (group, item) in column {
                if let last = out.last, last.group.id == group.id {
                    out[out.count - 1] = Segment(group: group, items: last.items + [item])
                } else {
                    out.append(Segment(group: group, items: [item]))
                }
            }
            return out
        }
        func height(_ column: [Segment]) -> CGFloat {
            guard !column.isEmpty else { return 0 }
            let rows = CGFloat(column.reduce(0) { $0 + $1.items.count })
            return CGFloat(column.count) * (header + gap) + rows * 60
        }
        var best: (cost: CGFloat, split: Bool, off: Int, cols: [[Segment]])?
        for k in 0...flat.count {
            let cols = [runs(flat.prefix(k)), runs(flat.dropFirst(k))]
            let cost = max(height(cols[0]), height(cols[1]))
            let split = k > 0 && k < flat.count && flat[k - 1].0.id == flat[k].0.id
            let off = abs(flat.count - 2 * k)
            if let b = best, (b.cost, b.split ? 1 : 0, b.off) <= (cost, split ? 1 : 0, off) { continue }
            best = (cost, split, off, cols)
        }
        return best?.cols ?? [[], []]
    }

    /// Height of the band that names a project above its sessions.
    static let header: CGFloat = 36

    /// One row height for both columns, so rows line up across them. Each
    /// run of a project's rows carries its band, so a column with more
    /// projects has less room for rows; the tighter column sets the height.
    /// shortcut: with many small projects rows go below 44 pt on the
    /// 576-high screen (16 sessions in 10 projects); add a third column or
    /// scrolling if that happens.
    static func rowHeight(columns: [[Segment]], height: CGFloat, footer: Bool) -> CGFloat {
        let room = height - pad * 2 - (footer ? Self.footer : 0)
        let fits = columns.compactMap { column -> CGFloat? in
            let rows = CGFloat(column.reduce(0) { $0 + $1.items.count })
            guard rows > 0 else { return nil }
            let bands = CGFloat(column.count)
            return (room - bands * header - gap * (bands - 1)) / rows
        }
        return fits.min() ?? room
    }

    var body: some View {
        VStack(spacing: 0) {
            if groups.isEmpty {
                Text(L.string("board.empty"))
                    .font(.system(size: Theme.FontSize.title))
                    .foregroundStyle(Theme.textDim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                board
            }
            if let offlineLine {
                HStack(spacing: Theme.Spacing.xs) {
                    Image(systemName: "server.rack")
                    Text(offlineLine).lineLimit(1)
                }
                .font(.system(size: Theme.FontSize.body))
                .foregroundStyle(Theme.textDim)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: Self.footer, alignment: .top)
                .padding(.horizontal, Self.pad)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(Theme.windowBackground)
        .foregroundStyle(Theme.textPrimary)
    }

    private var board: some View {
        let cols = Self.columns(groups)
        let h = Self.rowHeight(columns: cols, height: size.height, footer: offlineLine != nil)
        let w = (size.width - Self.pad * 2 - Self.gap) / 2
        return HStack(alignment: .top, spacing: Self.gap) {
            ForEach(0..<2, id: \.self) { c in
                VStack(spacing: Self.gap) {
                    ForEach(cols[c]) { segment in
                        BoardSegment(segment: segment, rowHeight: h, onOpen: onOpen)
                    }
                }
                .frame(width: w, alignment: .top)
            }
        }
        .padding(Self.pad)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// One project's card: a band in the project's colour with its icon and name,
/// then a row per session, every row built the same way (her sketch, 01.12:
/// the first row used to lead with the project and the next with the
/// session, and she did not like it).
private struct BoardSegment: View {
    let segment: SessionBoardView.Segment
    let rowHeight: CGFloat
    let onOpen: (BoardItem) -> Void

    var body: some View {
        VStack(spacing: 0) {
            BoardBand(group: segment.group)
                .opacity(segment.items.allSatisfy(\.stale) ? 0.4 : 1)
            ForEach(Array(segment.items.enumerated()), id: \.element.id) { i, item in
                if i > 0 { Theme.line.frame(height: 1) }
                BoardRow(item: item, askLines: rowHeight >= 120 ? 3 : 1)
                    .frame(height: i > 0 ? rowHeight - 1 : rowHeight)
                    .contentShape(Rectangle())
                    .onTapGesture { onOpen(item) }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }
}

/// The project's name on its colour, across the top of its card.
private struct BoardBand: View {
    let group: BoardGroup

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            BoardGlyph(project: group.project)
            Text(group.name)
                .font(.system(size: Theme.FontSize.title, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .frame(height: SessionBoardView.header)
        .background(ProjectTint.color(for: group.project))
    }
}

/// Project picture or emoji, larger than the menu's fixed 19 pt glyph.
struct BoardGlyph: View {
    let project: Project?
    private let size: CGFloat = 24

    var body: some View {
        if let image = ProjectIcon.image(for: project?.iconPath) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous))
        } else {
            Text(project?.emoji ?? ProjectMatching.defaultEmoji)
                .font(.system(size: Theme.FontSize.hero))
                .frame(width: size, height: size)
        }
    }
}

/// The status symbol with the machine mark tucked into its corner, as in
/// her sketch; no mark while the server is off, as in the menu.
private struct BoardStatus: View {
    let item: BoardItem

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: item.status.symbolName)
                .font(.system(size: item.status == .working ? Theme.FontSize.title : Theme.FontSize.hero + 4))
                .foregroundStyle(item.status.symbolColor)
                .frame(width: 32, height: 32)
            if let place = item.place {
                // Cut out of the row's own colour, so it reads as part of the
                // row, not a hole in it (her note, 01.12: the background's
                // colour, and bigger).
                Image(systemName: place == .mac ? "apple.logo" : "server.rack")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textDim)
                    .frame(width: 22, height: 22)
                    .background {
                        ZStack {
                            Circle().fill(Theme.windowBackground)
                            Circle().fill(item.needsHer ? Theme.cardBackground : Theme.sunk)
                        }
                    }
                    .offset(x: 7, y: 6)
            }
        }
        .frame(width: 36, height: 36)
    }
}

/// One session: status, its tab name in bold, what it asks or how it
/// stands on the line below, and how long ago.
private struct BoardRow: View {
    let item: BoardItem
    let askLines: Int

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            BoardStatus(item: item)
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(item.title ?? L.string("queue.session"))
                    .font(.system(size: Theme.FontSize.hero - 3, weight: .semibold))
                    .lineLimit(1)
                Text(item.ask ?? item.status.words)
                    .font(.system(size: Theme.FontSize.title, weight: item.ask != nil ? .regular : .medium))
                    .foregroundStyle(item.ask != nil ? Theme.textDim
                                     : (item.needsHer ? item.status.symbolColor : Theme.textDim))
                    .lineLimit(item.ask != nil ? askLines : 1)
            }
            Spacer(minLength: Theme.Spacing.xs)
            Text(Age.words(since: item.since))
                .font(.system(size: Theme.FontSize.title))
                .foregroundStyle(Theme.textDim)
                .monospacedDigit()
        }
        .padding(.horizontal, Theme.Spacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(item.needsHer ? Theme.cardBackground : Theme.sunk)
        // The menu's own treatment of a server it can't reach: the status
        // shown is old, so the row steps back.
        .opacity(item.stale ? 0.4 : 1)
    }
}

// MARK: - Demo data

extension BoardItem {
    /// Made-up sessions for the board pictures, both machines, some projects
    /// with several sessions. The first `count` are taken.
    /// `serverTitles: false` leaves server sessions untitled, as they are when
    /// a transcript has no title entry yet.
    static func demo(count: Int = 12, now: Date = Date(), serverOffline: Bool = false,
                     serverTitles: Bool = false) -> [BoardItem] {
        func item(_ id: String, _ status: SessionStatus, _ name: String, _ emoji: String,
                  _ tab: String, _ ask: String?, _ place: Place, _ minutes: Double) -> BoardItem {
            let title = place == .server && ask == nil && !serverTitles ? nil : tab
            let project = Project(path: "/demo/\(name)", name: name, emoji: emoji, iconPath: nil)
            let since = now.addingTimeInterval(-minutes * 60)
            var session = Session(id: id, path: project.path, status: status, since: since, touched: since,
                                  project: project, branch: nil, title: title)
            session.place = place
            return BoardItem(id: id, status: status, project: project, folder: project.path, name: name,
                             title: title, ask: ask, place: place, since: since,
                             stale: serverOffline && place == .server, target: .session(session))
        }
        let all = [
            item("1", .needsAnswer, "Website", "🌐", "Новая главная", "Какой из двух заголовков оставить?", .mac, 4),
            item("2", .needsPermission, "API", "🔌", "Лимиты запросов", nil, .server, 2),
            item("3", .working, "Website", "🌐", "Тексты тарифов", nil, .mac, 1),
            item("4", .finished, "Docs", "📚", "Обзор текста", "Проверь новый текст онбординга", .server, 9),
            item("5", .finished, "Mobile app", "📱", "Вход по коду", nil, .mac, 14),
            item("6", .working, "API", "🔌", "Ключи доступа", nil, .mac, 3),
            item("7", .finished, "Website", "🌐", "Мобильная шапка", nil, .mac, 20),
            item("8", .working, "Analytics", "📈", "Воронки", nil, .mac, 6),
            item("9", .working, "Docs", "📚", "Перевод на английский", nil, .server, 8),
            item("10", .working, "Pipeline", "⚙️", "Ночная сборка", nil, .server, 11),
            item("11", .finished, "Billing", "💳", "Счета за месяц", "Сверь итог с выпиской", .mac, 31),
            item("12", .working, "Design System", "🎨", "Токены цвета", nil, .mac, 15),
            item("13", .needsAnswer, "Finance", "💰", "Отчёт за ноябрь", "Это расход или перевод?", .server, 1),
            item("14", .working, "Search", "🔎", "Поиск по тегам", nil, .server, 22),
            item("15", .working, "Analytics", "📈", "Когорты", nil, .mac, 25),
            item("16", .working, "Bot", "🤖", "Ответы в чате", nil, .server, 40),
        ]
        return Array(all.prefix(count)).sorted(by: moreUrgent)
    }
}
