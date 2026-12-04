import AppKit
import MarkdownEngine
import MarkdownEngineCodeBlocks
import MarkdownEngineLatex
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Lince's built-in Markdown previewer: Space on a Markdown file opens it here, rendered and
/// read-only, instead of in Quick Look. Like Quick Look, the window follows the file list's
/// selection while it's open, and Space or Esc closes it. It reloads when the file changes.
final class MarkdownPreview {
    static let shared = MarkdownPreview()

    private var panel: MarkdownPreviewPanel?
    private let model = MarkdownPreviewModel()

    var isVisible: Bool { panel?.isVisible == true }

    static func isMarkdown(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ["md", "markdown", "mdown", "mkd", "mkdn", "mdwn", "mdtxt", "mdtext"].contains(ext) { return true }
        if let type = UTType(filenameExtension: ext), let markdown = UTType("net.daringfireball.markdown") {
            return type.conforms(to: markdown)
        }
        return false
    }

    func show(_ url: URL) {
        model.load(url)
        let panel = self.panel ?? makePanel()
        panel.title = url.lastPathComponent
        panel.representedURL = url
        if !panel.isVisible {
            // Don't take focus: the file list keeps the keyboard, so arrows change the file
            // and Space closes the preview, as with Quick Look.
            panel.orderFront(nil)
        }
    }

    func close() {
        panel?.orderOut(nil)
        model.stop()
    }

    func toggle(_ url: URL) {
        if isVisible { close() } else { show(url) }
    }

    private func makePanel() -> MarkdownPreviewPanel {
        let panel = MarkdownPreviewPanel(model: model) { [weak self] in self?.close() }
        self.panel = panel
        return panel
    }
}

// MARK: - Model

@Observable
final class MarkdownPreviewModel {
    private(set) var url: URL?
    private(set) var text = ""
    private(set) var error: String?
    var showsSource = false

    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?

    static let maxBytes = 8 * 1024 * 1024

    func load(_ url: URL) {
        if url != self.url {
            self.url = url
            watch(url)
        }
        read()
    }

    func stop() {
        watcher?.cancel()
        watcher = nil
        url = nil
    }

    private func read() {
        guard let url else { return }
        do {
            let size = (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= Self.maxBytes else {
                error = "This file is too large to preview (\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)))."
                text = ""
                return
            }
            var encoding = String.Encoding.utf8
            let contents = try (try? String(contentsOf: url, encoding: .utf8))
                ?? String(contentsOf: url, usedEncoding: &encoding)
            error = nil
            if contents != text { text = contents }
        } catch {
            self.error = "Couldn't read “\(url.lastPathComponent)”: \(error.localizedDescription)"
            text = ""
        }
    }

    /// Reloads when the file is written. Editors that save by replacing the file (rename/delete)
    /// end the watch, so it's re-armed on the new file at the same path.
    private func watch(_ url: URL) {
        watcher?.cancel()
        watcher = nil
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source, self.url == url else { return }
            let replaced = !source.data.isDisjoint(with: [.delete, .rename])
            if replaced {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    guard let self, self.url == url else { return }
                    self.watch(url)
                    self.read()
                }
            } else {
                self.read()
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }
}

// MARK: - Window

final class MarkdownPreviewPanel: NSPanel {
    private let onClose: () -> Void

    init(model: MarkdownPreviewModel, onClose: @escaping () -> Void) {
        self.onClose = onClose
        super.init(contentRect: NSRect(x: 0, y: 0, width: 780, height: 860),
                   styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = false
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = true
        isReleasedWhenClosed = false
        titlebarAppearsTransparent = false
        minSize = NSSize(width: 420, height: 300)
        let host = NSHostingController(rootView: MarkdownPreviewView(model: model))
        host.sizingOptions = []
        host.sceneBridgingOptions = [.toolbars]
        contentViewController = host
        setContentSize(NSSize(width: 780, height: 860))
        center()
        setFrameAutosaveName("LinceMarkdownPreview")
    }

    override func close() {
        super.close()
        onClose()
    }

    /// Space and Esc close the preview even when it has focus, like Quick Look.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if flags.isEmpty, event.keyCode == 49 || event.keyCode == 53 {
                onClose()
                return
            }
        }
        super.sendEvent(event)
    }
}

// MARK: - Content

struct MarkdownPreviewView: View {
    @Bindable var model: MarkdownPreviewModel

    var body: some View {
        VStack(spacing: 0) {
            if let error = model.error {
                ContentUnavailableView("Can't Preview", systemImage: "doc.questionmark", description: Text(error))
            } else if let url = model.url {
                NativeTextViewWrapper(
                    text: Binding(get: { model.text }, set: { _ in }),
                    configuration: Self.configuration(for: url, source: model.showsSource),
                    fontSize: 15,
                    documentId: url.path,
                    isEditable: false,
                    onLinkClick: { MarkdownPreviewLinks.open($0, from: url) }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Picker("Mode", selection: $model.showsSource) {
                    Label("Preview", systemImage: "doc.richtext").tag(false)
                    Label("Source", systemImage: "chevron.left.forwardslash.chevron.right").tag(true)
                }
                .pickerStyle(.segmented)
                .help("Show the rendered document or its Markdown source")
            }
            if let url = model.url {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Label("Open in \(Self.defaultAppName(for: url))", systemImage: "square.and.pencil")
                    }
                    .help("Edit in \(Self.defaultAppName(for: url))")
                }
            }
        }
    }

    private static func configuration(for document: URL, source: Bool) -> MarkdownEditorConfiguration {
        var config = MarkdownEditorConfiguration.default
        config.readingWidth = 720
        config.rawSourceMode = source
        config.extensions = [StrikethroughExtension(), HighlightExtension()]
        config.services = MarkdownEditorServices(
            images: LocalImageProvider(base: document.deletingLastPathComponent()),
            syntaxHighlighter: Self.highlighter,
            latex: Self.latex
        )
        return config
    }

    // Shared so every document reuses one JavaScript context and one formula cache.
    private static let highlighter = HighlightJSBridge()
    private static let latex = SwiftMathBridge()

    private static func defaultAppName(for url: URL) -> String {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: url) else { return "Default App" }
        return FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }
}

// MARK: - Images and links

/// Loads images referenced by the document: `![alt](path)` relative to its folder, absolute
/// paths and file URLs, and Obsidian-style `![[name]]` looked up next to the document.
/// Remote images aren't fetched.
nonisolated struct LocalImageProvider: EmbeddedImageProvider {
    let base: URL

    func image(for reference: EmbeddedImageRequest) -> NSImage? {
        guard let url = resolve(reference.name) else { return nil }
        return NSImage(contentsOf: url)
    }

    func fingerprint() -> AnyHashable { base.path }

    private func resolve(_ raw: String) -> URL? {
        var name = raw.trimmingCharacters(in: .whitespaces)
        // `![alt](path "title")`
        if let space = name.firstIndex(of: " "), name[space...].contains("\"") { name = String(name[..<space]) }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        if let url = URL(string: name), let scheme = url.scheme?.lowercased() {
            return scheme == "file" ? url : nil
        }
        let path = name.removingPercentEncoding ?? name
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path)
            : path.hasPrefix("~") ? URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            : base.appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

enum MarkdownPreviewLinks {
    /// Web and mail links open in the browser or mail app. Relative links resolve against the
    /// document's folder: Markdown files open in the preview, folders in Lince, anything else
    /// in its default app.
    static func open(_ link: String, from document: URL) {
        let trimmed = link.trimmingCharacters(in: .whitespaces)
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme != "file" {
            NSWorkspace.shared.open(url)
            return
        }
        var path = trimmed
        if let hash = path.firstIndex(of: "#") { path = String(path[..<hash]) }
        guard !path.isEmpty else { return }   // in-document anchor
        let target: URL
        if let url = URL(string: path), url.scheme?.lowercased() == "file" {
            target = url
        } else {
            let decoded = path.removingPercentEncoding ?? path
            target = decoded.hasPrefix("/") ? URL(fileURLWithPath: decoded)
                : document.deletingLastPathComponent().appendingPathComponent(decoded).standardizedFileURL
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir) else {
            NSSound.beep()
            return
        }
        if isDir.boolValue {
            MarkdownPreview.shared.close()
            AppModel.shared.go(to: target)
        } else if MarkdownPreview.isMarkdown(target) {
            MarkdownPreview.shared.show(target)
        } else {
            NSWorkspace.shared.open(target)
        }
    }
}
