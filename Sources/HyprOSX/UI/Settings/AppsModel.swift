import AppKit
import HyprCore

struct AppRow: Identifiable {
    var bundleID: String
    var name: String
    var icon: NSImage
    var mode: AppMode
    var workspace: String?
    var id: String { bundleID }
}

final class AppsModel: ObservableObject {
    private static let iconSize = NSSize(width: 28, height: 28)

    @Published private(set) var rows: [AppRow] = []
    @Published private(set) var newWindowsFloat = true
    @Published var search = ""

    private let read: () -> AppsConfig?
    private let isTracked: (NSRunningApplication) -> Bool
    private let onMode: (AppMode, String) -> Void
    private let onWorkspace: (String?, String) -> Void
    private let onNewWindowsFloat: (Bool) -> Void
    private var added: Set<String> = []
    private var details: [String: (name: String, icon: NSImage)] = [:]

    init(read: @escaping () -> AppsConfig?, isTracked: @escaping (NSRunningApplication) -> Bool,
         onMode: @escaping (AppMode, String) -> Void, onWorkspace: @escaping (String?, String) -> Void,
         onNewWindowsFloat: @escaping (Bool) -> Void) {
        self.read = read
        self.isTracked = isTracked
        self.onMode = onMode
        self.onWorkspace = onWorkspace
        self.onNewWindowsFloat = onNewWindowsFloat
        refresh()
    }

    var filtered: [AppRow] { filtered(by: search) }

    func filtered(by search: String) -> [AppRow] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return rows }
        return rows.filter { $0.name.localizedCaseInsensitiveContains(query) || $0.bundleID.localizedCaseInsensitiveContains(query) }
    }

    func setMode(_ mode: AppMode, for bundleID: String) {
        onMode(mode, bundleID)
        refresh()
    }

    func setWorkspace(_ workspace: String?, for bundleID: String) {
        onWorkspace(workspace, bundleID)
        refresh()
    }

    func setNewWindowsFloat(_ on: Bool) {
        onNewWindowsFloat(on)
        refresh()
    }

    func add(appAt url: URL) {
        guard let id = Bundle(url: url)?.bundleIdentifier else { return }
        added.insert(id)
        refresh()
    }

    func refresh() {
        let config = read() ?? AppsConfig()
        newWindowsFloat = config.newWindowsFloat
        var running: [String: NSRunningApplication] = [:]
        for app in NSWorkspace.shared.runningApplications where isTracked(app) {
            if let id = app.bundleIdentifier { running[id] = app }
        }
        let ids = Set(running.keys).union(config.modes.keys).union(config.workspaces.keys).union(added)
        rows = ids.map { id in
            let info = detail(id, running: running[id])
            return AppRow(bundleID: id, name: info.name, icon: info.icon, mode: config.mode(of: id), workspace: config.workspaces[id])
        }.sorted {
            let (a, b) = ($0.name.lowercased(), $1.name.lowercased())
            return a == b ? $0.bundleID < $1.bundleID : a < b
        }
    }

    private func detail(_ id: String, running: NSRunningApplication?) -> (name: String, icon: NSImage) {
        if let cached = details[id] { return cached }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        let icon = url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .applicationBundle)
        icon.size = Self.iconSize
        var name = running?.localizedName ?? url.map { FileManager.default.displayName(atPath: $0.path) } ?? id
        if name.hasSuffix(".app") { name.removeLast(4) }
        let info = (name: name, icon: icon)
        details[id] = info
        return info
    }
}
