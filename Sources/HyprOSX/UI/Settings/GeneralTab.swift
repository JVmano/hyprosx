import AppKit
import HyprCore
import ServiceManagement
import SwiftUI

struct SystemRow: Identifiable {
    var setting: SystemSetting
    var value: Bool?
    var id: String { setting.id }
    var ok: Bool { setting.isOK(value) }
    var valueText: String {
        guard let value else { return "Default (\(setting.defaultValue ? "on" : "off"))" }
        return value ? "On" : "Off"
    }
}

final class GeneralModel: ObservableObject {
    @Published private(set) var launchAtLogin = false
    @Published private(set) var loginError: String?
    @Published private(set) var trusted = false
    @Published private(set) var appsNotSourced = false
    @Published private(set) var rows: [SystemRow] = []
    @Published private(set) var loggedOutFor: Set<String> = []

    let configFolder: String
    private let notSourced: () -> Bool
    private let onOpenAccessibility: () -> Void
    private let onOpenFolder: () -> Void
    private let onReload: () -> Void
    private let onFixSource: () -> Void

    init(configFolder: String, notSourced: @escaping () -> Bool, onOpenAccessibility: @escaping () -> Void,
         onOpenFolder: @escaping () -> Void, onReload: @escaping () -> Void, onFixSource: @escaping () -> Void) {
        self.configFolder = configFolder
        self.notSourced = notSourced
        self.onOpenAccessibility = onOpenAccessibility
        self.onOpenFolder = onOpenFolder
        self.onReload = onReload
        self.onFixSource = onFixSource
        refresh()
    }

    func refresh() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
        trusted = AXIsProcessTrusted()
        appsNotSourced = notSourced()
        rows = SystemCheck.settings.map { SystemRow(setting: $0, value: SystemPreferences.value($0)) }
    }

    func setLaunchAtLogin(_ on: Bool) {
        loginError = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = error.localizedDescription
        }
        if loginError == nil, on, SMAppService.mainApp.status == .requiresApproval {
            loginError = "Allow HyprOSX in System Settings > General > Login Items."
        }
        refresh()
    }

    func openAccessibility() { onOpenAccessibility() }
    func openFolder() { onOpenFolder() }

    func reload() {
        onReload()
        refresh()
    }

    func fixSource() {
        onFixSource()
        refresh()
    }

    func fix(_ row: SystemRow) {
        SystemPreferences.fix(row.setting)
        if row.setting.restart == .logout { loggedOutFor.insert(row.id) }
        refresh()
    }
}

struct GeneralTab: View {
    @ObservedObject var model: GeneralModel

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                if let error = model.loginError {
                    Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
                }
            }
            Section("Accessibility") {
                LabeledContent("Permission") {
                    HStack {
                        Label(model.trusted ? "Granted" : "Not granted", systemImage: model.trusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(model.trusted ? Color.green : Color.orange)
                        Button("Open System Settings", action: model.openAccessibility)
                    }
                }
            }
            Section("Config folder") {
                LabeledContent("Folder") {
                    HStack {
                        Text(model.configFolder).font(.system(.body, design: .monospaced)).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                        Button("Open", action: model.openFolder)
                        Button("Reload", action: model.reload)
                    }
                }
                if model.appsNotSourced {
                    LabeledContent("apps.conf") {
                        HStack {
                            Text("Not sourced, so its app rules do not apply.").font(.caption)
                            Button("Fix", action: model.fixSource)
                        }
                    }
                }
            }
            Section("macOS settings that conflict with tiling") {
                ForEach(model.rows) { row in
                    LabeledContent {
                        if model.loggedOutFor.contains(row.id) {
                            Text("Log out to apply").font(.caption).foregroundStyle(.secondary)
                        } else if !row.ok {
                            Button("Fix") { model.fix(row) }
                        }
                    } label: {
                        Label {
                            VStack(alignment: .leading) {
                                Text(row.setting.title)
                                Text(row.valueText).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: row.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(row.ok ? Color.green : Color.orange)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refresh() }
    }
}
