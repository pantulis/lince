import AppKit
import LinceCore
import SwiftUI
import UniformTypeIdentifiers

/// Reads the drag in progress and applies `DropPolicy` with the current modifier keys.
@MainActor
enum FileDrag {
    /// File URLs on the drag pasteboard. Read directly: it's available synchronously while dragging,
    /// whereas item providers load asynchronously (and never completed for drags within Lince).
    static func urls() -> [URL] {
        (NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self],
                                               options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    static func action(_ urls: [URL], to destination: URL,
                       allowed: Set<DropAction> = Set(DropAction.allCases)) -> DropAction? {
        let flags = NSEvent.modifierFlags
        return DropPolicy.action(sources: urls, destination: destination,
                                 option: flags.contains(.option), command: flags.contains(.command), allowed: allowed)
    }

    /// The drag-cursor badge for an action: "+" for copies and aliases, none for moves.
    static func proposal(_ action: DropAction?) -> DropProposal {
        switch action {
        case .move?: DropProposal(operation: .move)
        case .copy?, .alias?: DropProposal(operation: .copy)
        case nil: DropProposal(operation: .forbidden)
        }
    }
}

/// Runs an action after the pointer rests on a drop target for a moment, like Finder's
/// spring-loaded folders.
@MainActor
final class SpringLoader {
    private var task: Task<Void, Never>?
    private var key: AnyHashable?

    func arm(_ key: AnyHashable, delay: Duration = .milliseconds(700), _ action: @escaping @MainActor () -> Void) {
        guard self.key != key else { return }
        cancel()
        self.key = key
        task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.key = nil
            action()
        }
    }

    func cancel(_ key: AnyHashable? = nil) {
        if let key, key != self.key { return }
        task?.cancel()
        task = nil
        self.key = nil
    }
}

/// Drop target for a folder (sidebar rows, location bar crumbs, tabs): moves, copies or makes
/// aliases of dropped files following `DropPolicy`, and shows the matching cursor badge.
struct FolderDropDelegate: DropDelegate {
    let destination: URL
    let operations: OperationCenter
    /// The window the target is in.
    let window: WindowModel
    /// Called with true while a drop here would do something, false otherwise.
    var onTarget: (Bool) -> Void = { _ in }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL]) }

    func dropEntered(info: DropInfo) { _ = dropUpdated(info: info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let action = FileDrag.action(FileDrag.urls(), to: destination)
        onTarget(action != nil)
        return FileDrag.proposal(action)
    }

    func dropExited(info: DropInfo) { onTarget(false) }

    func performDrop(info: DropInfo) -> Bool {
        onTarget(false)
        let urls = FileDrag.urls()
        guard let action = FileDrag.action(urls, to: destination) else { return false }
        operations.drop(urls, to: destination, action: action, window: window)
        return true
    }
}
