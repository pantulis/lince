import Foundation
@testable import LinceCore
import Testing
import UniformTypeIdentifiers

struct OpenRulesTests {
    func item(_ name: String, directory: Bool = false, package: Bool = false) -> FileItem {
        FileItem(id: FileID(fsid: 1, inode: UInt64(abs(name.hashValue % 1_000_000))),
                 url: URL(fileURLWithPath: "/tmp/\(name)"), name: name, isDirectory: directory, isPackage: package,
                 isSymlink: false, isHidden: false, size: directory ? nil : 1, allocatedSize: nil, entryCount: nil,
                 created: nil, modified: nil, added: nil)
    }

    let firmin = AppRef(bundleID: "es.gobierto.Firmin", path: "/Applications/Firmín.app")
    let preview = AppRef(bundleID: "com.apple.Preview", path: "/System/Applications/Preview.app")

    // MARK: Matching

    @Test func typeMatchesSubtypes() {
        #expect(Match.type("public.image").matches(item("photo.png")))
        #expect(Match.type("public.image").matches(item("photo.jpeg")))
        #expect(!Match.type("public.image").matches(item("notes.txt")))
        #expect(Match.type("com.adobe.pdf").matches(item("invoice.PDF")))
    }

    @Test func foldersMatchOnlyRealFolders() {
        #expect(Match.folders.matches(item("Projects", directory: true)))
        #expect(!Match.folders.matches(item("Lince.app", directory: true, package: true)))
        #expect(!Match.folders.matches(item("a.txt")))
        // A package is a single file to the user, so an extension rule can still name it.
        #expect(Match.fileExtension("app").matches(item("Lince.app", directory: true, package: true)))
    }

    @Test func extensionIsCaseInsensitiveAndNeverAFolder() {
        #expect(Match.fileExtension("tsx").matches(item("App.TSX")))
        #expect(!Match.fileExtension("tsx").matches(item("App.tsx", directory: true)))
        #expect(!Match.fileExtension("tsx").matches(item("App.ts")))
    }

    @Test func everySelectedItemMustMatch() {
        let rule = OpenRule(match: .type("com.adobe.pdf"), app: firmin)
        #expect(rule.matches([item("a.pdf"), item("b.pdf")]))
        #expect(!rule.matches([item("a.pdf"), item("b.txt")]))
        #expect(!rule.matches([]))
    }

    @Test func unfinishedRulesNeverMatch() {
        #expect(!OpenRule(match: nil, app: firmin).matches([item("a.pdf")]))
        #expect(!OpenRule(match: .type("com.adobe.pdf"), app: nil).matches([item("a.pdf")]))
    }

    // MARK: Which apps

    @Test func appsFollowRuleOrderAndAppearOnce() {
        let rules = [
            OpenRule(match: .type("com.adobe.pdf"), app: firmin),
            OpenRule(match: .type("public.image"), app: preview),
            OpenRule(match: .fileExtension("pdf"), app: preview),
            OpenRule(match: .type("com.adobe.pdf"), app: AppRef(bundleID: "es.gobierto.Firmin", path: "/elsewhere/Firmín.app")),
        ]
        #expect(OpenRules.apps(for: [item("a.pdf")], rules: rules) == [firmin, preview])
        #expect(OpenRules.apps(for: [item("a.png")], rules: rules) == [preview])
        #expect(OpenRules.apps(for: [item("a.txt")], rules: rules).isEmpty)
    }

    @Test func appsWithoutBundleIDAreToldApartByPath() {
        let a = AppRef(bundleID: nil, path: "/Applications/A.app"), b = AppRef(bundleID: nil, path: "/Applications/B.app")
        let rules = [OpenRule(match: .folders, app: a), OpenRule(match: .folders, app: b)]
        #expect(OpenRules.apps(for: [item("x", directory: true)], rules: rules) == [a, b])
    }

    @Test func rulesRoundTripThroughJSON() throws {
        let rules = [OpenRule(match: .type("com.adobe.pdf"), app: firmin),
                     OpenRule(match: .fileExtension("tsx"), app: nil),
                     OpenRule(match: .folders, app: preview),
                     OpenRule()]
        let data = try JSONEncoder().encode(rules)
        #expect(try JSONDecoder().decode([OpenRule].self, from: data) == rules)
    }
}

struct FileTypeCatalogTests {
    func item(_ name: String) -> FileItem {
        FileItem(id: FileID(fsid: 1, inode: UInt64(abs(name.hashValue % 1_000_000))),
                 url: URL(fileURLWithPath: "/tmp/\(name)"), name: name, isDirectory: false, isPackage: false,
                 isSymlink: false, isHidden: false, size: 1, allocatedSize: nil, entryCount: nil,
                 created: nil, modified: nil, added: nil)
    }

    @Test func commonListHasFoldersFirstThenKnownTypes() {
        let common = FileTypeCatalog.common()
        #expect(common.first?.match == .folders)
        let matches = common.map(\.match)
        #expect(matches.contains(.type("com.adobe.pdf")))
        #expect(matches.contains(.type("public.image")))
    }

    @Test func searchFindsByNameIdentifierExtensionAndMIME() {
        let all = FileTypeCatalog.common()
        #expect(FileTypeCatalog.search("pdf", in: all).map(\.match).contains(.type("com.adobe.pdf")))
        #expect(FileTypeCatalog.search(".pdf", in: all).map(\.match).contains(.type("com.adobe.pdf")))
        #expect(FileTypeCatalog.search("com.adobe", in: all).map(\.match).contains(.type("com.adobe.pdf")))
        #expect(FileTypeCatalog.search("application/pdf", in: all).map(\.match).contains(.type("com.adobe.pdf")))
        #expect(FileTypeCatalog.search("source", in: all).map(\.match).contains(.type("public.source-code")))
    }

    @Test func mimeTypeFindsTypesThatAreNotInTheList() {
        let hits = FileTypeCatalog.search("application/json", in: [])
        #expect(hits.map(\.match) == [.type("public.json")])
    }

    @Test func unknownExtensionIsOfferedAsAnExtension() {
        let hits = FileTypeCatalog.search("zzqx", in: FileTypeCatalog.common())
        #expect(hits.map(\.match) == [.fileExtension("zzqx")])
        #expect(FileTypeCatalog.search("not an extension!", in: FileTypeCatalog.common()).isEmpty)
    }

    @Test func emptyQueryReturnsEverything() {
        let all = FileTypeCatalog.common()
        #expect(FileTypeCatalog.search("  ", in: all) == all)
    }

    @Test func presentTypesAreCountedAndOrdered() {
        let items = [item("a.pdf"), item("b.pdf"), item("c.pdf"), item("d.png"), item("e.zzqx"), item("f.zzqx")]
        let present = FileTypeCatalog.present(in: items)
        #expect(present.map(\.count) == [3, 2, 1])
        #expect(present[0].match == .type("com.adobe.pdf"))
        #expect(present[1].match == .fileExtension("zzqx"))
        #expect(present.allSatisfy { $0.group == .here })
    }

    @Test func mergedKeepsTheFirstSourceAndOrdersByGroup() {
        let here = FileTypeCatalog.present(in: [item("a.pdf")])
        let merged = FileTypeCatalog.merged(FileTypeCatalog.common(), here)
        #expect(merged.filter { $0.match == .type("com.adobe.pdf") }.count == 1)
        #expect(merged.filter { $0.match == .type("com.adobe.pdf") }.first?.group == .common)
        #expect(merged.map(\.group) == merged.map(\.group).sorted())
    }

    @Test func choicesForAPDFStartNarrowAndSkipTheTopTypes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("choices-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let pdf = dir.appendingPathComponent("invoice.pdf")
        try Data().write(to: pdf)
        let choices = FileTypeCatalog.choices(for: pdf)
        #expect(choices.first?.match == .type("com.adobe.pdf"))
        #expect(choices.last?.match == .fileExtension("pdf"))
        let types = choices.compactMap { c -> String? in if case .type(let id) = c.match { id } else { nil } }
        #expect(!types.contains("public.data") && !types.contains("public.item"))
        #expect(types.contains("public.composite-content"))
    }

    @Test func choicesForAFolderAreJustFolders() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("choices-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(FileTypeCatalog.choices(for: dir).map(\.match) == [.folders])
    }
}

struct InstalledTypeScannerTests {
    @Test func readsDeclaredAndDocumentTypes() {
        let info: [String: Any] = [
            "UTExportedTypeDeclarations": [[
                "UTTypeIdentifier": "com.example.widget",
                "UTTypeDescription": "Widget file",
                "UTTypeTagSpecification": ["public.filename-extension": ["WDG", "widget"], "public.mime-type": "application/x-widget"],
            ]],
            "UTImportedTypeDeclarations": [["UTTypeIdentifier": "dyn.ah62d4rv4ge80"]],
            "CFBundleDocumentTypes": [["LSItemContentTypes": ["com.adobe.pdf", "com.example.widget"]]],
        ]
        let found = InstalledTypeScanner.entries(fromInfo: info)
        let widget = found.first { $0.match == .type("com.example.widget") }
        // Unknown to the system, so the app's own description and tags are used.
        #expect(widget?.name == "Widget file")
        #expect(widget?.extensions == ["wdg", "widget"])
        #expect(widget?.mimeTypes == ["application/x-widget"])
        #expect(found.contains { $0.match == .type("com.adobe.pdf") })
        #expect(!found.contains { if case .type(let id) = $0.match { id.hasPrefix("dyn.") } else { false } })
        #expect(found.filter { $0.match == .type("com.example.widget") }.count == 1)
    }

    @Test func scanningTheRealApplicationsFolderFindsCommonTypes() {
        let found = InstalledTypeScanner.scan(folders: [URL(fileURLWithPath: "/System/Applications")])
        #expect(!found.isEmpty)
        #expect(found.allSatisfy { $0.group == .all })
    }
}
