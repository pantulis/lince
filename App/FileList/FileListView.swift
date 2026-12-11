import AppKit
import LinceCore
import SwiftUI

/// SwiftUI wrapper for a tab's AppKit outline view.
struct FileListRepresentable: NSViewControllerRepresentable {
    let tab: TabModel
    /// Whether the list is on screen: its tab is selected.
    let isActive: Bool
    /// Whether it should have the keyboard: on screen and in the focused pane.
    let isFocused: Bool

    func makeNSViewController(context: Context) -> FileListViewController {
        FileListViewController(tab: tab)
    }

    func updateNSViewController(_ controller: FileListViewController, context: Context) {
        controller.view.isHidden = !isActive
        let shown = isActive && context.coordinator.wasActive == false
        if isFocused, shown {
            DispatchQueue.main.async { controller.focus() }
        }
        context.coordinator.wasActive = isActive
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var wasActive: Bool?
    }
}

/// The list plus loading / error / empty overlays.
struct FileListContainer: View {
    let tab: TabModel
    let isActive: Bool
    let isFocused: Bool
    @State private var showSpinner = false

    var body: some View {
        ZStack {
            FileListRepresentable(tab: tab, isActive: isActive, isFocused: isFocused)
            if isActive {
                overlay
            }
        }
        .task(id: tab.tree.rootState) {
            showSpinner = false
            guard tab.tree.rootState == .loading else { return }
            try? await Task.sleep(for: .milliseconds(200))
            if tab.tree.rootState == .loading { showSpinner = true }
        }
    }

    @ViewBuilder
    private var overlay: some View {
        switch tab.tree.rootState {
        case .loading where showSpinner:
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Loading…").foregroundStyle(.secondary)
                Button("Cancel") { tab.goBack() }.disabled(!tab.canGoBack)
            }
        case .failed(let message):
            ContentUnavailableView {
                Label(message.contains("permission") ? "No Permission" : "Can't Open Folder",
                      systemImage: message.contains("permission") ? "lock" : "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Retry") { tab.tree.load(tab.tree.root) }
                if message.contains("permission") {
                    Button("Open Privacy Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                    }
                }
            }
        case .loaded where tab.tree.itemCount == 0:
            Text(tab.tree.filter.isEmpty ? "Folder is empty" : "No items match “\(tab.tree.filter)”")
                .foregroundStyle(.secondary)
                .allowsHitTesting(false)
        default:
            EmptyView()
        }
    }
}
