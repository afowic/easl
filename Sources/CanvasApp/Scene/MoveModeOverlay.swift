import AppKit

/// Pass-through viewport border shown while Move mode (`M`) is active.
@MainActor
final class MoveModeOverlay: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.borderWidth = 3
        layer?.actions = ["borderColor": NSNull()]
        applyColors()
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("unused") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.75).cgColor
        }
    }
}

/// Compact clickable pill beneath the top toolbar while Move mode (`M`) is active.
@MainActor
final class MoveModePill: NSButton {
    var onExit: (() -> Void)?

    init() {
        super.init(frame: .zero)
        isBordered = false
        refusesFirstResponder = true
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        attributedTitle = NSAttributedString(string: "Move Mode — drag any tile · V or Esc exits", attributes: [
            .font: ChromeText.font(.systemFont(ofSize: 11, weight: .semibold)),
            .foregroundColor: NSColor.white,
        ])
        target = self
        action = #selector(exitClicked)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("unused") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + 20, height: 22)
    }

    @objc private func exitClicked() { onExit?() }
}
