import AppKit
import CanvasCore

/// The composer's "To" line: a chip for each terminal the prompt goes to, with a ✕ while there
/// are several, and "+ Add", which lists every terminal. A click on a chip lists them too, to
/// send to another one in its place. Hovering a chip or a listed terminal previews it.
@MainActor
final class TargetPicker: NSView {
    struct Item: Equatable {
        let id: ObjectID
        let name: String
        /// Its agent's lifecycle color; nil for a plain shell.
        let color: NSColor?
        /// It has the keyboard while prompts go elsewhere: shown after the targets, not one of them.
        let typing: Bool
        let help: String
    }

    /// A click on the ✕ of a target.
    var onRemove: ((ObjectID) -> Void)?
    /// A click on the terminal being typed in: prompts go there instead.
    var onOnly: ((ObjectID) -> Void)?
    /// The terminal under the pointer and the preview's center in window coordinates.
    var onHover: ((_ terminal: ObjectID?, _ x: CGFloat) -> Void)?
    /// The board's terminals, to add or remove; with `replacing`, to take that target's place.
    var terminals: ((_ replacing: ObjectID?) -> NSMenu?)?

    static var height: CGFloat { ChromeText.scaled(32) }
    private static let inset: CGFloat = 12
    private static let spacing: CGFloat = 6
    private var items: [Item] = []
    private var pills: [ObjectID: TargetPill] = [:]
    private let lead = NSTextField(labelWithString: "")
    private let add = NSButton(title: "", target: nil, action: nil)

    init() {
        super.init(frame: .zero)
        lead.textColor = .secondaryLabelColor
        add.isBordered = false
        add.refusesFirstResponder = true
        add.target = self
        add.action = #selector(showAll)
        add.toolTip = CanvasBasics.trayTarget
        addSubview(lead)
        addSubview(add)
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    /// `count`: how many terminals the board has.
    func show(_ items: [Item], of count: Int) {
        lead.font = TargetPill.font
        lead.stringValue = count == 0 ? "No terminal yet (⌘T)" : "To"
        let picked = items.count { !$0.typing }
        add.isHidden = count == 0 || (count == 1 && picked == 1)
        add.attributedTitle = NSAttributedString(string: picked == 0 ? "Choose a terminal" : "+ Add", attributes: [
            .font: TargetPill.font, .foregroundColor: NSColor.secondaryLabelColor,
        ])
        self.items = items
        let ids = Set(items.map(\.id))
        for (id, pill) in pills where !ids.contains(id) {
            pill.hover(false)
            pill.remove.removeFromSuperview()
            pill.removeFromSuperview()
            pills[id] = nil
        }
        for item in items {
            let pill = pills[item.id] ?? makePill(item)
            if pill.item != item { pill.item = item }
            pill.remove.isHidden = item.typing || picked < 2
        }
        needsLayout = true
    }

    private func makePill(_ item: Item) -> TargetPill {
        let pill = TargetPill(item)
        pill.target = self
        pill.action = #selector(clicked(_:))
        pill.onHover = { [weak self, weak pill] inside in
            guard let self, let pill else { return }
            self.onHover?(inside ? pill.item.id : nil, inside ? pill.convert(NSPoint(x: pill.bounds.midX, y: 0), to: nil).x : 0)
        }
        pill.remove.target = self
        pill.remove.action = #selector(removeClicked(_:))
        addSubview(pill)
        // Beside the chip, not in it: a button's subviews aren't accessible.
        addSubview(pill.remove)
        pills[item.id] = pill
        return pill
    }

    override func layout() {
        super.layout()
        func centered(_ size: NSSize, x: CGFloat) -> NSRect {
            NSRect(x: x, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
        }
        let leadSize = lead.intrinsicContentSize, addSize = add.isHidden ? .zero : add.intrinsicContentSize
        lead.frame = centered(NSSize(width: ceil(leadSize.width) + 2, height: leadSize.height), x: Self.inset)
        var x = lead.frame.maxX + Self.spacing
        // Chips that don't fit whole share the line, their names cut.
        let widths = items.map { pills[$0.id]?.fittingWidth ?? 0 }
        let room = bounds.width - Self.inset - x - addSize.width - CGFloat(items.count) * Self.spacing
        let share = widths.reduce(0, +) > room ? max(0, room / CGFloat(max(items.count, 1))).rounded(.down) : .infinity
        func place(_ typing: Bool) {
            for (item, width) in zip(items, widths) where item.typing == typing {
                guard let pill = pills[item.id] else { continue }
                pill.frame = centered(NSSize(width: min(width, share), height: TargetPill.height), x: x)
                pill.remove.frame = NSRect(x: pill.frame.maxX - TargetPill.removeWidth, y: pill.frame.minY, width: TargetPill.removeWidth, height: pill.frame.height)
                x = pill.frame.maxX + Self.spacing
            }
        }
        place(false)
        if !add.isHidden {
            add.frame = centered(addSize, x: x)
            x = add.frame.maxX + Self.spacing
        }
        place(true)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    @objc private func clicked(_ sender: TargetPill) {
        // The preview would stay over the board after the choice is made.
        onHover?(nil, 0)
        if sender.item.typing {
            onOnly?(sender.item.id)
        } else {
            open(terminals?(sender.item.id), from: sender)
        }
    }

    @objc private func removeClicked(_ sender: NSButton) {
        guard let id = pills.first(where: { $0.value.remove === sender })?.key else { return }
        onRemove?(id)
    }

    @objc private func showAll() {
        open(terminals?(nil), from: add)
    }

    /// Opens `menu` above the line, so it never covers the prompt.
    private func open(_ menu: NSMenu?, from button: NSButton) {
        guard let menu else { return }
        let size = menu.size
        let previews = MenuPreviews { [weak self, weak button] id in
            guard let self, let button else { return }
            // Beside the menu, which would cover it.
            let edge = button.convert(NSPoint(x: size.width, y: 0), to: nil).x
            self.onHover?(id, edge + TilePreview.width / 2 + 8)
        }
        menu.delegate = previews
        withExtendedLifetime(previews) {
            _ = menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -size.height - 6), in: button)
        }
        onHover?(nil, 0)
    }
}

/// Reports the terminal a menu highlights, which its items carry as their identifier.
@MainActor
private final class MenuPreviews: NSObject, NSMenuDelegate {
    private let onHighlight: (ObjectID?) -> Void

    init(_ onHighlight: @escaping (ObjectID?) -> Void) { self.onHighlight = onHighlight }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) { onHighlight(item?.identifier?.rawValue) }
}

/// One terminal of the `TargetPicker`.
@MainActor
private final class TargetPill: NSButton {
    static var font: NSFont { ChromeText.font(.systemFont(ofSize: 12, weight: .medium)) }
    static var height: CGFloat { ChromeText.scaled(22) }
    private static var maxWidth: CGFloat { ChromeText.scaled(240) }
    private static let padding: CGFloat = 8
    private static let dot: CGFloat = 6
    static var removeWidth: CGFloat { ChromeText.scaled(20) }

    /// Its ✕, which the picker places over its end.
    let remove = NSButton(title: "", target: nil, action: nil)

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
        remove.isBordered = false
        remove.refusesFirstResponder = true
        remove.contentTintColor = .secondaryLabelColor
        remove.imagePosition = .imageOnly
        itemChanged()
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    private func itemChanged() {
        toolTip = item.help
        remove.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: ChromeText.size(8), weight: .bold))
        remove.toolTip = "Stop sending to \(item.name)"
        remove.setAccessibilityLabel("Remove \(item.name)")
        needsDisplay = true
    }

    private var label: NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        let color = !item.typing || hovered ? NSColor.labelColor : .secondaryLabelColor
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

    private var textEnd: CGFloat { remove.isHidden ? Self.padding : Self.removeWidth }

    var fittingWidth: CGFloat { min(Self.maxWidth, ceil(textStart + label.size().width + 1 + textEnd)) }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        if !item.typing || hovered {
            NSColor.labelColor.withAlphaComponent(hovered ? 0.2 : 0.13).setFill()
            shape.fill()
        }
        if let color = item.color {
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: Self.padding, y: (bounds.height - Self.dot) / 2, width: Self.dot, height: Self.dot)).fill()
        }
        let text = label, height = ceil(text.size().height)
        text.draw(with: NSRect(x: textStart, y: ((bounds.height - height) / 2).rounded(), width: max(0, bounds.width - textStart - textEnd), height: height),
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

    override func accessibilityRole() -> NSAccessibility.Role? { item.typing ? .button : .popUpButton }
    override func accessibilityLabel() -> String? { item.typing ? "You're typing in \(item.name). Send there instead" : "Sends to \(item.name)" }
}
