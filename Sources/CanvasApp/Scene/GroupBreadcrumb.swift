import AppKit

/// Top-left breadcrumb shown whenever a group is entered, intentionally surviving Hide Board
/// Chrome so presentations and walkthroughs keep context. Clicking exits the group.
@MainActor
final class GroupBreadcrumb: NSVisualEffectView {
    var onExit: (() -> Void)?

    private let button = NSButton()
    private var boardName = ""
    private var groupName = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        ComposerBar.styleBar(self)
        layer?.cornerRadius = 8
        isHidden = true

        button.isBordered = false
        button.refusesFirstResponder = true
        button.target = self
        button.action = #selector(exitClicked)
        button.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Exit group")?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        button.imagePosition = .imageTrailing
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = "Exit group (Esc)"
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)

        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            button.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            button.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 26),
        ])
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func show(board: String, group: String?) {
        guard let group else {
            isHidden = true
            return
        }
        isHidden = false
        guard board != boardName || group != groupName else { return }
        boardName = board
        groupName = group
        let font = ChromeText.font(.systemFont(ofSize: 12, weight: .medium))
        let title = NSMutableAttributedString(string: "\(board)  ›  ", attributes: [
            .font: font,
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        title.append(NSAttributedString(string: "\(group)  ", attributes: [
            .font: ChromeText.font(.systemFont(ofSize: 12, weight: .semibold)),
            .foregroundColor: NSColor.labelColor,
        ]))
        button.attributedTitle = title
        button.setAccessibilityLabel("Exit group \(group)")
    }

    @objc private func exitClicked() { onExit?() }
}
