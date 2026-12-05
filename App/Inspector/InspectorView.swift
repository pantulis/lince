import ImageIO
import LinceCore
import Quartz
import SwiftUI

/// Quick Look preview + metadata for the selection (or a summary for multiple items).
struct InspectorView: View {
    @Environment(AppModel.self) private var app
    let tab: TabModel
    @State private var metadata: [MetadataRow] = []
    @State private var folderSize: Int64?

    var body: some View {
        let selection = tab.selection
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if selection.count > 1 {
                    multiSummary(selection)
                } else {
                    let item = selection.first ?? (try? FileItem(url: tab.url))
                    if let item {
                        single(item)
                    }
                }
            }
            .padding(14)
        }
        .task(id: selection.map(\.url) + [tab.url]) {
            await loadMetadata(for: selection.count == 1 ? selection[0] : (selection.isEmpty ? try? FileItem(url: tab.url) : nil))
        }
    }

    @ViewBuilder
    private func single(_ item: FileItem) -> some View {
        QuickLookPreview(url: item.url)
            .frame(height: 220)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
            .clipShape(RoundedRectangle(cornerRadius: 12))

        VStack(alignment: .leading, spacing: 2) {
            Text(item.name)
                .font(.system(size: 15, weight: .semibold))
                .textSelection(.enabled)
                .lineLimit(3)
            Text("\(KindResolver.kind(for: item)) · \(sizeText(item))")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }

        if let status = tab.tree.cloudStatus[item.id] ?? CloudStatusProvider.status(for: item.url), status != .current {
            HStack(spacing: 8) {
                Image(systemName: "icloud").foregroundStyle(.secondary)
                Text(status.label).font(.system(size: 12))
                Spacer()
                if status == .notDownloaded {
                    Button("Download") { app.download([item.url]) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .controlBackgroundColor)))
        }

        VStack(alignment: .leading, spacing: 0) {
            Text("Information")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)
            ForEach(metadata) { row in
                HStack(alignment: .top) {
                    Text(row.label).foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Text(row.value)
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                        .onTapGesture {
                            if row.copyable { app.copyPaths([URL(fileURLWithPath: row.value)]) }
                        }
                        .help(row.copyable ? "Click to copy" : "")
                }
                .font(.system(size: 12))
                .padding(.vertical, 5)
                Divider()
            }
        }
    }

    private func multiSummary(_ items: [FileItem]) -> some View {
        let files = items.compactMap(\.size).reduce(0, +)
        let folders = items.filter(\.isDirectory).compactMap { tab.tree.folderSizes[$0.id] }.reduce(0, +)
        return VStack(alignment: .leading, spacing: 10) {
            ZStack {
                ForEach(Array(items.prefix(3).enumerated()), id: \.offset) { i, item in
                    Image(nsImage: IconCache.shared.icon(forPath: item.url.path))
                        .resizable()
                        .frame(width: 96, height: 96)
                        .offset(x: CGFloat(i) * 18 - 18, y: CGFloat(i) * -6)
                }
            }
            .frame(height: 160)
            .frame(maxWidth: .infinity)
            Text("\(items.count) items").font(.system(size: 15, weight: .semibold))
            Text("Total size: \(Format.size(files + folders))").foregroundStyle(.secondary)
        }
    }

    private func sizeText(_ item: FileItem) -> String {
        if item.isDirectory {
            if let s = tab.tree.folderSizes[item.id] ?? folderSize { return Format.size(s) }
            return "Calculating…"
        }
        return Format.size(item.size)
    }

    private func loadMetadata(for item: FileItem?) async {
        folderSize = nil
        guard let item else {
            metadata = []
            return
        }
        try? await Task.sleep(for: .milliseconds(60)) // debounce fast arrow-key navigation
        guard !Task.isCancelled else { return }
        let rows = await Task.detached(priority: .userInitiated) { MetadataLoader.load(item) }.value
        guard !Task.isCancelled else { return }
        metadata = rows
        if item.isDirectory, tab.tree.folderSizes[item.id] == nil {
            folderSize = await app.sizer.size(of: item)
        }
    }
}

struct MetadataRow: Identifiable, Sendable {
    let id = UUID()
    let label: String
    let value: String
    var copyable = false
}

enum MetadataLoader {
    nonisolated static func load(_ item: FileItem) -> [MetadataRow] {
        var rows: [MetadataRow] = []
        rows.append(MetadataRow(label: "Kind", value: KindResolver.kind(for: item)))
        if let size = item.size { rows.append(MetadataRow(label: "Size", value: "\(Format.size(size)) (\(size.formatted()) bytes)")) }
        rows.append(MetadataRow(label: "Where", value: item.url.deletingLastPathComponent().path, copyable: true))
        rows.append(MetadataRow(label: "Created", value: Format.longDate(item.created)))
        rows.append(MetadataRow(label: "Modified", value: Format.longDate(item.modified)))
        if let added = item.added { rows.append(MetadataRow(label: "Added", value: Format.longDate(added))) }

        if let md = MDItemCreateWithURL(kCFAllocatorDefault, item.url as CFURL) {
            if let last = MDItemCopyAttribute(md, kMDItemLastUsedDate) as? Date {
                rows.append(MetadataRow(label: "Last opened", value: Format.longDate(last)))
            }
            if let w = MDItemCopyAttribute(md, kMDItemPixelWidth) as? Int, let h = MDItemCopyAttribute(md, kMDItemPixelHeight) as? Int {
                rows.append(MetadataRow(label: "Dimensions", value: "\(w) × \(h)"))
            }
            if let d = MDItemCopyAttribute(md, kMDItemDurationSeconds) as? Double {
                rows.append(MetadataRow(label: "Duration", value: Duration.seconds(d).formatted(.time(pattern: .hourMinuteSecond))))
            }
            if let froms = MDItemCopyAttribute(md, kMDItemWhereFroms) as? [String], let first = froms.first {
                rows.append(MetadataRow(label: "Where from", value: first))
            }
        }
        rows.append(contentsOf: exif(item.url))
        if let tags = try? item.url.resourceValues(forKeys: [.tagNamesKey]).tagNames, !tags.isEmpty {
            rows.append(MetadataRow(label: "Tags", value: tags.joined(separator: ", ")))
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: item.url.path) {
            var owner = attrs[.ownerAccountName] as? String ?? "?"
            #if DEBUG
            // Screenshots: LINCE_OWNER shows a placeholder instead of the real account name.
            if let placeholder = ProcessInfo.processInfo.environment["LINCE_OWNER"] { owner = placeholder }
            #endif
            let perms = (attrs[.posixPermissions] as? NSNumber).map { String($0.intValue, radix: 8) } ?? "?"
            rows.append(MetadataRow(label: "Permissions", value: "\(owner) · \(perms)"))
        }
        if let status = CloudStatusProvider.status(for: item.url) {
            rows.append(MetadataRow(label: "iCloud", value: status.label))
        }
        return rows
    }

    nonisolated private static func exif(_ url: URL) -> [MetadataRow] {
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return [] }
        var rows: [MetadataRow] = []
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        if let make = tiff?[kCGImagePropertyTIFFMake] as? String, let model = tiff?[kCGImagePropertyTIFFModel] as? String {
            rows.append(MetadataRow(label: "Camera", value: model.hasPrefix(make) ? model : "\(make) \(model)"))
        }
        if let lens = exif?[kCGImagePropertyExifLensModel] as? String { rows.append(MetadataRow(label: "Lens", value: lens)) }
        var exposure: [String] = []
        if let f = exif?[kCGImagePropertyExifFNumber] as? Double { exposure.append("ƒ/\(f.formatted(.number.precision(.fractionLength(0...1))))") }
        if let t = exif?[kCGImagePropertyExifExposureTime] as? Double { exposure.append(t < 1 ? "1/\(Int((1 / t).rounded()))s" : "\(t)s") }
        if let iso = (exif?[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first { exposure.append("ISO \(iso)") }
        if !exposure.isEmpty { rows.append(MetadataRow(label: "Exposure", value: exposure.joined(separator: " · "))) }
        if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
           let lat = gps[kCGImagePropertyGPSLatitude] as? Double, let lon = gps[kCGImagePropertyGPSLongitude] as? Double {
            let ns = (gps[kCGImagePropertyGPSLatitudeRef] as? String) ?? "N"
            let ew = (gps[kCGImagePropertyGPSLongitudeRef] as? String) ?? "E"
            rows.append(MetadataRow(label: "Location", value: String(format: "%.4f° %@, %.4f° %@", lat, ns, lon, ew)))
        }
        return rows
    }
}

/// Embedded Quick Look preview (anything Quick Look can show).
struct QuickLookPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .compact)!
        view.autostarts = true
        view.shouldCloseWithWindow = false
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL) as URL? != url {
            view.previewItem = url as NSURL
        }
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        view.close()
    }
}
