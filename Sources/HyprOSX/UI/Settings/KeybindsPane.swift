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
                    KeysCell(row: row, model: model, reduceMotion: reduceMotion)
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

private struct KeysCell: View {
    let row: KeybindRow
    @ObservedObject var model: KeybindsModel
    let reduceMotion: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                keys
                if case .readOnly(let reason) = row.editability {
                    Image(systemName: "lock").foregroundStyle(.secondary).help(reason)
                }
                if model.messages[row.id]?.kind == .saved {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .symbolEffect(.bounce, value: model.saves)
                        .symbolEffectsRemoved(reduceMotion)
                }
            }
            if let conflict = model.conflict, conflict.row == row.id {
                Text("Already used by: \(conflict.usedBy)").font(.caption).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Cancel") { model.cancelRecording() }
                    Button("Use anyway") { model.confirmConflict() }
                }
                .controlSize(.small)
            }
            if let message = model.messages[row.id] {
                MessageView(message: message, reload: model.reloadConfig)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeIn(duration: 0.2), value: model.messages[row.id])
    }

    @ViewBuilder private var keys: some View {
        if model.recording == row.id {
            Text(model.preview).foregroundStyle(.tint)
        } else if row.editability == .editable {
            Button { model.startRecording(row.id) } label: { KeyCaps(keys: row.keys) }
                .buttonStyle(.plain)
                .disabled(model.paused)
                .help(model.paused ? KeybindsModel.pausedText : "Click, then press the new keys")
        } else {
            KeyCaps(keys: row.keys)
        }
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
