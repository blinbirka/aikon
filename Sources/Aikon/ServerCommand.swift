import Foundation

/// Everything that is put on an ssh command line. User-controlled text (the
/// host alias, a file name read from the server) goes through a strict check
/// first, so nothing but plain characters ever reaches a shell.
enum ServerCommand {
    /// Letters, digits, dot, underscore, dash; the first one is not a dash or
    /// a dot, so a host can't be read as an ssh option and an id can't be "..".
    private static func isAlnum(_ c: Unicode.Scalar) -> Bool {
        ("A"..."Z").contains(c) || ("a"..."z").contains(c) || ("0"..."9").contains(c)
    }

    private static func isPlain(_ text: String, maxLength: Int) -> Bool {
        guard let first = text.unicodeScalars.first, text.utf8.count <= maxLength,
              isAlnum(first) else { return false }
        return text.unicodeScalars.allSatisfy { isAlnum($0) || $0 == "." || $0 == "_" || $0 == "-" }
    }

    static func isValidHost(_ host: String) -> Bool { isPlain(host, maxLength: 255) }

    /// A review-queue entry id: the file name without ".json".
    static func isValidEntryID(_ id: String) -> Bool { isPlain(id, maxLength: 128) }

    /// The script that deletes one entry on the server, or nil when the id is
    /// not safe. The id is checked here, at the last step before the shell,
    /// not only where it was read.
    static func removeEntryScript(id: String) -> String? {
        guard isValidEntryID(id) else { return nil }
        return "rm -f -- ~/.claude/review-queue/\(id).json\n"
    }

    /// `sh -s` reads the script from stdin, so nothing has to be quoted for
    /// the remote shell.
    static func sshArguments(host: String) -> [String] {
        ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "--", host, "sh", "-s"]
    }
}
