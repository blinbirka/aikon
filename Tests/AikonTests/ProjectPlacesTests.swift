import Testing
@testable import Aikon

struct ProjectPlacesTests {
    private func build(unpaired: Set<String> = []) -> [ProjectPlaces] {
        ProjectPlaces.build(macHome: "/Users/me", macFolders: ["alpha", "mac-only"],
                            serverHome: "/home/demo", serverFolders: ["alpha", "srv-only"], unpaired: unpaired)
    }

    @Test func sameNameOnBothMachinesIsOnePairedProject() {
        let alpha = build().filter { $0.name == "alpha" }
        #expect(alpha.count == 1)
        #expect(alpha[0].kind == .paired)
        #expect(alpha[0].macPath == "/Users/me/Projects/alpha")
        #expect(alpha[0].serverPath == "/home/demo/Projects/alpha")
    }

    @Test func projectsOnOneMachineStayAlone() {
        let all = build()
        #expect(all.first { $0.name == "mac-only" }?.kind == .macOnly)
        #expect(all.first { $0.name == "srv-only" }?.kind == .serverOnly)
    }

    @Test func breakingThePairGivesTwoProjects() {
        let alpha = build(unpaired: ["alpha"]).filter { $0.name == "alpha" }
        #expect(alpha.count == 2)
        #expect(Set(alpha.map(\.kind)) == [.macOnly, .serverOnly])
        #expect(alpha.allSatisfy { $0.unpaired })
        #expect(Set(alpha.map(\.id)).count == 2)
    }

    @Test func breakingAPairNobodyHasChangesNothing() {
        #expect(build(unpaired: ["mac-only"]) == build())
    }

    @Test func serverPathsMoveToTheMacFolderWhenPaired() {
        #expect(ProjectPlaces.resolve(cwd: "/home/demo/Projects/alpha/sub", in: build()) == "/Users/me/Projects/alpha")
    }

    @Test func serverOnlyAndUnpairedKeepTheServerPath() {
        #expect(ProjectPlaces.resolve(cwd: "/home/demo/Projects/srv-only", in: build()) == "/home/demo/Projects/srv-only")
        #expect(ProjectPlaces.resolve(cwd: "/home/demo/Projects/alpha", in: build(unpaired: ["alpha"])) == "/home/demo/Projects/alpha")
    }

    @Test func foreignPathsAreLeftAlone() {
        #expect(ProjectPlaces.resolve(cwd: "/home/demo", in: build()) == "/home/demo")
    }

    @Test func projectNameNeedsTheServerHomeWhenGiven() {
        #expect(ProjectPlaces.projectName(inCwd: "/home/demo/Projects/alpha/x", home: "/home/demo") == "alpha")
        #expect(ProjectPlaces.projectName(inCwd: "/tmp/Projects/alpha", home: "/home/demo") == nil)
        #expect(ProjectPlaces.projectName(inCwd: "/Users/b/Projects/upjob") == "upjob")
    }

    @Test func theVaultPairsLikeAProject() {
        let all = ProjectPlaces.build(macHome: "/Users/me", macFolders: ["Projects/alpha", "Obsidian/Birka"],
                                      serverHome: "/home/demo", serverFolders: ["Projects/alpha", "Obsidian/Birka"],
                                      unpaired: [])
        let vault = all.first { $0.name == "Birka" }
        #expect(vault?.kind == .paired)
        #expect(vault?.macPath == "/Users/me/Obsidian/Birka")
        #expect(vault?.serverPath == "/home/demo/Obsidian/Birka")
        #expect(ProjectPlaces.resolve(cwd: "/home/demo/Obsidian/Birka/Work", in: all) == "/Users/me/Obsidian/Birka")
        #expect(ProjectPlaces.projectName(inCwd: "/home/demo/Obsidian/Birka", home: "/home/demo") == "Birka")
    }

    @Test func aProjectAndAVaultFolderOfOneNameDoNotPair() {
        let all = ProjectPlaces.build(macHome: "/Users/me", macFolders: ["Projects/notes"],
                                      serverHome: "/home/demo", serverFolders: ["Obsidian/notes"], unpaired: [])
        #expect(Set(all.map(\.kind)) == [.macOnly, .serverOnly])
    }
}
