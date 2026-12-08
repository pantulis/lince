import LinceCore
import SwiftUI

/// Queue popover: active jobs with progress, speed and ETA; pause/resume/cancel; finished jobs with Undo.
struct OperationsPopover: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let ops = app.operations
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Operations").font(.headline)
                Spacer()
                if ops.hasActive {
                    Button("Pause All") { ops.pauseAll() }.buttonStyle(.link)
                }
                if ops.jobs.contains(where: { !$0.state.isActive }) {
                    Button("Clear") { ops.clearFinished() }.buttonStyle(.link)
                }
            }
            .padding(.bottom, 2)
            ForEach(ops.jobs) { job in
                JobRow(job: job)
            }
        }
        .padding(12)
        .frame(width: 440)
    }
}

struct JobRow: View {
    @Environment(AppModel.self) private var app
    let job: FileJob

    var body: some View {
        let ops = app.operations
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(tint).frame(width: 18)
                Text(job.title).lineLimit(2).font(.system(size: 12.5))
                Spacer()
                switch job.state {
                case .running:
                    Button { ops.pause(job) } label: { Image(systemName: "pause.fill") }
                        .buttonStyle(.borderless).accessibilityLabel("Pause")
                    Button { ops.cancel(job) } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).accessibilityLabel("Cancel")
                case .paused:
                    Button { ops.resume(job) } label: { Image(systemName: "play.fill") }
                        .buttonStyle(.borderless).accessibilityLabel("Resume")
                    Button { ops.cancel(job) } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).accessibilityLabel("Cancel")
                case .queued:
                    Text("Queued").font(.caption).foregroundStyle(.secondary)
                    Button { ops.cancel(job) } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).accessibilityLabel("Cancel")
                case .waiting:
                    Text("Needs your answer").font(.caption).foregroundStyle(.orange)
                case .finished, .failed, .cancelled:
                    EmptyView()
                }
            }
            if job.state.isActive, let snap = job.snapshot {
                ProgressView(value: snap.fraction).controlSize(.small)
                HStack {
                    if snap.totalBytes > 0 {
                        Text("\(Format.size(snap.doneBytes)) of \(Format.size(snap.totalBytes))")
                        if job.bytesPerSecond > 0 { Text("· \(Format.size(Int64(job.bytesPerSecond)))/s") }
                    } else {
                        Text("\(snap.completedItems) of \(snap.totalItems) items")
                    }
                    Spacer()
                    if job.state == .paused {
                        Text("Paused")
                    } else if let left = job.secondsLeft {
                        Text("About \(Duration.seconds(left).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))) left")
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                if !snap.currentName.isEmpty {
                    Text(snap.currentName).font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                }
            }
            ForEach(job.errors.prefix(3)) { err in
                Text("\(err.url.lastPathComponent): \(err.message)")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
            if job.errors.count > 3 {
                Text("and \(job.errors.count - 3) more errors").font(.system(size: 11)).foregroundStyle(.red)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(job.state == .waiting ? Color.orange.opacity(0.12) : Color.primary.opacity(job.state.isActive ? 0.05 : 0)))
    }

    private var icon: String {
        switch job.state {
        case .finished: "checkmark.circle.fill"
        case .failed: "exclamationmark.circle.fill"
        case .cancelled: "xmark.circle"
        case .waiting: "exclamationmark.triangle.fill"
        default: job.symbol
        }
    }

    private var tint: Color {
        switch job.state {
        case .finished: .green
        case .failed: .red
        case .waiting: .orange
        case .cancelled: .secondary
        default: .accentColor
        }
    }
}

/// Finder-like name conflict dialog with "Apply to all".
struct ConflictSheet: View {
    @Environment(AppModel.self) private var app
    let request: ConflictRequest
    @State private var applyToAll = false

    var body: some View {
        let c = request.conflict
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("An item named “\(c.existing.lastPathComponent)” already exists in “\(TabModel.displayName(c.existing.deletingLastPathComponent()))”.")
                    .font(.system(size: 14, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(request.jobTitle).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                side("Existing", url: c.existing, size: c.existingSize, date: c.existingModified,
                     newer: (c.existingModified ?? .distantPast) > (c.sourceModified ?? .distantPast))
                side("Incoming", url: c.source, size: c.sourceSize, date: c.sourceModified,
                     newer: (c.sourceModified ?? .distantPast) > (c.existingModified ?? .distantPast))
            }
            if c.bothDirectories {
                Text("Merge keeps both folders’ contents and asks again for any files that clash.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Toggle("Apply to all conflicts in this operation", isOn: $applyToAll)
            HStack {
                Button("Stop") { request.resume(.stop, false) }
                Spacer()
                Button("Skip") { request.resume(.skip, applyToAll) }
                Button("Keep Both") { request.resume(.keepBoth, applyToAll) }
                if c.bothDirectories {
                    Button("Replace") { request.resume(.replace, applyToAll) }
                    Button("Merge") { request.resume(.merge, applyToAll) }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Replace") { request.resume(.replace, applyToAll) }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 560)
    }

    private func side(_ title: String, url: URL, size: Int64?, date: Date?, newer: Bool) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: IconCache.shared.icon(forPath: url.path)).resizable().frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(title).bold()
                    if newer { Text("(newer)").foregroundStyle(Color.accentColor) }
                }
                Text(size.map(Format.size) ?? "Folder").foregroundStyle(.secondary)
                Text(Format.date(date)).foregroundStyle(.secondary)
            }
            .font(.system(size: 12))
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
    }
}

/// First-run explanation of Full Disk Access.
struct FullDiskAccessSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(WindowModel.self) private var window

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Give Lince Full Disk Access", systemImage: "lock.shield").font(.title3.bold())
            Text("To browse every folder on your Mac like Finder does (including protected places such as Mail, Safari and other apps' data), allow Lince in System Settings › Privacy & Security › Full Disk Access.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Without it, protected folders show “No Permission”. You can change this at any time.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Not Now") {
                    app.prefs.remindFullDiskAccess = false
                    window.showFullDiskAccessSheet = false
                }
                Spacer()
                Button("Open System Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                    app.prefs.remindFullDiskAccess = false
                    window.showFullDiskAccessSheet = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 460)
    }
}
