import AppKit
import HyprCore

struct KeybindRow: Identifiable, Equatable {
    struct ID: Hashable {
        var location: SourceLocation
        var order: Int
    }

    var bind: Bind
    var line: String?
    var keys: [String]
    var action: String
    var submap: String
    var source: String
    var editability: BindEditability
    var order: Int
    var id: ID { ID(location: bind.location, order: order) }
    var keysText: String { keys.joined(separator: " ") }

    var searchText: String {
        [keysText, BindLineEditor.modifierText(bind.modifiers), keys.last ?? "", bind.dispatcher, bind.arguments].joined(separator: " ")
    }
}

struct KeybindMessage: Equatable {
    enum Kind { case saved, refused, missing }
    var kind: Kind
    var text: String?
    var warning: String?
    var offersReload = false
}

struct KeybindConflict: Equatable {
    var row: SourceLocation
    var modifiers: Modifiers
    var keyCode: UInt16
    var usedBy: String
}

final class KeybindsModel: ObservableObject {
    static let refusedText = "Add a modifier, or use an F-key, arrow, Return, Tab or Space"
    static let pausedText = "Resume HyprOSX to change keys"
    static let pressText = "Press keys…"

    @Published private(set) var rows: [KeybindRow] = []
    @Published private(set) var paused = false
    @Published private(set) var recording: SourceLocation?
    @Published private(set) var preview = pressText
    @Published private(set) var conflict: KeybindConflict?
    @Published private(set) var messages: [SourceLocation: KeybindMessage] = [:]

    private let binds: () -> [Bind]
    private let isPaused: () -> Bool
    private let suspend: () -> Void
    private let resume: () -> Void
    private let save: (Bind, String, Modifiers, UInt16) -> KeybindSaveResult
    private let onReload: () -> Void
    private let error: (SourceLocation) -> String?
    private var monitor: Any?
    private var bounce: SourceLocation?
    private var suspended = false

    init(binds: @escaping () -> [Bind], isPaused: @escaping () -> Bool, suspend: @escaping () -> Void,
         resume: @escaping () -> Void, save: @escaping (Bind, String, Modifiers, UInt16) -> KeybindSaveResult,
         onReload: @escaping () -> Void, error: @escaping (SourceLocation) -> String?) {
        self.binds = binds
        self.isPaused = isPaused
        self.suspend = suspend
        self.resume = resume
        self.save = save
        self.onReload = onReload
        self.error = error
        refresh()
    }

    deinit {
        endSession()
    }

    func filtered(by search: String) -> [KeybindRow] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return rows }
        return rows.filter { $0.searchText.localizedCaseInsensitiveContains(query) }
    }

    /// Rebuilds the rows from the loaded binds, reading each file once, and cancels a recording whose row is gone.
    func refresh() {
        paused = isPaused()
        var files: [String: [String]?] = [:]
        let all = binds().sorted { ($0.location.file, $0.location.line) < ($1.location.file, $1.location.line) }
        rows = all.enumerated().map { index, bind in
            let file = bind.location.file
            if files[file] == nil {
                files[file] = file == "hyprctl" ? .some(nil)
                    : .some((try? String(contentsOf: URL(fileURLWithPath: file).resolvingSymlinksInPath(), encoding: .utf8))
                        .map(BindLineEditor.physicalLines))
            }
            let number = bind.location.line
            let line = files[file]!.flatMap { number >= 1 && number <= $0.count ? $0[number - 1] : nil }
            return KeybindRow(bind: bind, line: line, keys: KeybindRules.displayKeys(modifiers: bind.modifiers, trigger: bind.trigger),
                              action: bind.arguments.isEmpty ? bind.dispatcher : "\(bind.dispatcher) \(bind.arguments)",
                              submap: bind.submap, source: "\((file as NSString).lastPathComponent):\(bind.location.line)",
                              editability: BindLineEditor.editability(of: bind, lineText: line), order: index)
        }
        let ids = Set(rows.map(\.bind.location))
        if paused || recording.map({ !ids.contains($0) }) == true || conflict.map({ !ids.contains($0.row) }) == true {
            cancelRecording()
        }
    }

    func startRecording(_ id: SourceLocation) {
        guard !paused, let row = row(id), row.editability == .editable else { return }
        if let recording, messages[recording]?.kind == .refused { messages[recording] = nil }
        conflict = nil
        messages[id] = nil
        if !suspended {
            suspended = true
            suspend()
        }
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
                self?.handle(event)
                return nil
            }
        }
        preview = Self.pressText
        recording = id
    }

    /// Ends a recording or a pending conflict without a write; turns HyprOSX's hotkeys back on.
    func cancelRecording() {
        endSession()
        if let recording, messages[recording]?.kind == .refused { messages[recording] = nil }
        recording = nil
        conflict = nil
    }

    func record(modifiers: Modifiers, keyCode: UInt16) {
        guard let id = recording, let row = row(id), let line = row.line else { return cancelRecording() }
        guard KeybindRules.isAllowed(modifiers: modifiers, keyCode: keyCode) else {
            messages[id] = KeybindMessage(kind: .refused, text: Self.refusedText)
            preview = Self.pressText
            return
        }
        if modifiers == row.bind.modifiers, row.bind.trigger == .key(keyCode) { return cancelRecording() }
        let used = KeybindRules.conflicts(for: row.bind, modifiers: modifiers, keyCode: keyCode, in: rows.map(\.bind))
        if let first = used.first {
            endSession()
            recording = nil
            let action = first.arguments.isEmpty ? first.dispatcher : "\(first.dispatcher) \(first.arguments)"
            conflict = KeybindConflict(row: id, modifiers: modifiers, keyCode: keyCode, usedBy: action)
            messages[id] = nil
            return
        }
        commit(row, line: line, modifiers: modifiers, keyCode: keyCode)
    }

    func confirmConflict() {
        guard let pending = conflict, let row = row(pending.row), let line = row.line else { return cancelRecording() }
        conflict = nil
        commit(row, line: line, modifiers: pending.modifiers, keyCode: pending.keyCode)
    }

    func reloadConfig() {
        messages = [:]
        onReload()
        refresh()
    }

    private func commit(_ row: KeybindRow, line: String, modifiers: Modifiers, keyCode: UInt16) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        let result = save(row.bind, line, modifiers, keyCode)
        endSession()
        refresh()
        let warning = KeybindRules.systemShortcut(modifiers: modifiers, keyCode: keyCode)
        let id = row.bind.location
        switch result {
        case .saved:
            bounce = id
            messages[id] = KeybindMessage(kind: .saved, text: error(id), warning: warning)
        case .refused(let text):
            messages[id] = KeybindMessage(kind: .refused, text: text, offersReload: text.contains("changed after the last load"))
        case .savedButMissing(let text):
            messages[id] = KeybindMessage(kind: .missing, text: [text, error(id)].compactMap { $0 }.joined(separator: "\n"), warning: warning)
        }
    }

    /// True once after a save on `id`, so the saved mark bounces on the save and not when the row is rebuilt.
    func takeBounce(_ id: SourceLocation) -> Bool {
        guard bounce == id else { return false }
        bounce = nil
        return true
    }

    private func endSession() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if suspended {
            suspended = false
            resume()
        }
    }

    private func row(_ id: SourceLocation) -> KeybindRow? {
        rows.first { $0.bind.location == id }
    }

    private func handle(_ event: NSEvent) {
        let modifiers = Self.modifiers(event.modifierFlags)
        if event.type == .flagsChanged {
            let symbols = KeybindRules.displayKeys(modifiers: modifiers, trigger: .catchall).dropLast().joined()
            preview = symbols.isEmpty ? Self.pressText : symbols + "…"
            return
        }
        guard !event.isARepeat else { return }
        if modifiers.isEmpty, event.keyCode == 0x35 || event.keyCode == 0x33 { return cancelRecording() }
        record(modifiers: modifiers, keyCode: event.keyCode)
    }

    private static func modifiers(_ flags: NSEvent.ModifierFlags) -> Modifiers {
        var result: Modifiers = []
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.shift) { result.insert(.shift) }
        return result
    }
}
