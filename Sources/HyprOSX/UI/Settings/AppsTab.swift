import AppKit
import HyprCore
import SwiftUI
import UniformTypeIdentifiers

struct AppsTab: View {
    @ObservedObject var model: AppsModel
    let query: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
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
            .frame(height: 100)
            List(model.filtered) { row in
                AppRowView(row: row, model: model)
            }
            .listStyle(.inset)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.filtered.map(\.id))
            .overlay {
                if model.filtered.isEmpty && !query.isEmpty { Text("No matches").foregroundStyle(.secondary) }
            }
            HStack {
                Spacer()
                Button("Add App…", action: addApp).buttonStyle(.glass)
            }
            .padding(12)
        }
        .onAppear { model.search = query }
        .onChange(of: query) { _, new in model.search = new }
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

private struct AppRowView: View {
    private static let workspaces = (1...10).map(String.init)

    let row: AppRow
    let model: AppsModel

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: row.icon)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).lineLimit(1)
                Text(row.bundleID).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Picker("Mode", selection: Binding(get: { row.mode }, set: { model.setMode($0, for: row.bundleID) })) {
                ForEach(AppMode.allCases, id: \.self) { Text($0 == .standard ? "Default" : $0.rawValue.capitalized).tag($0) }
            }
            .labelsHidden()
            .frame(width: 100)
            Menu(row.workspace.map { "Workspace \($0)" } ?? "Any workspace") {
                Picker("Workspace", selection: Binding(get: { row.workspace }, set: { model.setWorkspace($0, for: row.bundleID) })) {
                    Text("Any").tag(String?.none)
                    ForEach(Self.workspaces, id: \.self) { Text($0).tag(String?.some($0)) }
                    Text("special").tag(String?.some("special"))
                }
                .pickerStyle(.inline)
            }
            .frame(width: 150)
        }
        .padding(.vertical, 2)
    }
}
