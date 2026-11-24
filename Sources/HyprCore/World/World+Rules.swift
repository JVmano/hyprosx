import Foundation

extension World {
    static func appsRules(_ rules: [WindowRule]) -> [WindowRule] {
        rules.filter { ($0.location.file as NSString).lastPathComponent == "apps.conf" && !AppsConfig.isNewWindowsPolicy($0) }
    }

    func applyChangedRules(from old: Config) {
        let before = World.appsRules(old.windowRules), after = World.appsRules(config.windowRules)
        for id in windows.keys.sorted() {
            guard let w = windows[id] else { continue }
            let f = facts(for: w)
            let was = RuleEngine.staticOutcome(before, f), now = RuleEngine.staticOutcome(after, f)
            let full = staticOutcome(for: w)
            if was.ignore != now.ignore && full.ignore {
                ignoreWindow(id)
                continue
            }
            if was.floating != now.floating {
                let floating = full.floating ?? w.isModal
                if w.suspended == nil {
                    setFloating(id, floating)
                } else {
                    windows[id]?.isFloating = floating
                    if !floating { windows[id]?.isPinned = false }
                }
            }
            if was.workspace != now.workspace, let t = full.workspace, let target = resolveRuleWorkspace(t.selector) {
                if w.suspended == nil {
                    moveWindow(id, toWorkspace: target, silent: true)
                } else if target != w.workspace {
                    windows[id]?.workspace = target
                    destroyIfUnused(w.workspace)
                }
            }
        }
        guard !monitors.isEmpty else { return }
        for s in ignoredSnapshots.values.sorted(by: { $0.id < $1.id }) {
            ignoredSnapshots[s.id] = nil
            addWindow(s, takingFocus: false)
        }
    }

    func ignoreWindow(_ id: WindowID) {
        guard let w = windows[id] else { return }
        let frame = w.appliedFrame ?? w.lastFrame
        removeWindow(id)
        ignoredSnapshots[id] = WindowSnapshot(id: id, pid: w.pid, bundleID: w.bundleID, appName: w.appName, title: w.title,
                                              frame: frame, kind: w.isModal ? .dialog : .normal)
        if w.isParked { emit(.restoreFrame(pid: w.pid, id: id, frame: frame)) }
        unhideIfHidden(w.pid)
    }

    public func ruleReason(_ id: WindowID) -> String {
        guard let w = windows[id] else { return "" }
        let o = staticOutcome(for: w)
        let state = w.isFloating ? "floating" : "tiled"
        if o.floating == w.isFloating, let src = o.floatingSource {
            return "\(state) by \((src.file as NSString).lastPathComponent) line \(src.line)"
        }
        if w.isFloating != (o.floating ?? w.isModal) { return "\(state): toggled by hand" }
        return w.isModal ? "floating: dialog" : "tiled: default"
    }
}
