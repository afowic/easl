import AppKit
import CanvasCore

/// The composer's terminals as pills, the ones a prompt goes to filled: a click sends to that
/// one alone, ⇧-click adds or removes one, and hovering previews it. Pills that don't fit are
/// behind "+N", which opens the full list.
@MainActor
final class TargetPicker: NSView {
    struct Item: Equatable {
        let id: ObjectID
        let name: String
        /// Its agent's lifecycle color; nil for a plain shell.
        let color: NSColor?
        let picked: Bool
        /// It has the keyboard while prompts go elsewhere.
        let typing: Bool
        let help: String
    }

    var onPick: ((_ terminal: ObjectID, _ adding: Bool) -> Void)?
    /// The terminal under the pointer and its pill's center in window coordinates.
    var onHover: ((_ terminal: ObjectID?, _ x: CGFloat) -> Void)?
    var allTerminals: (() -> NSMenu?)?

    private static let spacing: CGFloat = 4
    private var items: [Item] = []
    private var pills: [ObjectID: TargetPill] = [:]
    private let lead = NSTextField(labelWithString: "")
    private let more = NSButton(title: "", target: nil, action: nil)

    init() {
        super.init(frame: .zero)
        lead.textColor = .secondaryLabelColor
        more.isBordered = false
        more.refusesFirstResponder = true
        more.target = self
        more.action = #selector(showMore)
        more.toolTip = "All terminals"
        addSubview(lead)
        addSubview(more)
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    func show(_ items: [Item]) {
        lead.font = TargetPill.font
        lead.stringValue = items.isEmpty ? "No terminal yet (⌘T)" : items.contains(where: \.picked) ? "To" : "Send to"
        self.items = items
        let ids = Set(items.map(\.id))
        for (id, pill) in pills where !ids.contains(id) {
            pill.hover(false)
            pill.removeFromSuperview()
            pills[id] = nil
        }
        for item in items {
            let pill = pills[item.id] ?? add(item)
            if pill.item != item { pill.item = item }
        }
    }

    private func add(_ item: Item) -> TargetPill {
        let pill = TargetPill(item)
        pill.target = self
        pill.action = #selector(pick(_:))
        pill.onHover = { [weak self, weak pill] inside in
            guard let self, let pill else { return }
            self.onHover?(inside ? pill.item.id : nil, inside ? pill.convert(NSPoint(x: pill.bounds.midX, y: 0), to: nil).x : 0)
        }
        addSubview(pill)
        pills[item.id] = pill
        return pill
    }

    /// Places what fits in `limit` and returns the size used. The picked terminals, then the one
    /// being typed in, keep their pills before the others; the order shown never changes.
    func arrange(within limit: CGFloat) -> NSSize {
        let height = TargetPill.height
        let leadSize = lead.intrinsicContentSize
        lead.frame = NSRect(x: 0, y: ((height - leadSize.height) / 2).rounded(), width: ceil(leadSize.width) + 2, height: leadSize.height)
        var x = lead.frame.maxX
        let widths = items.map { pills[$0.id]?.fittingWidth ?? 0 }
        var kept = Set(items.indices)
        if x + widths.reduce(0, { $0 + $1 + Self.spacing }) > limit {
            showMoreTitle(items.count)
            let room = limit - x - Self.spacing - more.intrinsicContentSize.width
            var used: CGFloat = 0
            kept = []
            func rank(_ item: Item) -> Int { item.picked ? 0 : item.typing ? 1 : 2 }
            for index in items.indices.sorted(by: { (rank(items[$0]), $0) < (rank(items[$1]), $1) }) {
                let width = widths[index] + Self.spacing
                guard kept.isEmpty || used + width <= room else { break }
                kept.insert(index)
                used += width
            }
        }
        for (index, item) in items.enumerated() {
            guard let pill = pills[item.id] else { continue }
            pill.isHidden = !kept.contains(index)
            guard !pill.isHidden else { continue }
            x += Self.spacing
            pill.frame = NSRect(x: x, y: 0, width: widths[index], height: height)
            x = pill.frame.maxX
        }
        more.isHidden = kept.count == items.count
        if !more.isHidden {
            showMoreTitle(items.count - kept.count)
            let size = more.intrinsicContentSize
            more.frame = NSRect(x: x + Self.spacing, y: ((height - size.height) / 2).rounded(), width: size.width, height: size.height)
            x = more.frame.maxX
        }
        return NSSize(width: ceil(x), height: height)
    }

    private func showMoreTitle(_ count: Int) {
        more.attributedTitle = NSAttributedString(string: "+\(count)", attributes: [
            .font: TargetPill.font, .foregroundColor: NSColor.secondaryLabelColor,
        ])
    }

    @objc private func pick(_ sender: TargetPill) {
        // The preview would stay over the board after the choice is made.
        onHover?(nil, 0)
        onPick?(sender.item.id, NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false)
    }

    @objc private func showMore() {
        allTerminals?()?.popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.maxY + 4), in: more)
    }
}

/// One terminal of the `TargetPicker`.
@MainActor
private final class TargetPill: NSButton {
    static var font: NSFont { ChromeText.font(.systemFont(ofSize: 12, weight: .medium)) }
    static var height: CGFloat { ChromeText.scaled(22) }
    private static var maxWidth: CGFloat { ChromeText.scaled(130) }
    private static let padding: CGFloat = 8
    private static let dot: CGFloat = 6

    var item: TargetPicker.Item { didSet { itemChanged() } }
    var onHover: ((Bool) -> Void)?
    private var hovered = false

    init(_ item: TargetPicker.Item) {
        self.item = item
        super.init(frame: .zero)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        refusesFirstResponder = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        itemChanged()
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    private func itemChanged() {
        toolTip = item.help
        needsDisplay = true
    }

    private var label: NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        let color = item.picked || hovered ? NSColor.labelColor : .secondaryLabelColor
        let text = NSMutableAttributedString(string: item.name)
        let config = NSImage.SymbolConfiguration(pointSize: Self.font.pointSize, weight: .medium).applying(.init(paletteColors: [color]))
        if item.typing, let image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
            let keyboard = NSTextAttachment()
            keyboard.image = image
            keyboard.bounds = NSRect(x: 0, y: ((Self.font.capHeight - image.size.height) / 2).rounded(), width: image.size.width, height: image.size.height)
            text.insert(NSAttributedString(string: " "), at: 0)
            text.insert(NSAttributedString(attachment: keyboard), at: 0)
        }
        text.addAttributes([.font: Self.font, .paragraphStyle: style, .foregroundColor: color], range: NSRange(location: 0, length: text.length))
        return text
    }

    private var textStart: CGFloat { Self.padding + (item.color == nil ? 0 : Self.dot + 5) }

    var fittingWidth: CGFloat { min(Self.maxWidth, ceil(textStart + label.size().width + 1 + Self.padding)) }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        if item.picked {
            NSColor.controlAccentColor.withAlphaComponent(0.28).setFill()
            shape.fill()
            NSColor.controlAccentColor.withAlphaComponent(0.7).setStroke()
            shape.stroke()
        } else if hovered {
            NSColor.labelColor.withAlphaComponent(0.1).setFill()
            shape.fill()
        }
        if let color = item.color {
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: Self.padding, y: (bounds.height - Self.dot) / 2, width: Self.dot, height: Self.dot)).fill()
        }
        let text = label, height = ceil(text.size().height)
        text.draw(with: NSRect(x: textStart, y: ((bounds.height - height) / 2).rounded(), width: bounds.width - textStart - Self.padding, height: height),
                  options: [.usesLineFragmentOrigin])
    }

    func hover(_ inside: Bool) {
        guard inside != hovered else { return }
        hovered = inside
        needsDisplay = true
        onHover?(inside)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hover(true) }
    override func mouseExited(with event: NSEvent) { hover(false) }
    override func viewDidHide() {
        super.viewDidHide()
        hover(false)
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
    override func accessibilityLabel() -> String? { "Send to \(item.name)" }
    override func accessibilityValue() -> Any? { item.picked ? 1 : 0 }
}
