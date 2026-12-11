import Foundation
import UniformTypeIdentifiers

/// What a rule applies to. Picked from lists in Settings, never typed.
public enum Match: Hashable, Sendable, Codable {
    /// A file type (UTI), e.g. `com.adobe.pdf`. Also matches every type built on it.
    case type(String)
    /// Files ending in this extension (lower case, no dot). For what macOS has no type for.
    case fileExtension(String)
    /// Folders that aren't packages.
    case folders

    public func matches(_ item: FileItem) -> Bool {
        switch self {
        case .folders:
            return item.isContainer
        case .fileExtension(let ext):
            return !item.isContainer && item.pathExtension.lowercased() == ext
        case .type(let identifier):
            guard let wanted = UTType(identifier), let actual = KindResolver.type(for: item) else { return false }
            return actual.conforms(to: wanted)
        }
    }
}

/// An app a rule opens items in. The bundle identifier is tried first, since apps move.
public struct AppRef: Hashable, Sendable, Codable {
    public var bundleID: String?
    public var path: String

    public init(bundleID: String?, path: String) {
        self.bundleID = bundleID
        self.path = path
    }

    /// Two refs to the same app compare equal here, whichever way they were made.
    var identity: String { bundleID ?? path }
}

/// "Show Open with <app> for <these items>".
public struct OpenRule: Hashable, Sendable, Codable, Identifiable {
    public var id: UUID
    /// `nil` while a new rule is still being filled in.
    public var match: Match?
    public var app: AppRef?

    public init(id: UUID = UUID(), match: Match? = nil, app: AppRef? = nil) {
        self.id = id
        self.match = match
        self.app = app
    }

    /// Every selected item must match, so "Open with X" always opens all of them.
    public func matches(_ items: [FileItem]) -> Bool {
        guard let match, app != nil, !items.isEmpty else { return false }
        return items.allSatisfy(match.matches)
    }
}

public enum OpenRules {
    /// The apps to offer for a selection: one per app, in the order of the rules.
    public static func apps(for items: [FileItem], rules: [OpenRule]) -> [AppRef] {
        var seen = Set<String>()
        var result: [AppRef] = []
        for rule in rules where rule.matches(items) {
            guard let app = rule.app, seen.insert(app.identity).inserted else { continue }
            result.append(app)
        }
        return result
    }
}
