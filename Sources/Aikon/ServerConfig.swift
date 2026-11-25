import Foundation

/// The "Server" setting: Claude Code sessions that run on another machine,
/// reached over ssh. Off by default, so nothing but the update check ever
/// leaves a machine that did not ask for it.
struct ServerConfig: Codable, Equatable {
    var enabled: Bool
    /// An alias from `~/.ssh/config`, not a free-form address: key auth and
    /// timeouts are the user's ssh configuration, not ours.
    var host: String
    /// Project folder names whose pair the user broke: they exist on both
    /// machines but are shown as two separate projects.
    var unpairedProjects: [String]

    init(enabled: Bool = false, host: String = "", unpairedProjects: [String] = []) {
        self.enabled = enabled
        self.host = host
        self.unpairedProjects = unpairedProjects
    }

    private enum CodingKeys: String, CodingKey { case enabled, host, unpairedProjects }

    // Lenient like the rest of the config: a missing field takes its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
        unpairedProjects = try c.decodeIfPresent([String].self, forKey: .unpairedProjects) ?? []
    }

    /// On, and the host is something that can safely become an ssh argument.
    var isActive: Bool { enabled && ServerCommand.isValidHost(host) }
}
