import AppKit

final class ErrorBanner: NSObject {
    private static let shownErrors = 5
    private static let margin: CGFloat = 8
    private static let width: CGFloat = 560

    private var panel: NSPanel?
    private var lastErrors: [String] = []

    func update(_ errors: [String]) {
        guard errors != lastErrors else { return }
        lastErrors = errors
        if errors.isEmpty {
            close()
        } else {
            show(errors)
        }
    }

    private func show(_ errors: [String]) {
        close()
        var lines = errors.prefix(Self.shownErrors).map { label(StatusItem.oneLine($0)) }
        if errors.count > Self.shownErrors {
            lines.append(label("and \(errors.count - Self.shownErrors) more: hyprctl configerrors"))
        }
        let button = NSButton(title: "Dismiss", target: self, action: #selector(dismiss))
        button.bezelStyle = .rounded
        let stack = NSStackView(views: lines + [button])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        stack.setHuggingPriority(.required, for: .vertical)
        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 10
        background.layer?.masksToBounds = true
        background.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            stack.widthAnchor.constraint(equalToConstant: Self.width),
        ])
        let size = NSSize(width: Self.width, height: stack.fittingSize.height)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.contentView = background
        let area = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        panel.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: area.maxY - size.height - Self.margin))
        panel.orderFrontRegardless()
        self.panel = panel
    }

    private func label(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: 12)
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    private func close() {
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }

    @objc private func dismiss() { close() }
}
