import AppKit

final class PasteNote {

    private let pill: NSView
    private let label: NSTextField
    private(set) var undoButton: NSButton?
    private var undoAction: (() -> Void)?
    private var dismissTimer: Timer?
    private weak var container: NSView?

    init(text: String, duration: TimeInterval, in container: NSView, undoAction: (() -> Void)? = nil) {
        self.container = container
        self.undoAction = undoAction

        label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        pill = PillView()
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.alphaValue = 0

        let stack = NSStackView()
        stack.spacing = 4
        stack.addArrangedSubview(label)

        if undoAction != nil {
            // Spec 5.3: "Converted to Markdown · Undo" — label, separator, button.
            let separator = NSTextField(labelWithString: "·")
            separator.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            separator.textColor = .tertiaryLabelColor
            separator.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(separator)

            let button = NSButton(title: L10n.text("Undo"), target: nil, action: nil)
            button.isBordered = false
            button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            button.contentTintColor = .controlAccentColor
            button.setAccessibilityLabel(L10n.text("Paste as plain text"))
            button.target = self
            button.action = #selector(undoTapped(_:))
            button.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(button)
            self.undoButton = button
        }

        stack.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(stack)
        container.addSubview(pill)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: pill.topAnchor, constant: 3),
            stack.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -3),
            pill.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            pill.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])

        pill.alphaValue = 1

        NSAccessibility.post(
            element: container.window as Any,
            notification: .announcementRequested,
            userInfo: [.announcement: text,
                       .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )

        if duration > 0 {
            dismissTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
                self?.fadeOut()
            }
        }
    }

    /// True when `view` is the note itself (the Undo click must not dismiss it first).
    func contains(_ view: NSView?) -> Bool {
        var current = view
        while let candidate = current {
            if candidate === pill { return true }
            current = candidate.superview
        }
        return false
    }

    func dismiss() {
        dismissTimer?.invalidate()
        dismissTimer = nil
        pill.removeFromSuperview()
    }

    @objc private func undoTapped(_ sender: Any?) {
        undoAction?()
        dismiss()
    }

    private func fadeOut() {
        dismissTimer?.invalidate()
        dismissTimer = nil
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            pill.removeFromSuperview()
        } else {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.3
                pill.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                self?.pill.removeFromSuperview()
            })
        }
    }
}

/// The note's rounded background. Its layer colors are set in `updateLayer`, so they follow the
/// appearance when it changes while the note shows (a CGColor doesn't change with it).
private final class PillView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.borderWidth = 0.5
        layer?.cornerRadius = 6
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
    }
}
