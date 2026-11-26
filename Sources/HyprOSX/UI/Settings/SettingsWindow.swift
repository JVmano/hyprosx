import AppKit
import Combine
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case apps, keybinds, general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .apps: "Apps"
        case .keybinds: "Keybinds"
        case .general: "General"
        }
    }

    var symbol: String {
        switch self {
        case .apps: "square.grid.2x2"
        case .keybinds: "keyboard"
        case .general: "gearshape"
        }
    }

    var searchable: Bool { self != .general }

    var searchPrompt: String { self == .keybinds ? "Search keybinds" : "Search apps" }
}

final class SettingsNav: ObservableObject {
    static let lastPaneKey = "settingsLastPane"

    @Published var pane: SettingsPane {
        didSet { UserDefaults.standard.set(pane.rawValue, forKey: Self.lastPaneKey) }
    }

    @Published var query = ""

    init() {
        pane = UserDefaults.standard.string(forKey: Self.lastPaneKey).flatMap(SettingsPane.init) ?? .apps
    }
}

private struct SettingsView: View {
    @ObservedObject var nav: SettingsNav
    let apps: AppsModel
    let keybinds: KeybindsModel
    let general: GeneralModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: Binding<SettingsPane?>(get: { nav.pane }, set: { nav.pane = $0 ?? nav.pane })) { pane in
                Label(pane.title, systemImage: pane.symbol).tag(pane)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 240)
        } detail: {
            Group { detail }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: nav.pane)
        }
    }

    @ViewBuilder private var detail: some View {
        switch nav.pane {
        case .apps:
            AppsTab(model: apps, query: nav.query)
                .transition(.opacity)
        case .keybinds:
            KeybindsPane(model: keybinds, query: nav.query)
                .transition(.opacity)
        case .general:
            GeneralTab(model: general)
                .transition(.opacity)
        }
    }
}

final class SettingsWindow: NSObject, NSWindowDelegate, NSToolbarDelegate {
    private static let searchIdentifier = NSToolbarItem.Identifier("search")

    private let makeApps: () -> AppsModel
    private let makeKeybinds: () -> KeybindsModel
    private let makeGeneral: () -> GeneralModel
    private let onClose: () -> Void
    private let nav = SettingsNav()
    private var window: NSWindow?
    private var titleObserver: AnyCancellable?
    private var searchItem: NSSearchToolbarItem?
    private var keybinds: KeybindsModel?

    init(makeApps: @escaping () -> AppsModel, makeKeybinds: @escaping () -> KeybindsModel, makeGeneral: @escaping () -> GeneralModel,
         onClose: @escaping () -> Void) {
        self.onClose = onClose
        self.makeApps = makeApps
        self.makeKeybinds = makeKeybinds
        self.makeGeneral = makeGeneral
    }

    var isOpen: Bool { window != nil }

    func show(pane: SettingsPane?) {
        if let pane { nav.pane = pane }
        if let window {
            window.makeKeyAndOrderFront(nil)
        } else {
            let keybinds = makeKeybinds()
            self.keybinds = keybinds
            let controller = NSHostingController(rootView: SettingsView(nav: nav, apps: makeApps(), keybinds: keybinds, general: makeGeneral()))
            controller.sceneBridgingOptions = []
            controller.sizingOptions = []
            let window = NSWindow(contentViewController: controller)
            window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
            let toolbar = NSToolbar(identifier: "HyprOSXSettings")
            toolbar.delegate = self
            toolbar.displayMode = .iconOnly
            window.toolbar = toolbar
            window.toolbarStyle = .unified
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.standardWindowButton(.zoomButton)?.isHidden = true
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 720, height: 480)
            window.setContentSize(NSSize(width: 820, height: 560))
            window.center()
            window.setFrameAutosaveName("HyprOSXSettings")
            window.delegate = self
            window.makeKeyAndOrderFront(nil)
            self.window = window
            titleObserver = nav.$pane.sink { [weak self, weak window] pane in
                window?.title = pane.title
                self?.searchItem?.isHidden = !pane.searchable
                self?.searchItem?.searchField.placeholderString = pane.searchPrompt
                if pane != .keybinds { self?.keybinds?.cancelRecording() }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidResignKey(_ notification: Notification) {
        keybinds?.cancelRecording()
    }

    func windowWillClose(_ notification: Notification) {
        keybinds?.cancelRecording()
        keybinds = nil
        window?.contentViewController = nil
        window?.delegate = nil
        window = nil
        titleObserver = nil
        searchItem = nil
        nav.query = ""
        onClose()
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.searchIdentifier]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.searchIdentifier]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard identifier == Self.searchIdentifier else { return nil }
        let item = NSSearchToolbarItem(itemIdentifier: identifier)
        item.searchField.sendsSearchStringImmediately = true
        item.searchField.target = self
        item.searchField.action = #selector(searchChanged(_:))
        item.searchField.placeholderString = nav.pane.searchPrompt
        item.isHidden = !nav.pane.searchable
        searchItem = item
        return item
    }

    @objc private func searchChanged(_ sender: NSSearchField) {
        keybinds?.cancelRecording()
        nav.query = sender.stringValue
    }
}
