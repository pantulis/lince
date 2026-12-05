import Foundation
@testable import LinceCore
import Testing

struct DropPolicyTests {
    // Two fake volumes: anything under /Volumes/USB is on "usb", the rest on "/".
    let volume: (URL) -> String = { $0.path.hasPrefix("/Volumes/USB") ? "usb" : "/" }
    let readOnlyDMG: (URL) -> Bool = { $0.path.hasPrefix("/Volumes/DMG") }

    func action(_ sources: [String], _ dest: String, option: Bool = false, command: Bool = false,
                allowed: Set<DropAction> = Set(DropAction.allCases)) -> DropAction? {
        DropPolicy.action(sources: sources.map { URL(fileURLWithPath: $0) }, destination: URL(fileURLWithPath: dest),
                          option: option, command: command, allowed: allowed, volume: volume, isReadOnly: readOnlyDMG)
    }

    @Test func sameVolumeMoves() {
        #expect(action(["/Users/a/doc.txt"], "/Users/a/Archive") == .move)
    }

    @Test func otherVolumeCopies() {
        #expect(action(["/Volumes/USB/photo.jpg"], "/Users/a/Pictures") == .copy)
        #expect(action(["/Users/a/photo.jpg"], "/Volumes/USB") == .copy)
    }

    @Test func mixedVolumesCopy() {
        #expect(action(["/Users/a/x", "/Volumes/USB/y"], "/Users/a/Archive") == .copy)
    }

    @Test func modifiers() {
        #expect(action(["/Users/a/x"], "/Users/a/Archive", option: true) == .copy)
        #expect(action(["/Volumes/USB/x"], "/Users/a/Archive", command: true) == .move)
        #expect(action(["/Users/a/x"], "/Users/a/Archive", option: true, command: true) == .alias)
    }

    @Test func readOnlySourcesAreCopied() {
        #expect(action(["/Volumes/DMG/Lince.app"], "/Applications", command: true) == .copy)
    }

    @Test func refusesFolderIntoItself() {
        #expect(action(["/Users/a/Project"], "/Users/a/Project") == nil)
        #expect(action(["/Users/a/Project"], "/Users/a/Project/src") == nil)
        #expect(action(["/Users/a/Project"], "/Users/a/Project/src", option: true, command: true) == nil)
        // A sibling whose name starts the same is fine.
        #expect(action(["/Users/a/Project"], "/Users/a/Project 2") == .move)
    }

    @Test func refusesDropIntoSameFolderExceptAliases() {
        #expect(action(["/Users/a/x", "/Users/a/y"], "/Users/a") == nil)
        #expect(action(["/Users/a/x"], "/Users/a", option: true) == nil)
        #expect(action(["/Users/a/x"], "/Users/a", option: true, command: true) == .alias)
        // Some items from elsewhere: allowed.
        #expect(action(["/Users/a/x", "/Users/b/y"], "/Users/a") == .move)
    }

    @Test func fallsBackToWhatTheSourceAllows() {
        #expect(action(["/Users/a/x"], "/Users/a/Archive", allowed: [.copy]) == .copy)
        #expect(action(["/Volumes/USB/x"], "/Users/a", allowed: [.move]) == .move)
        #expect(action(["/Users/a/x"], "/Users/a/Archive", option: true, command: true, allowed: [.copy, .move]) == .copy)
        #expect(action(["/Volumes/DMG/x"], "/Users/a", allowed: [.move]) == nil)
        #expect(action(["/Users/a/x"], "/Users/a/Archive", allowed: []) == nil)
    }

    @Test func emptyDragIsRefused() {
        #expect(action([], "/Users/a") == nil)
    }

    @Test func aliasesGetFinderNames() throws {
        let fx = try Fixture()
        let target = fx.root.appendingPathComponent("report.pdf")
        FileManager.default.createFile(atPath: target.path, contents: Data("x".utf8))
        let first = try Aliases.make([target], in: fx.root)
        let second = try Aliases.make([target], in: fx.root)
        #expect(first.map(\.lastPathComponent) == ["report.pdf alias"])
        #expect(second.map(\.lastPathComponent) == ["report.pdf alias 2"])
        let resolved = try URL(resolvingAliasFileAt: first[0])
        #expect(resolved.resolvingSymlinksInPath().path == target.resolvingSymlinksInPath().path)
        #expect(try first[0].resourceValues(forKeys: [.isAliasFileKey]).isAliasFile == true)
    }
}
