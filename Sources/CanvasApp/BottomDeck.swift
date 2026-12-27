import AppKit

/// Unified frosted bottom deck (2B): `ComposerBar` expands upward inside the deck while `TileBar`
/// stays anchored along the bottom edge with a single `NSVisualEffectView` backdrop pass.
@MainActor
final class BottomDeck: NSVisualEffectView {
    let composer: ComposerBar
    let tileBar: TileBar
    private let separator = NSView()
    private let stack = NSStackView()

    init(composer: ComposerBar, tileBar: TileBar) {
        self.composer = composer
        self.tileBar = tileBar
        super.init(frame: .zero)
        ComposerBar.styleBar(self)
        layer?.masksToBounds = true

        composer.dockedInDeck = true
        tileBar.dockedInDeck = true

        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor.separatorColor.cgColor
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.heightAnchor.constraint(equalToConstant: 1).isActive = true

        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 0
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(composer)
        stack.addArrangedSubview(separator)
        stack.addArrangedSubview(tileBar)
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        syncSeparator()
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.cgColor
            separator.layer?.backgroundColor = NSColor.separatorColor.cgColor
        }
    }

    func syncSeparator() {
        separator.isHidden = tileBar.isHidden
    }
}
