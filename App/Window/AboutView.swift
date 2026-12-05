import AppKit
import SwiftUI

/// Lince › About Lince: icon, version, and when and from which commit this copy was built.
struct AboutView: View {
    private let info = Bundle.main.infoDictionary ?? [:]
    @State private var copied = false
    @Environment(\.openWindow) private var openWindow

    private var version: String { info["CFBundleShortVersionString"] as? String ?? "?" }
    private var build: String { info["CFBundleVersion"] as? String ?? "?" }

    private var buildDate: Date? { try? Date(BuildInfo.date, strategy: .iso8601) }

    private var commitText: String? {
        guard !BuildInfo.commit.isEmpty else { return nil }
        return BuildInfo.commit + (BuildInfo.hasLocalChanges ? " + local changes" : "")
    }

    #if DEBUG
    private let configuration = "Debug"
    #else
    private let configuration = "Release"
    #endif

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .accessibilityHidden(true)
            Text("Lince")
                .font(.system(size: 26, weight: .semibold))
                .padding(.top, 6)
            Text("A better Finder")
                .foregroundStyle(.secondary)
                .padding(.top, 2)

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
                row("Version", "\(version) (\(build))")
                if let buildDate {
                    GridRow {
                        Text("Built").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            let relative = Text("·  " + Self.relative(buildDate, now: context.date)).foregroundStyle(.secondary)
                            Text("\(buildDate.formatted(date: .abbreviated, time: .shortened))  \(relative)")
                        }
                    }
                }
                if let commitText { row("Commit", commitText) }
                row("Configuration", configuration)
            }
            .font(.system(size: 12))
            .textSelection(.enabled)
            .padding(.top, 18)

            HStack(spacing: 12) {
                Button(copied ? "Copied" : "Copy Version Info") { copyInfo() }
                Button("Acknowledgements") { openWindow(id: "acknowledgements") }
                Link("Changelog", destination: URL(string: "https://github.com/pantulis/lince/releases")!)
                    .help("Release notes for every version, on GitHub")
            }
            .controlSize(.small)
            .padding(.top, 18)
        }
        .padding(.horizontal, 40)
        .padding(.top, 28)
        .padding(.bottom, 24)
        .frame(width: 380)
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(value)
        }
    }

    private static func relative(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 60 { return "just now" }
        return date.formatted(.relative(presentation: .named, unitsStyle: .wide))
    }

    private func copyInfo() {
        var lines = ["Lince \(version) (\(build)) \(configuration)"]
        if let buildDate { lines.append("Built \(buildDate.formatted(.iso8601))") }
        if let commitText { lines.append("Commit \(commitText)") }
        lines.append("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        copied = true
    }
}
