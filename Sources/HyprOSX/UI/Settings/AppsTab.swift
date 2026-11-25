import AppKit
import HyprCore
import SwiftUI
import UniformTypeIdentifiers

private struct EditTarget: Identifiable {
    enum Field { case mode, workspace }

    let id: String
    let field: Field
}

struct AppsTab: View {
    @ObservedObject var model: AppsModel
    let query: String
    @State private var editing: EditTarget?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let rows = model.filtered(by: query)
        VStack(spacing: 0) {
            Form {
                Section("New windows") {
                    Picker("Open as", selection: Binding(get: { model.newWindowsFloat }, set: { model.setNewWindowsFloat($0) })) {
                        Text("Tile").tag(false)
                        Text("Float").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
            List(rows) { row in
                AppRowView(row: row) { editing = EditTarget(id: row.bundleID, field: $0) }
            }
            .listStyle(.inset)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: rows.map(\.id))
            .overlay {
                if rows.isEmpty && !query.isEmpty { Text("No matches").foregroundStyle(.secondary) }
            }
            HStack {
                Spacer()
                Button("Add App…", action: addApp).buttonStyle(.glass)
            }
            .padding(12)
        }
        .popover(item: $editing, arrowEdge: .bottom) { target in
            switch target.field {
            case .mode: ModePicker(model: model, bundleID: target.id) { editing = nil }
            case .workspace: WorkspacePicker(model: model, bundleID: target.id) { editing = nil }
            }
        }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            model.add(appAt: url)
        }
    }
}

private struct WorkspacePicker: View {
    private static let workspaces = (1...10).map(String.init)

    @ObservedObject var model: AppsModel
    let bundleID: String
    let done: () -> Void

    var body: some View {
        Picker("Workspace", selection: Binding(get: { model.rows.first { $0.bundleID == bundleID }?.workspace },
                                              set: { model.setWorkspace($0, for: bundleID); done() })) {
            Text("Any").tag(String?.none)
            ForEach(Self.workspaces, id: \.self) { Text($0).tag(String?.some($0)) }
            Text("special").tag(String?.some("special"))
        }
        .pickerStyle(.inline)
        .labelsHidden()
        .padding(8)
    }
}

private struct ModePicker: View {
    @ObservedObject var model: AppsModel
    let bundleID: String
    let done: () -> Void

    var body: some View {
        Picker("Mode", selection: Binding(get: { model.rows.first { $0.bundleID == bundleID }?.mode ?? .standard },
                                         set: { model.setMode($0, for: bundleID); done() })) {
            ForEach(AppMode.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        .pickerStyle(.inline)
        .labelsHidden()
        .padding(8)
    }
}

private extension AppMode {
    var label: String { self == .standard ? "Default" : rawValue.capitalized }
}

private struct AppRowView: View {
    let row: AppRow
    let edit: (EditTarget.Field) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: row.icon)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).lineLimit(1)
                Text(row.bundleID).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button(row.mode.label) { edit(.mode) }
                .buttonStyle(.borderless)
                .frame(width: 100)
                .accessibilityLabel("Mode")
                .accessibilityValue(row.mode.label)
            Button(row.workspace.map { "Workspace \($0)" } ?? "Any workspace") { edit(.workspace) }
                .buttonStyle(.borderless)
                .frame(width: 150)
                .accessibilityLabel("Workspace")
                .accessibilityValue(row.workspace ?? "Any workspace")
        }
        .padding(.vertical, 2)
    }
}
