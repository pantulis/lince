import LinceCore
import SwiftUI

/// View › Show View Options (⌘J): a floating panel with the file list's view settings, like
/// Finder's. The settings are global and also appear in Settings › View.
struct ViewOptionsPanel: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ViewOptionsForm()
            .frame(width: 300)
            .fixedSize(horizontal: false, vertical: true)
            .onAppear { app.isViewOptionsOpen = true }
            .onDisappear { app.isViewOptionsOpen = false }
    }
}

/// The view settings, shared by the View Options panel and Settings › View. Every control goes
/// through `AppModel`, so open tabs update immediately.
struct ViewOptionsForm: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let prefs = app.prefs
        Form {
            Section {
                Picker("Sort by:", selection: Binding(
                    get: { Column.allCases.first { $0.sortKey == prefs.sortOrder.key } ?? .name },
                    set: { app.setSort(key: $0.sortKey) })) {
                    ForEach(Column.allCases) { Text($0.title).tag($0) }
                }
                Picker("Order:", selection: Binding(
                    get: { prefs.sortOrder.ascending },
                    set: { app.setSort(key: prefs.sortOrder.key, ascending: $0) })) {
                    Text("Ascending").tag(true)
                    Text("Descending").tag(false)
                }
                Toggle("Keep folders on top", isOn: Binding(
                    get: { prefs.sortOrder.foldersFirst },
                    set: { if $0 != prefs.sortOrder.foldersFirst { app.toggleFoldersFirst() } }))
            }
            Section {
                Picker("Text size:", selection: Binding(
                    get: { Int(prefs.listTextSize) }, set: { app.setListTextSize(Double($0)) })) {
                    ForEach(10...16, id: \.self) { Text("\($0) pt").tag($0) }
                }
                Picker("Icon size:", selection: Binding(
                    get: { prefs.listIconSize }, set: { app.setListIconSize($0) })) {
                    ForEach(ListIconSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section("Show columns") {
                ForEach(Column.allCases.filter { $0 != .name }) { column in
                    Toggle(column.title, isOn: Binding(
                        get: { prefs.visibleColumns.contains(column) },
                        set: { app.setColumnVisible(column, $0) }))
                }
            }
            Section {
                Toggle("Use relative dates", isOn: Binding(
                    get: { prefs.relativeDates }, set: { app.setRelativeDates($0) }))
                Toggle("Calculate all sizes", isOn: Binding(
                    get: { prefs.calculateFolderSizes }, set: { app.setCalculateFolderSizes($0) }))
                Toggle("Show icon preview", isOn: Binding(
                    get: { prefs.iconPreviews }, set: { app.setIconPreviews($0) }))
                Toggle("Show “..” to go to the enclosing folder", isOn: Binding(
                    get: { prefs.showParentRow }, set: { app.setShowParentRow($0) }))
                Toggle("Show hidden files", isOn: Binding(
                    get: { prefs.showHidden }, set: { if $0 != prefs.showHidden { app.toggleHidden() } }))
                Toggle("Show filename extensions", isOn: Binding(
                    get: { prefs.showExtensions }, set: { if $0 != prefs.showExtensions { app.toggleExtensions() } }))
            } footer: {
                Text("These settings apply to every folder. Lince never writes .DS_Store files.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
