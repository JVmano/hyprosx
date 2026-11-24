import AppKit
import SwiftUI

enum SettingsTab { case apps, general }

final class SettingsNav: ObservableObject {
    @Published var tab = SettingsTab.apps
}

private struct SettingsView: View {
    @ObservedObject var nav: SettingsNav
    let apps: AppsModel
    let general: GeneralModel

    var body: some View {
        TabView(selection: $nav.tab) {
            AppsTab(model: apps)
                .tabItem { Text("Apps") }
                .tag(SettingsTab.apps)
            GeneralTab(model: general)
                .tabItem { Text("General") }
                .tag(SettingsTab.general)
        }
    }
}

final class SettingsWindow: NSObject, NSWindowDelegate {
    private let makeApps: () -> AppsModel
    private let makeGeneral: () -> GeneralModel
    private let nav = SettingsNav()
    private var window: NSWindow?
    private var hosting: NSHostingView<SettingsView>?

    init(makeApps: @escaping () -> AppsModel, makeGeneral: @escaping () -> GeneralModel) {
        self.makeApps = makeApps
        self.makeGeneral = makeGeneral
    }

    func show(tab: SettingsTab) {
        nav.tab = tab
        if let window {
            window.makeKeyAndOrderFront(nil)
        } else {
            let hosting = NSHostingView(rootView: SettingsView(nav: nav, apps: makeApps(), general: makeGeneral()))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "HyprOSX Settings"
            window.isReleasedWhenClosed = false
            window.contentView = hosting
            window.delegate = self
            window.center()
            window.makeKeyAndOrderFront(nil)
            self.window = window
            self.hosting = hosting
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
        window?.delegate = nil
        window = nil
        hosting = nil
    }
}
