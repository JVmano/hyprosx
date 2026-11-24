import Foundation

extension World {
    public func hideParkedApps(frontmost: Int32?) -> [Effect] {
        guard config.macos.hideParkedApps else { return [] }
        let ignored = Set(ignoredSnapshots.values.map(\.pid))
        var byApp: [Int32: [ManagedWindow]] = [:]
        for w in windows.values where w.suspended != .minimized { byApp[w.pid, default: []].append(w) }
        var out: [Effect] = []
        for (pid, list) in byApp.sorted(by: { $0.key < $1.key }) {
            guard pid != frontmost, !hiddenApps.contains(pid), !ignored.contains(pid), list.allSatisfy(\.isParked) else { continue }
            hiddenApps.insert(pid)
            out.append(.hideApp(pid))
        }
        return out
    }

    func unhideIfHidden(_ pid: Int32) {
        guard hiddenApps.remove(pid) != nil else { return }
        emit(.unhideApp(pid))
    }

    public func releaseParked() -> [Effect] {
        let known = monitors.isEmpty ? lastKnownMonitors : monitors
        guard let area = (known.first { $0.id == focusedMonitor } ?? known.first)?.visibleFrame else { return [] }
        hiddenApps = []
        var changes: [FrameChange] = []
        for id in windows.keys.sorted() {
            guard var w = windows[id], w.isParked else { continue }
            let size = (w.appliedFrame ?? w.lastFrame).size
            let width = min(size.width, area.width)
            let height = min(size.height, area.height)
            let frame = Rect(x: area.x + (area.width - width) / 2, y: area.y + (area.height - height) / 2, width: width, height: height)
            w.isParked = false
            w.appliedFrame = frame
            windows[id] = w
            changes.append(FrameChange(id: id, frame: frame, reason: .restore))
        }
        return changes.isEmpty ? [] : [.setFrames(changes)]
    }
}
