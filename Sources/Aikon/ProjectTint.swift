import SwiftUI
import AppKit

/// The colour of a project's band on the session board (her sketch, 01.12,
/// gives each project its own band colour). Her call the same day: one
/// project, one colour in Aikon, on the board and in VS Code. VS Code already
/// has one for most of her folders, the title bar colour in the folder's
/// `.vscode/settings.json`, so that one wins. A folder without it gets the
/// colour of its picture or emoji, kept dark enough for white text; a grey
/// icon gets a neutral band.
@MainActor
enum ProjectTint {
    private static var cache: [String: Color] = [:]
    private static var editorCache: [String: (at: Date, color: Color?)] = [:]
    static let neutral = Color(nsColor: NSColor(rgb: 0x3A3B3F))
    /// Window colours the server sent, by the folder a project goes by here
    /// (the Mac folder of a paired project, else the server folder). Used when
    /// the Mac has no settings file with one: on 22.12 every server-only
    /// project showed its icon's colour instead of its window's.
    static var serverColors: [String: Int] = [:]

    static func color(for project: Project?) -> Color {
        if let path = project?.path, let editor = editorColor(folder: path) { return editor }
        let key = project?.iconPath ?? "emoji:" + (project?.emoji ?? ProjectMatching.defaultEmoji)
        if let hit = cache[key] { return hit }
        let image = ProjectIcon.image(for: project?.iconPath)
            ?? emojiImage(project?.emoji ?? ProjectMatching.defaultEmoji)
        let color = image.flatMap(average).map(band) ?? neutral
        cache[key] = color
        return color
    }

    /// Re-read once a minute, so a colour changed in VS Code shows up
    /// without restarting Aikon.
    private static func editorColor(folder: String) -> Color? {
        if let hit = editorCache[folder], Date().timeIntervalSince(hit.at) < 60 { return hit.color }
        let file = URL(fileURLWithPath: folder).appending(path: ".vscode/settings.json")
        let color = (try? String(contentsOf: file, encoding: .utf8))
            .flatMap(editorHex).map { Color(nsColor: NSColor(rgb: UInt32($0))) }
            ?? serverColors[folder].map { Color(nsColor: NSColor(rgb: UInt32($0))) }
        editorCache[folder] = (Date(), color)
        return color
    }

    /// The window's own colour from a VS Code settings file. The file allows
    /// comments and trailing commas, so it is searched, not parsed. Peacock
    /// writes its pick into the title bar colour too.
    nonisolated static func editorHex(_ settings: String) -> Int? {
        for key in ["titleBar.activeBackground", "peacock.color", "activityBar.background"] {
            let pattern = "\"" + NSRegularExpression.escapedPattern(for: key) + "\"\\s*:\\s*\"#([0-9a-fA-F]{6})\""
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: settings, range: NSRange(settings.startIndex..., in: settings)),
                  let range = Range(match.range(at: 1), in: settings)
            else { continue }
            return Int(settings[range], radix: 16)
        }
        return nil
    }

    /// Hue and saturation of the picture's average, brightness capped so
    /// white text stays readable on it.
    nonisolated static func band(_ rgb: (r: CGFloat, g: CGFloat, b: CGFloat)) -> Color {
        let ns = NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0
        ns.getHue(&h, saturation: &s, brightness: &v, alpha: nil)
        guard s >= 0.2 else { return Color(nsColor: NSColor(rgb: 0x3A3B3F)) }
        return Color(hue: h, saturation: min(max(s, 0.55), 0.8), brightness: min(max(v, 0.45), 0.72))
    }

    private static func emojiImage(_ emoji: String) -> NSImage? {
        let text = NSAttributedString(string: emoji, attributes: [.font: NSFont.systemFont(ofSize: 32)])
        let size = text.size()
        guard size.width > 0 else { return nil }
        return NSImage(size: size, flipped: false) { rect in text.draw(in: rect); return true }
    }

    /// Average of the visible pixels, weighted by opacity, on a 16×16 copy.
    private static func average(_ image: NSImage) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
        let side = 16
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                            isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, weight: CGFloat = 0
        for x in 0..<side {
            for y in 0..<side {
                guard let c = bitmap.colorAt(x: x, y: y), c.alphaComponent > 0.1 else { continue }
                // Premultiplied pixels: dividing by the total opacity undoes it.
                r += c.redComponent; g += c.greenComponent; b += c.blueComponent
                weight += c.alphaComponent
            }
        }
        guard weight > 0 else { return nil }
        return (min(r / weight, 1), min(g / weight, 1), min(b / weight, 1))
    }
}
