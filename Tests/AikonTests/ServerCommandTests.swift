import Testing
@testable import Aikon

struct ServerCommandTests {
    @Test(arguments: ["abc", "a-b_c.1", "83880ea9-8047-4039-bc54-2ca0e441f15a", "cwd-1a2b"])
    func plainIDsAreAccepted(_ id: String) {
        #expect(ServerCommand.isValidEntryID(id))
        #expect(ServerCommand.removeEntryScript(id: id) == "rm -f -- ~/.claude/review-queue/\(id).json\n")
    }

    @Test(arguments: ["", "../x", "a/b", "a b", "a;rm -rf ~", "$(x)", "`x`", "-rf", ".hidden", "a\nb", "a'b", "a\"b", "..", "é"])
    func dangerousIDsAreRefused(_ id: String) {
        #expect(!ServerCommand.isValidEntryID(id))
        #expect(ServerCommand.removeEntryScript(id: id) == nil)
    }

    @Test func overlongIDsAreRefused() {
        #expect(!ServerCommand.isValidEntryID(String(repeating: "a", count: 129)))
        #expect(ServerCommand.isValidEntryID(String(repeating: "a", count: 128)))
    }

    @Test(arguments: ["devbox", "host.example.com", "h1"])
    func plainHostsAreAccepted(_ host: String) { #expect(ServerCommand.isValidHost(host)) }

    @Test(arguments: ["", "-oProxyCommand=x", "user@host", "a b", "a;b", "a/b", "$(x)", "host\n"])
    func hostsThatCouldBecomeOptionsOrShellAreRefused(_ host: String) {
        #expect(!ServerCommand.isValidHost(host))
    }

    @Test func sshNeverPromptsAndEndsOptionsBeforeTheHost() {
        let args = ServerCommand.sshArguments(host: "devbox")
        #expect(args.contains("BatchMode=yes"))
        #expect(args.contains("ConnectTimeout=5"))
        let dashes = args.firstIndex(of: "--")
        #expect(dashes != nil && dashes! < args.firstIndex(of: "devbox")!)
    }
}
