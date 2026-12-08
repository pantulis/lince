import LinceCore
import SwiftUI

/// Back/forward, location bar, filter/search field, operations indicator and view toggles.
struct ToolbarView: View {
    @Environment(AppModel.self) private var app
    @Environment(WindowModel.self) private var window
    let tab: TabModel
    @FocusState private var searchFocused: Bool
    @State private var showOperations = false

    var body: some View {
        @Bindable var tab = tab
        HStack(spacing: 10) {
            Button { window.setSidebarVisible(!window.sidebarVisible) } label: {
                Image(systemName: "sidebar.left")
                    .symbolVariant(window.sidebarVisible ? .fill : .none)
            }
            .buttonStyle(.borderless)
            .help(window.sidebarVisible ? "Hide Sidebar (⌃⌘S)" : "Show Sidebar (⌃⌘S)")
            .accessibilityLabel(window.sidebarVisible ? "Hide sidebar" : "Show sidebar")

            ControlGroup {
                Button { tab.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(!tab.canGoBack)
                    .help("Back (⌘[)")
                    .accessibilityLabel("Back")
                Button { tab.goForward() } label: { Image(systemName: "chevron.right") }
                    .disabled(!tab.canGoForward)
                    .help("Forward (⌘])")
                    .accessibilityLabel("Forward")
            }
            .controlGroupStyle(.navigation)
            .fixedSize()

            LocationBarView(tab: tab)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(tab.searchScope == .filter ? "Filter (⌘F)" : "Search", text: $tab.searchText)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onKeyPress(.escape) {
                        tab.clearSearch()
                        tab.listController?.focus()
                        return .handled
                    }
                    .onSubmit { tab.listController?.focus() }
                    .accessibilityLabel("Filter or search")
                if !tab.searchText.isEmpty {
                    Button {
                        tab.clearSearch()
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 230, height: 30)
            .background(Capsule().fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(Capsule().strokeBorder(searchFocused ? Color.accentColor : Color.primary.opacity(0.12),
                                            lineWidth: searchFocused ? 1.5 : 0.5))
            .onChange(of: window.focusSearchToken) { searchFocused = true }

            if !app.operations.jobs.isEmpty {
                Button {
                    showOperations.toggle()
                } label: {
                    OperationsIndicator()
                }
                .buttonStyle(.borderless)
                .help("File operations")
                .popover(isPresented: $showOperations, arrowEdge: .bottom) {
                    OperationsPopover()
                }
            }

            Button { app.toggleHidden() } label: {
                Image(systemName: app.prefs.showHidden ? "eye" : "eye.slash")
            }
            .buttonStyle(.borderless)
            .help(app.prefs.showHidden ? "Hide hidden files (⇧⌘.)" : "Show hidden files (⇧⌘.)")
            .accessibilityLabel("Show hidden files")

            Button { window.inspectorVisible.toggle() } label: {
                Image(systemName: "sidebar.right")
                    .symbolVariant(window.inspectorVisible ? .fill : .none)
            }
            .buttonStyle(.borderless)
            .help("Inspector (⇧⌘P)")
            .accessibilityLabel("Toggle inspector")
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12)
        .frame(height: 46)
    }
}

struct OperationsIndicator: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let ops = app.operations
        HStack(spacing: 5) {
            if ops.hasActive {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.15), lineWidth: 2.5)
                    Circle().trim(from: 0, to: max(0.03, ops.overallFraction))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 16, height: 16)
                Text("\(ops.activeJobs.count)").font(.system(size: 12, weight: .semibold)).monospacedDigit()
            } else {
                Image(systemName: ops.jobs.contains { $0.state == .failed } ? "exclamationmark.circle" : "checkmark.circle")
            }
        }
        .padding(.horizontal, 6)
        .accessibilityLabel(ops.hasActive ? "\(ops.activeJobs.count) file operations running" : "File operations")
    }
}

/// Scope buttons shown under the toolbar while searching.
struct SearchScopeBar: View {
    let tab: TabModel

    var body: some View {
        @Bindable var tab = tab
        HStack(spacing: 8) {
            Text("Search:").foregroundStyle(.secondary)
            Picker("Scope", selection: $tab.searchScope) {
                Text("“\(tab.title)” (filter)").tag(SearchScope.filter)
                Text("“\(tab.title)” and subfolders").tag(SearchScope.subfolders)
                Text("This Mac").tag(SearchScope.mac)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
            if let s = tab.spotlight {
                if s.isGathering { ProgressView().controlSize(.small) }
                Text("\(s.results.count) results").foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 16)
        .frame(height: 36)
    }
}
