import HyprCore
import SwiftUI

struct KeybindsPane: View {
    @ObservedObject var model: KeybindsModel
    let query: String
    @State private var sortOrder = [KeyPathComparator(\KeybindRow.order)]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let rows = model.filtered(by: query).sorted(using: sortOrder)
        VStack(spacing: 0) {
            if model.paused {
                Label(KeybindsModel.pausedText, systemImage: "pause.circle")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
            Table(rows, sortOrder: $sortOrder) {
                TableColumn("Keys", value: \.keysText) { row in
                    KeysCell(row: row, model: model, preview: model.recording == row.bind.location ? model.preview : nil,
                             conflict: model.conflict?.row == row.bind.location ? model.conflict?.usedBy : nil,
                             message: model.messages[row.bind.location], paused: model.paused, reduceMotion: reduceMotion)
                        .equatable()
                }
                .width(min: 150, ideal: 180)
                TableColumn("Action", value: \.action) { row in
                    Text(row.action).lineLimit(1).help(row.action)
                }
                TableColumn("Submap", value: \.submap) { row in
                    Text(row.submap).foregroundStyle(.secondary)
                }
                .width(min: 60, ideal: 80)
                TableColumn("Source", value: \.order) { row in
                    Text(row.source).foregroundStyle(.secondary).lineLimit(1).help(row.bind.location.file)
                }
                .width(min: 80, ideal: 130)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: rows.map(\.id))
            .overlay {
                if rows.isEmpty && !query.isEmpty { Text("No matches").foregroundStyle(.secondary) }
            }
        }
    }
}

private struct KeysCell: View, Equatable {
    let row: KeybindRow
    let model: KeybindsModel
    let preview: String?
    let conflict: String?
    let message: KeybindMessage?
    let paused: Bool
    let reduceMotion: Bool

    static func == (a: KeysCell, b: KeysCell) -> Bool {
        a.row == b.row && a.preview == b.preview && a.conflict == b.conflict && a.message == b.message
            && a.paused == b.paused && a.reduceMotion == b.reduceMotion
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                keys
                if case .readOnly(let reason) = row.editability {
                    Image(systemName: "lock").foregroundStyle(.secondary).help(reason)
                }
                if let message, message.kind == .saved {
                    SavedMark(id: row.bind.location, model: model, reduceMotion: reduceMotion)
                }
            }
            if let conflict {
                Text("Already used by: \(conflict)").font(.caption).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Cancel") { model.cancelRecording() }
                    Button("Use anyway") { model.confirmConflict() }
                }
                .controlSize(.small)
            }
            if let message {
                MessageView(message: message, reload: model.reloadConfig)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeIn(duration: 0.2), value: message)
    }

    @ViewBuilder private var keys: some View {
        if let preview {
            Text(preview).foregroundStyle(.tint)
        } else if row.editability == .editable {
            Button { model.startRecording(row.bind.location) } label: { KeyCaps(keys: row.keys) }
                .buttonStyle(.plain)
                .disabled(paused)
                .help(paused ? KeybindsModel.pausedText : "Click, then press the new keys")
        } else {
            KeyCaps(keys: row.keys)
        }
    }
}

private struct SavedMark: View {
    let id: SourceLocation
    let model: KeybindsModel
    let reduceMotion: Bool
    @State private var shown = 0

    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .foregroundStyle(.green)
            .symbolEffect(.bounce, value: shown)
            .symbolEffectsRemoved(reduceMotion)
            .onAppear { if model.takeBounce(id) { shown += 1 } }
    }
}

private struct MessageView: View {
    let message: KeybindMessage
    let reload: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let text = message.text {
                Text(text).foregroundStyle(message.kind == .refused ? .red : .orange)
            }
            if message.offersReload { Button("Reload config", action: reload).controlSize(.small) }
            if let warning = message.warning { Text(warning).foregroundStyle(.orange) }
        }
        .font(.caption)
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct KeyCaps: View {
    let keys: [String]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(.quaternary))
            }
        }
    }
}
