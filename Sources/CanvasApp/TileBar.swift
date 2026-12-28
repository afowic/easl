import AppKit
import CanvasCore

/// The bar above the composer that steps through the board's tiles like slides: ‹ and ›, one tick
/// per tile in `TileOrder`, the position, Zoom to Fit and the zoom level. Hovering a tick previews
/// its tile, a click flies there. In an entered group it lists only that group's tiles, after the
/// group's name, which leaves the group. A tick's color is what its tile's title dot or marker says.
@MainActor
final class TileBar: NSVisualEffectView {
    struct Item: Equatable {
        let id: ObjectID
        /// Nil for a tile with nothing to say.
        let color: NSColor?
        /// True on the first tile of a new group/section divider.
        var groupBreak: Bool = false
    }

    /// `joining`: a further step of one scroll across the tiles.
    var onGo: ((_ tile: ObjectID, _ joining: Bool) -> Void)?
    var onFit: (() -> Void)?
    var onLeaveGroup: (() -> Void)?
    var onZoom: ((CGFloat) -> Void)?
    /// The tick under the pointer and its center in window coordinates; nil when none is.
    var onHover: ((_ tile: ObjectID?, _ x: CGFloat) -> Void)?
    var onToggleWork: (() -> Void)?

    private var items: [Item] = []
    private var current: Int?
    /// The last tile current: what focusing goes back to once nothing is selected.
    private var last: ObjectID?
    private var percent = 0
    private var fitted = false
    /// Precise scrolling not yet worth a step, and when the last step by scrolling was.
    private var scrolled: CGFloat = 0
    private var scrollStepped: TimeInterval = 0
    /// The entered group's name; nil on the whole board.
    private var group: String?
    private let leave = NSButton()
    private let fit = NSButton()
    private let ticks = TickStrip()
    private let count = NSTextField(labelWithString: "")
    private let zoom = NSButton()
    private let workBadge = NSButton()
    private let workDot = NSView()
    private var workCount = 0
    private var workTone: NSColor?
    private var workOpen = false

    init() {
        super.init(frame: .zero)
        ComposerBar.styleBar(self)

        let previous = button("chevron.left", "Previous tile", #selector(goPrevious))
        let next = button("chevron.right", "Next tile", #selector(goNext))
        style(fit, #selector(toggleFit))
        showFit()
        zoom.isBordered = false
        zoom.refusesFirstResponder = true
        zoom.toolTip = "Board zoom"
        zoom.target = self
        zoom.action = #selector(showZoomMenu)
        leave.isBordered = false
        leave.refusesFirstResponder = true
        leave.isHidden = true
        leave.toolTip = "Leave group (Esc)"
        leave.target = self
        leave.action = #selector(leaveGroup)
        leave.imagePosition = .imageTrailing
        leave.contentTintColor = .secondaryLabelColor
        leave.lineBreakMode = .byTruncatingTail
        leave.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        leave.widthAnchor.constraint(lessThanOrEqualToConstant: 180).isActive = true
        count.textColor = .secondaryLabelColor
        ticks.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        ticks.onHover = { [weak self] index in
            guard let self else { return }
            guard let index else { return self.onHover?(nil, 0) ?? () }
            self.onHover?(self.items[index].id, self.ticks.convert(NSPoint(x: self.ticks.center(index), y: 0), to: nil).x)
        }
        ticks.onClick = { [weak self] index in self?.go(index) }
        ticks.onStep = { [weak self] forward in self?.step(forward) }

        ticks.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        count.alignment = .right
        zoom.alignment = .right

        let stack = NSStackView(views: [leave, previous, ticks, next, count, fit, zoom, workBadge])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.setCustomSpacing(4, after: leave)
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        styleWorkBadge()
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            height, countWidth, zoomWidth,
        ])
        zoomWidth.constant = Self.width("400%")
        updateWorkBadge()
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.cgColor
            updateWorkBadge()
        }
    }

    private func styleWorkBadge() {
        workBadge.isBordered = false
        workBadge.refusesFirstResponder = true
        workBadge.wantsLayer = true
        workBadge.layer?.cornerRadius = 10
        workBadge.layer?.borderWidth = 1
        workBadge.target = self
        workBadge.action = #selector(toggleWorkClicked)
        workBadge.toolTip = "Work & Running Jobs (H)"
        workBadge.setAccessibilityLabel("Work Panel")
        workBadge.translatesAutoresizingMaskIntoConstraints = false
        workBadge.heightAnchor.constraint(equalToConstant: 20).isActive = true

        workDot.wantsLayer = true
        workDot.layer?.cornerRadius = 3
        workDot.translatesAutoresizingMaskIntoConstraints = false
        workBadge.addSubview(workDot)
        NSLayoutConstraint.activate([
            workDot.widthAnchor.constraint(equalToConstant: 6),
            workDot.heightAnchor.constraint(equalToConstant: 6),
            workDot.leadingAnchor.constraint(equalTo: workBadge.leadingAnchor, constant: 7),
            workDot.centerYAnchor.constraint(equalTo: workBadge.centerYAnchor),
        ])
    }

    @objc private func toggleWorkClicked() { onToggleWork?() }

    func show(workCount count: Int, tone: NSColor?, open: Bool) {
        guard count != workCount || tone != workTone || open != workOpen else { return }
        workCount = count
        workTone = tone
        workOpen = open
        updateWorkBadge()
    }

    private func updateWorkBadge() {
        let label = workCount > 0 ? "Work · \(workCount)" : "Work"
        let font = ChromeText.font(.monospacedDigitSystemFont(ofSize: 11, weight: .semibold))
        let fg: NSColor = workOpen ? .controlAccentColor : .labelColor
        let bg: NSColor = workOpen ? NSColor.controlAccentColor.withAlphaComponent(0.16) : NSColor.labelColor.withAlphaComponent(0.06)
        let border: NSColor = workOpen ? NSColor.controlAccentColor.withAlphaComponent(0.55) : NSColor.separatorColor
        let text = NSMutableAttributedString(string: "   " + label + " ", attributes: [.font: font, .foregroundColor: fg])
        workBadge.attributedTitle = text
        workBadge.layer?.backgroundColor = bg.cgColor
        workBadge.layer?.borderColor = border.cgColor
        workDot.layer?.backgroundColor = (workTone ?? .tertiaryLabelColor).cgColor
        workDot.isHidden = false
        let width = ceil((("   " + label + " ") as NSString).size(withAttributes: [.font: font]).width) + 12
        workBadgeWidth.constant = width
    }

    private lazy var height = heightAnchor.constraint(equalToConstant: ComposerBar.unfocusedHeight)
    /// Both labels keep the width of their longest text, so stepping and zooming don't resize the bar.
    private lazy var countWidth = count.widthAnchor.constraint(equalToConstant: 0)
    private lazy var zoomWidth = zoom.widthAnchor.constraint(equalToConstant: 0)
    private lazy var workBadgeWidth: NSLayoutConstraint = {
        let c = workBadge.widthAnchor.constraint(equalToConstant: 56)
        c.isActive = true
        return c
    }()
    private static func width(_ text: String) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) + 4 }
    private static var font: NSFont { ChromeText.font(.monospacedDigitSystemFont(ofSize: 12, weight: .medium)) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func button(_ symbol: String, _ title: String, _ action: Selector) -> NSButton {
        let button = NSButton()
        style(button, action)
        show(symbol, title, on: button)
        return button
    }

    private func show(_ symbol: String, _ title: String, on button: NSButton) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        button.toolTip = title
    }

    private func style(_ button: NSButton, _ action: Selector) {
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = .secondaryLabelColor
        button.refusesFirstResponder = true
        button.target = self
        button.action = action
        button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        button.heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    func show(_ items: [Item], current id: ObjectID?) {
        let current = id.flatMap { id in items.firstIndex { $0.id == id } }
        guard items != self.items || current != self.current else { return }
        self.items = items
        self.current = current
        if current != nil { last = id }
        ticks.show(items.map(\.color), breaks: items.map(\.groupBreak), current: current)
        showCount()
    }

    func show(current id: ObjectID?) {
        let current = id.flatMap { id in items.firstIndex { $0.id == id } }
        guard current != self.current else { return }
        self.current = current
        if current != nil { last = id }
        ticks.show(current: current)
        showCount()
    }

    func show(group name: String?) {
        guard name != group else { return }
        group = name
        leave.isHidden = name == nil
        showGroup()
        showFit()
    }

    private func showGroup() {
        guard let group else { return }
        leave.attributedTitle = NSAttributedString(string: group, attributes: [.font: Self.font, .foregroundColor: NSColor.labelColor])
        leave.setAccessibilityLabel("Leave group \(group)")
    }

    /// `fitted`: the view shows the whole board, or the whole entered group, so the button focuses a tile instead.
    func show(zoom value: CGFloat, fitted: Bool) {
        if fitted != self.fitted {
            self.fitted = fitted
            showFit()
        }
        let percent = Int((value * 100).rounded())
        guard percent != self.percent else { return }
        self.percent = percent
        showZoom()
    }

    func chromeTextChanged() {
        height.constant = ComposerBar.unfocusedHeight
        zoomWidth.constant = Self.width("400%")
        showGroup()
        showCount()
        showZoom()
        updateWorkBadge()
    }

    private func showCount() {
        count.font = Self.font
        let total = items.count == 1 ? "1 tile" : "\(items.count) tiles"
        count.stringValue = current.map { "\($0 + 1)/\(items.count)" } ?? total
        countWidth.constant = max(Self.width(total), Self.width("\(items.count)/\(items.count)"))
    }

    private func showZoom() {
        zoom.attributedTitle = NSAttributedString(string: "\(percent)%", attributes: [
            .font: Self.font, .foregroundColor: NSColor.secondaryLabelColor,
        ])
    }

    private func showFit() {
        if fitted {
            show("arrow.up.left.and.arrow.down.right", "Focus tile", on: fit)
        } else {
            show("arrow.down.right.and.arrow.up.left", group == nil ? "Show whole board" : "Show whole group", on: fit)
        }
    }

    private func go(_ index: Int, joining: Bool = false) {
        guard items.indices.contains(index) else { return }
        onGo?(items[index].id, joining)
    }

    func step(_ forward: Bool) {
        guard !items.isEmpty else { return }
        go(index(after: forward ? 1 : -1))
    }

    /// The tile `steps` on from the current one, going round past either end. With no tile current,
    /// forward starts at the first and back at the last.
    private func index(after steps: Int) -> Int {
        let index = ((current ?? (steps > 0 ? -1 : items.count)) + steps) % items.count
        return index < 0 ? index + items.count : index
    }

    @objc private func leaveGroup() { onLeaveGroup?() }
    @objc private func goPrevious() { step(false) }
    @objc private func goNext() { step(true) }

    @objc private func toggleFit() {
        guard fitted else { onFit?(); return }
        go(current ?? items.firstIndex { $0.id == last } ?? 0)
    }

    /// Scrolling down or right steps forward: a tile per wheel notch, or per `scrollStep` points
    /// of a trackpad. Momentum is dropped, so the bar stops with the fingers.
    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty, !items.isEmpty else { return }
        if event.phase == .began { scrolled = 0 }
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        let delta = -(abs(dx) > abs(dy) ? dx : dy)
        guard delta != 0 else { return }
        let steps: Int
        if event.hasPreciseScrollingDeltas {
            if delta * scrolled < 0 { scrolled = 0 }
            scrolled += delta
            steps = Int(scrolled / Self.scrollStep)
            scrolled -= CGFloat(steps) * Self.scrollStep
        } else {
            steps = delta > 0 ? 1 : -1
        }
        guard steps != 0 else { return }
        let target = index(after: steps)
        guard target != current else { return }
        // The preview would cover the tile flown to.
        onHover?(nil, 0)
        go(target, joining: event.timestamp - scrollStepped < 1)
        scrollStepped = event.timestamp
    }

    private static let scrollStep: CGFloat = 30

    private static let zoomLevels = [25, 50, 75, 100, 125, 150, 200, 300, 400]

    /// To the nearest zoom level above or below the current zoom; stays put past the last one.
    func stepZoom(_ up: Bool) {
        guard let level = up ? Self.zoomLevels.first(where: { $0 > percent }) : Self.zoomLevels.last(where: { $0 < percent }) else { return }
        onZoom?(CGFloat(level) / 100)
    }

    @objc private func showZoomMenu() {
        let menu = NSMenu()
        for level in Self.zoomLevels {
            let item = MenuAction.item("\(level)%") { [weak self] in self?.onZoom?(CGFloat(level) / 100) }
            item.state = level == percent ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: zoom.isFlipped ? 0 : zoom.bounds.maxY), in: zoom)
    }
}

/// The ticks. One view draws them all, so a board of hundreds costs one layer; past `maxWidth`
/// they draw closer together.
private final class TickStrip: NSView {
    private static let pitch: CGFloat = 10
    private static let dividerGap: CGFloat = 8

    var onHover: ((Int?) -> Void)?
    var onClick: ((Int) -> Void)?
    var onStep: ((Bool) -> Void)?
    private var colors: [NSColor?] = []
    private var breaks: [Bool] = []
    private var current: Int?
    private var hovered: Int?
    private var cachedWidth: CGFloat = -1
    private var centers: [CGFloat] = []
    private var dividerXs: [CGFloat] = []

    init() {
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    private var breakCount: Int { breaks.enumerated().reduce(0) { $0 + ($1.offset > 0 && $1.element ? 1 : 0) } }

    override var intrinsicContentSize: NSSize {
        NSSize(width: CGFloat(colors.count) * Self.pitch + CGFloat(breakCount) * Self.dividerGap, height: 24)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func show(_ colors: [NSColor?], breaks: [Bool], current: Int?) {
        let resized = colors.count != self.colors.count || breaks != self.breaks
        self.colors = colors
        self.breaks = breaks
        self.current = current
        if resized {
            cachedWidth = -1
            invalidateIntrinsicContentSize()
            hover(nil)
        }
        needsDisplay = true
    }

    func show(current: Int?) {
        guard current != self.current else { return }
        self.current = current
        needsDisplay = true
    }

    private func layoutPositions() {
        guard cachedWidth != bounds.width else { return }
        cachedWidth = bounds.width
        centers.removeAll(keepingCapacity: true)
        dividerXs.removeAll(keepingCapacity: true)
        guard !colors.isEmpty else { return }
        let bCount = breakCount
        let idealTotal = CGFloat(colors.count) * Self.pitch + CGFloat(bCount) * Self.dividerGap
        let scale = idealTotal > 0 ? min(1, bounds.width / idealTotal) : 1
        let step = (bounds.width - CGFloat(bCount) * Self.dividerGap * scale) / CGFloat(colors.count)
        let gap = Self.dividerGap * scale
        var cursor: CGFloat = 0
        for i in colors.indices {
            if i > 0, i < breaks.count, breaks[i] {
                dividerXs.append(cursor + gap / 2)
                cursor += gap
            }
            centers.append(cursor + step / 2)
            cursor += step
        }
    }

    func center(_ index: Int) -> CGFloat {
        layoutPositions()
        guard centers.indices.contains(index) else { return 0 }
        return centers[index]
    }

    private func index(_ event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        layoutPositions()
        guard bounds.contains(point), !centers.isEmpty else { return nil }
        var best = 0
        var bestDist = abs(point.x - centers[0])
        for i in 1..<centers.count {
            let d = abs(point.x - centers[i])
            if d < bestDist { bestDist = d; best = i }
        }
        return best
    }

    private func hover(_ index: Int?) {
        guard index != hovered else { return }
        hovered = index
        needsDisplay = true
        onHover?(index)
    }

    override func draw(_ dirtyRect: NSRect) {
        layoutPositions()
        let approxStep = bounds.width / CGFloat(max(1, colors.count))
        let width = min(3, max(1, approxStep * 0.4))
        NSColor.separatorColor.setFill()
        for dx in dividerXs {
            NSRect(x: dx.rounded() - 0.5, y: (bounds.height - 14) / 2, width: 1, height: 14).fill()
        }
        for (index, color) in colors.enumerated() {
            let cx = centers.indices.contains(index) ? centers[index] : (CGFloat(index) + 0.5) * approxStep
            let raised = index == current || index == hovered
            let height: CGFloat = raised ? 18 : 10
            (raised ? NSColor.labelColor : color ?? .secondaryLabelColor).setFill()
            let tick = NSRect(x: cx - width / 2, y: (bounds.height - height) / 2, width: width, height: height)
            NSBezierPath(roundedRect: tick, xRadius: width / 2, yRadius: width / 2).fill()
            if raised, let color {
                color.setFill()
                NSBezierPath(ovalIn: NSRect(x: cx - 1.5, y: 0, width: 3, height: 3)).fill()
            }
        }
    }

    override func mouseEntered(with event: NSEvent) { hover(index(event)) }
    override func mouseMoved(with event: NSEvent) { hover(index(event)) }
    override func mouseExited(with event: NSEvent) { hover(nil) }
    override func mouseDown(with event: NSEvent) {
        guard let index = index(event) else { return }
        // The preview would cover the tile flown to; it is back on the next tick hovered.
        onHover?(nil)
        onClick?(index)
    }

    override func viewDidHide() {
        super.viewDidHide()
        hover(nil)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .incrementor }
    override func accessibilityLabel() -> String? { "Tiles" }
    override func accessibilityValue() -> Any? { current.map { "\($0 + 1) of \(colors.count)" } ?? "\(colors.count) tiles" }
    override func accessibilityPerformIncrement() -> Bool { onStep?(true); return true }
    override func accessibilityPerformDecrement() -> Bool { onStep?(false); return true }
}

/// What a hovered tick shows above the bar: the tile's picture, its title, and why it needs the
/// user. It takes no clicks.
@MainActor
final class TilePreview: NSVisualEffectView {
    private static let picture = NSSize(width: 240, height: 150)
    private static let padding: CGFloat = 8
    private static let width = picture.width + 2 * padding
    private let image = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private var loading: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        image.imageScaling = .scaleProportionallyUpOrDown
        for label in [title, detail] { label.lineBreakMode = .byTruncatingTail }
        detail.textColor = .secondaryLabelColor
        for view in [image, title, detail] { addSubview(view) }
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Shows `tile` centered on `x`, `bottom` points up, both in the superview's coordinates.
    func show(_ tile: TileFrameView, detail text: String, x: CGFloat, bottom: CGFloat) {
        guard let superview else { return }
        title.stringValue = tile.title
        title.font = ChromeText.font(.systemFont(ofSize: 12, weight: .medium))
        detail.stringValue = text
        detail.font = ChromeText.font(.systemFont(ofSize: 11))
        let line = ChromeText.scaled(16), pad = Self.padding, size = Self.picture
        let width = Self.width
        frame = NSRect(x: max(pad, min(x - width / 2, superview.bounds.width - width - pad)).rounded(), y: bottom,
                       width: width, height: size.height + 2 * line + 3 * pad)
        detail.frame = NSRect(x: pad, y: pad, width: size.width, height: line)
        title.frame = NSRect(x: pad, y: pad + line, width: size.width, height: line)
        image.frame = NSRect(origin: NSPoint(x: pad, y: 2 * pad + 2 * line), size: size)
        image.image = nil
        isHidden = false
        loading?.cancel()
        loading = Task { [weak self, weak tile] in
            // Sweeping across the ticks pictures only the one the pointer rests on.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, let picture = await tile?.thumbnail(), !Task.isCancelled else { return }
            self?.image.image = picture
        }
    }

    func hide() {
        loading?.cancel()
        isHidden = true
    }
}
