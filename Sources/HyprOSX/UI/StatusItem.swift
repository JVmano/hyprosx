import AppKit
import HyprCore

struct StatusWorkspace {
    var id: Int
    var name: String
    var active: Bool
}

struct StatusState {
    var title = "HyprOSX"
    var trusted = true
    var paused = false
    var workspaces: [StatusWorkspace] = []
    var errors: [String] = []
    var frontApp: (name: String, bundleID: String, mode: AppMode)?
    var reason: String?
    var secureInputApp: String?
    var systemHint = false
}

final class StatusItem: NSObject, NSMenuDelegate {
    private static let shownErrors = 5
    private static let errorWidth = 120

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var state: (_ full: Bool) -> StatusState = { _ in StatusState() }
    var onWorkspace: (Int) -> Void = { _ in }
    var onReload: () -> Void = {}
    var onOpenConfigFolder: () -> Void = {}
    var onTogglePause: () -> Void = {}
    var onGrantAccessibility: () -> Void = {}
    var onAppMode: (String, AppMode) -> Void = { _, _ in }
    var onSettings: (() -> Void)?
    var onSystemHint: () -> Void = {}
    var onHintSeen: () -> Void = {}
    private var hintShown = false
    var onErrors: ([String]) -> Void = { _ in }

    override init() {
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        update()
    }

    func update() {
        let s = state(false)
        onErrors(s.errors)
        showTitle(s)
    }

    private func showTitle(_ s: StatusState) {
        let font = NSFont.menuBarFont(ofSize: 0)
        let lock = s.secureInputApp == nil ? "" : " 🔒"
        let title = NSMutableAttributedString(string: (s.trusted ? s.title : "HyprOSX ⚠︎") + lock, attributes: [.font: font])
        if !s.errors.isEmpty {
            title.append(NSAttributedString(string: " ●", attributes: [.font: font, .foregroundColor: NSColor.systemRed]))
        }
        guard item.button?.attributedTitle != title else { return }
        item.button?.attributedTitle = title
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let s = state(true)
        showTitle(s)
        menu.removeAllItems()
        menu.autoenablesItems = false
        hintShown = s.systemHint
        if s.systemHint {
            menu.addItem(entry("macOS settings conflict with tiling: open Settings", #selector(openSystemHint)))
            menu.addItem(.separator())
        }
        if let app = s.secureInputApp {
            menu.addItem(info("Secure Input is on (\(app)): keybinds are blocked"))
            menu.addItem(.separator())
        }
        if !s.trusted {
            menu.addItem(entry("Grant Accessibility Access…", #selector(grant)))
            menu.addItem(.separator())
        }
        if let front = s.frontApp {
            menu.addItem(info("\(front.name) (\(front.bundleID))"))
            for mode in AppMode.allCases {
                let item = entry(Self.label(mode), #selector(pickMode(_:)))
                item.representedObject = [front.bundleID, mode.rawValue]
                item.state = mode == front.mode ? .on : .off
                menu.addItem(item)
            }
            if let reason = s.reason { menu.addItem(info(reason)) }
            menu.addItem(.separator())
        }
        for ws in s.workspaces {
            let item = entry("Workspace \(ws.name)", #selector(pickWorkspace(_:)))
            item.tag = ws.id
            item.state = ws.active ? .on : .off
            menu.addItem(item)
        }
        if !s.workspaces.isEmpty { menu.addItem(.separator()) }
        for error in s.errors.prefix(Self.shownErrors) {
            menu.addItem(info(Self.oneLine(error)))
        }
        if s.errors.count > Self.shownErrors {
            menu.addItem(info("and \(s.errors.count - Self.shownErrors) more: hyprctl configerrors"))
        }
        if !s.errors.isEmpty { menu.addItem(.separator()) }
        let settings = entry("Settings…", #selector(openSettings))
        settings.keyEquivalent = ","
        settings.isEnabled = onSettings != nil
        menu.addItem(settings)
        menu.addItem(entry("Reload Config", #selector(reload)))
        menu.addItem(entry("Open Config Folder", #selector(openFolder)))
        menu.addItem(entry(s.paused ? "Resume HyprOSX" : "Pause HyprOSX", #selector(togglePause)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit HyprOSX", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    func menuDidClose(_ menu: NSMenu) {
        guard hintShown else { return }
        hintShown = false
        onHintSeen()
    }

    private static func label(_ mode: AppMode) -> String {
        mode == .standard ? "Default" : mode.rawValue.capitalized
    }

    private func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    static func oneLine(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        return flat.count > errorWidth ? String(flat.prefix(errorWidth)) + "…" : flat
    }

    private func entry(_ title: String, _ selector: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        item.isEnabled = true
        return item
    }

    @objc private func pickWorkspace(_ sender: NSMenuItem) { onWorkspace(sender.tag) }
    @objc private func pickMode(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2, let mode = AppMode(rawValue: pair[1]) else { return }
        onAppMode(pair[0], mode)
    }
    @objc private func openSystemHint() { onSystemHint() }
    @objc private func openSettings() { onSettings?() }
    @objc private func reload() { onReload() }
    @objc private func openFolder() { onOpenConfigFolder() }
    @objc private func togglePause() { onTogglePause() }
    @objc private func grant() { onGrantAccessibility() }
}
