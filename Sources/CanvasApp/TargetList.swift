import AppKit
import CanvasCore

/// The terminals a prompt can go to, opened above the composer from its "To" line: their names at
/// the left, the highlighted one's screen at the right, redrawn while it shows. It keeps its size
/// however many terminals there are; the names scroll.
///
/// It never takes the keyboard, so the composer stays as it was: while it is open ↑/↓ highlight,
/// Return picks and Esc closes, and any other key closes it and goes where it was going.
@MainActor
final class TargetList: NSVisualEffectView, NSTableViewDataSource, NSTableViewDelegate {
    struct Row: Equatable {
        let id: ObjectID
        let name: String
        /// Its agent's lifecycle color; nil for a plain shell.
        let color: NSColor?
        let folder: String
        /// What it is doing, or what it asks.
        let status: String
        let blocked: Bool
        let picked: Bool
    }

    var onPick: ((ObjectID) -> Void)?
    var tile: ((ObjectID) -> TileFrameView?)?
    /// The line it opens from: a click there doesn't close it, its buttons do what they do.
    weak var line: NSView?

    static let size = NSSize(width: 900, height: 460)
    private static let listWidth: CGFloat = 230
    private static let padding: CGFloat = 8
    private static let refreshInterval: Duration = .seconds(2)

    private let table = NavigatorTable()
    private let list = NSScrollView()
    private let name = NSTextField(labelWithString: "")
    private let folder = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let screen = NSImageView()
    private let missing = NSTextField(labelWithString: "Its screen can't be read")
    private var rows: [Row] = []
    private var monitor: Any?
    private var drawing: (id: ObjectID, task: Task<Void, Never>)?

    var isOpen: Bool { !isHidden }

    init() {
        super.init(frame: .zero)
        ComposerBar.styleBar(self)
        isHidden = true
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("terminal"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.style = .plain
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.backgroundColor = .clear
        table.refusesFirstResponder = true
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Terminals")
        table.onClick = { [weak self] in self?.pick($0) }
        list.documentView = table
        list.drawsBackground = false
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        list.scrollerStyle = .overlay
        list.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        for label in [name, folder, status] { label.lineBreakMode = .byTruncatingTail }
        folder.lineBreakMode = .byTruncatingHead
        folder.textColor = .secondaryLabelColor
        folder.alignment = .right
        missing.textColor = .secondaryLabelColor
        screen.imageScaling = .scaleProportionallyUpOrDown
        screen.imageAlignment = .alignTopLeft
        screen.wantsLayer = true
        screen.layer?.cornerRadius = 7
        screen.layer?.borderWidth = 1
        screen.layer?.masksToBounds = true
        for view in [list, name, folder, status, screen, missing] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Open / close

    /// Opens with `highlighted` highlighted.
    func open(_ rows: [Row], highlighted: ObjectID?) {
        table.rowHeight = ChromeText.scaled(30)
        name.font = ChromeText.font(.systemFont(ofSize: 14, weight: .semibold))
        for label in [folder, status, missing] { label.font = ChromeText.font(.systemFont(ofSize: 12)) }
        self.rows = rows
        isHidden = false
        needsLayout = true
        table.reloadData()
        highlight(rows.firstIndex { $0.id == highlighted } ?? 0)
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            if let self, event.window === self.window { self.press(event) }
            return event
        }
    }

    /// The terminals changed while open; the highlighted one stays highlighted.
    func update(_ rows: [Row]) {
        guard isOpen, rows != self.rows else { return }
        guard !rows.isEmpty else { return close() }
        let row = table.selectedRow
        let id = self.rows.indices.contains(row) ? self.rows[row].id : nil
        self.rows = rows
        table.reloadData()
        highlight(rows.firstIndex { $0.id == id } ?? min(max(row, 0), rows.count - 1))
    }

    func close() {
        guard isOpen else { return }
        isHidden = true
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        drawing?.task.cancel()
        drawing = nil
        screen.image = nil
    }

    private func press(_ event: NSEvent) {
        let inside = [self, line].contains { $0.map { $0.bounds.contains($0.convert(event.locationInWindow, from: nil)) } ?? false }
        if !inside { close() }
    }

    /// A key pressed in the window, before whatever has the keyboard sees it: true when it was the
    /// list's.
    func handleKey(_ event: NSEvent) -> Bool {
        guard isOpen else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (event.keyCode, modifiers.isEmpty) {
        case (125, true): highlight(min(table.selectedRow + 1, rows.count - 1))
        case (126, true): highlight(max(table.selectedRow - 1, 0))
        case (36, true), (76, true): pick(table.selectedRow)
        case (53, true): close()
        default:
            close()
            return false
        }
        return true
    }

    private func pick(_ row: Int) {
        guard rows.indices.contains(row) else { return }
        onPick?(rows[row].id)
    }

    override func mouseMoved(with event: NSEvent) {
        let row = table.row(at: table.convert(event.locationInWindow, from: nil))
        if row >= 0, row != table.selectedRow { table.selectRowIndexes([row], byExtendingSelection: false) }
    }

    private func highlight(_ row: Int) {
        guard rows.indices.contains(row) else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        showHighlighted()
    }

    // MARK: The highlighted terminal

    private func showHighlighted() {
        guard isOpen, rows.indices.contains(table.selectedRow) else { return }
        let row = rows[table.selectedRow]
        name.stringValue = row.name
        folder.stringValue = row.folder
        status.stringValue = row.status
        status.textColor = row.blocked ? .systemOrange : .secondaryLabelColor
        needsLayout = true
        guard drawing?.id != row.id else { return }
        drawing?.task.cancel()
        missing.isHidden = true
        drawing = (row.id, Task { [weak self] in
            // Sweeping down the names draws only the one the pointer rests on.
            try? await Task.sleep(for: .milliseconds(40))
            while !Task.isCancelled {
                guard let self else { return }
                await self.draw(row.id)
                try? await Task.sleep(for: Self.refreshInterval)
            }
        })
    }

    private func draw(_ id: ObjectID) async {
        var image: NSImage?
        if let content = tile?(id)?.content, content.bounds.width > 0, content.bounds.height > 0 {
            let size = content.bounds.size
            let fit = min(screen.bounds.width / size.width, screen.bounds.height / size.height)
            let render = await content.render(TileRenderRequest(size: size, scale: fit * (window?.backingScaleFactor ?? 2), full: false, appearance: effectiveAppearance))
            image = render.state == .rendered ? render.image : nil
        }
        guard !Task.isCancelled else { return }
        screen.image = image
        missing.isHidden = image != nil
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        let pad = Self.padding, line = ChromeText.scaled(18)
        list.frame = NSRect(x: pad, y: pad, width: Self.listWidth, height: max(0, bounds.height - 2 * pad))
        let x = list.frame.maxX + pad + 4, width = max(0, bounds.width - x - pad)
        let top = bounds.height - pad - 2 - line
        let nameWidth = min(ceil(name.attributedStringValue.size().width) + 6, width * 0.6)
        name.frame = NSRect(x: x, y: top, width: nameWidth, height: line)
        folder.frame = NSRect(x: x + nameWidth + 12, y: top, width: max(0, width - nameWidth - 12), height: line)
        status.frame = NSRect(x: x, y: top - line, width: width, height: line)
        screen.frame = NSRect(x: x, y: pad, width: width, height: max(0, top - line - 6 - pad))
        let size = missing.intrinsicContentSize
        missing.frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2, width: size.width, height: size.height)
    }

    override func updateLayer() {
        super.updateLayer()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            screen.layer?.borderColor = NSColor.separatorColor.cgColor
            screen.layer?.backgroundColor = TerminalConfig.shared.style(for: effectiveAppearance).background.cgColor
        }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: TargetCell.identifier, owner: nil) as? TargetCell ?? TargetCell()
        cell.show(rows[row])
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { TargetRowView() }

    func tableViewSelectionDidChange(_ notification: Notification) { showHighlighted() }
}

private final class TargetRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.13).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

/// A terminal's name after its agent's dot, checked when prompts go to it.
private final class TargetCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("target.cell")
    private let dot = NSView()
    private let name = NSTextField(labelWithString: "")
    private let check = NSImageView()

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        name.lineBreakMode = .byTruncatingMiddle
        check.contentTintColor = .controlAccentColor
        for view in [dot, name, check] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    func show(_ row: TargetList.Row) {
        dot.layer?.backgroundColor = (row.color ?? .clear).cgColor
        name.stringValue = row.name
        name.font = ChromeText.font(.systemFont(ofSize: 13, weight: .medium))
        check.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Prompts go here")?
            .withSymbolConfiguration(.init(pointSize: ChromeText.size(11), weight: .bold))
        check.isHidden = !row.picked
        toolTip = row.name
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = name.intrinsicContentSize.height, side = ChromeText.scaled(16)
        dot.frame = NSRect(x: 9, y: (bounds.height - 8) / 2, width: 8, height: 8)
        check.frame = NSRect(x: bounds.width - side - 8, y: (bounds.height - side) / 2, width: side, height: side)
        let end = check.isHidden ? bounds.width - 8 : check.frame.minX - 4
        name.frame = NSRect(x: 25, y: ((bounds.height - height) / 2).rounded(), width: max(0, end - 25), height: height)
    }
}
