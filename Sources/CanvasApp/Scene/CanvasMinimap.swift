import AppKit
import CanvasCore

/// Collapsible 2D spatial minimap in the bottom-right corner. Board objects paint only when
/// `update(groups:tiles:)` runs; pan/zoom moves `viewportLayer` purely in Core Animation.
@MainActor
final class CanvasMinimap: NSView {
    struct MapGroup: Equatable {
        var frame: NSRect
    }
    struct MapTile: Equatable {
        var frame: NSRect
        var color: NSColor?
    }

    static let collapsedDefaultsKey = "canvas.minimapCollapsed"
    private static let expandedSize = NSSize(width: 184, height: 116)
    private static let collapsedSize = NSSize(width: 28, height: 28)
    private static let padding: CGFloat = 8

    var onJump: ((NSPoint) -> Void)?

    private let content = MinimapContentView()
    private let viewportLayer = CALayer()
    private let toggleButton = NSButton()
    private var widthConstraint: NSLayoutConstraint!
    private var heightConstraint: NSLayoutConstraint!
    private var collapsed = UserDefaults.standard.bool(forKey: collapsedDefaultsKey)
    private var worldBounds = NSRect.zero
    private var lastVisible = NSRect.zero
    private var lastViewportRect = CGRect.null

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        layer?.masksToBounds = true

        content.wantsLayer = true
        content.layerContentsRedrawPolicy = .onSetNeedsDisplay
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)

        viewportLayer.borderWidth = 1.5
        viewportLayer.cornerRadius = 2
        viewportLayer.actions = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull()]
        applyColors()
        content.layer?.addSublayer(viewportLayer)

        toggleButton.isBordered = false
        toggleButton.refusesFirstResponder = true
        toggleButton.imagePosition = .imageOnly
        toggleButton.contentTintColor = .secondaryLabelColor
        toggleButton.target = self
        toggleButton.action = #selector(toggleCollapsed)
        toggleButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(toggleButton)

        widthConstraint = widthAnchor.constraint(equalToConstant: Self.expandedSize.width)
        heightConstraint = heightAnchor.constraint(equalToConstant: Self.expandedSize.height)
        NSLayoutConstraint.activate([
            widthConstraint,
            heightConstraint,
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            toggleButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            toggleButton.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            toggleButton.widthAnchor.constraint(equalToConstant: 22),
            toggleButton.heightAnchor.constraint(equalToConstant: 22),
        ])
        applyCollapsedState()
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
        content.needsDisplay = true
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
            viewportLayer.borderColor = NSColor.controlAccentColor.cgColor
            viewportLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
        }
    }

    @objc private func toggleCollapsed() {
        collapsed.toggle()
        UserDefaults.standard.set(collapsed, forKey: Self.collapsedDefaultsKey)
        applyCollapsedState()
    }

    private func applyCollapsedState() {
        content.isHidden = collapsed
        let size = collapsed ? Self.collapsedSize : Self.expandedSize
        widthConstraint.constant = size.width
        heightConstraint.constant = size.height
        let symbol = collapsed ? "map" : "chevron.down.right.and.chevron.up.left"
        toggleButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: collapsed ? "Show minimap" : "Hide minimap")?
            .withSymbolConfiguration(.init(pointSize: collapsed ? 12 : 9, weight: .semibold))
        toggleButton.toolTip = collapsed ? "Show minimap" : "Hide minimap"
        if !collapsed { placeViewport() }
    }

    func update(groups: [MapGroup], tiles: [MapTile], visible: NSRect) {
        if groups != content.groups || tiles != content.tiles {
            var union = NSRect.null
            for g in groups where !g.frame.isEmpty { union = union.union(g.frame) }
            for t in tiles where !t.frame.isEmpty { union = union.union(t.frame) }
            if !union.isNull {
                union = union.insetBy(dx: -120, dy: -120)
            }
            worldBounds = union.isNull ? .zero : union
            content.groups = groups
            content.tiles = tiles
            content.worldBounds = worldBounds
            content.needsDisplay = true
        }
        lastVisible = visible
        placeViewport()
    }

    func updateViewport(_ visible: NSRect) {
        lastVisible = visible
        guard !collapsed else { return }
        placeViewport()
    }

    private func mapTransform() -> (scale: CGFloat, offset: NSPoint)? {
        guard !worldBounds.isEmpty, content.bounds.width > 2 * Self.padding, content.bounds.height > 2 * Self.padding else { return nil }
        let usableW = content.bounds.width - 2 * Self.padding
        let usableH = content.bounds.height - 2 * Self.padding
        let scale = min(usableW / worldBounds.width, usableH / worldBounds.height)
        let ox = Self.padding + (usableW - worldBounds.width * scale) / 2
        let oy = Self.padding + (usableH - worldBounds.height * scale) / 2
        return (scale, NSPoint(x: ox, y: oy))
    }

    private func placeViewport() {
        guard let t = mapTransform(), !lastVisible.isEmpty else {
            guard !viewportLayer.isHidden || !lastViewportRect.isNull else { return }
            lastViewportRect = .null
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            viewportLayer.isHidden = true
            CATransaction.commit()
            return
        }
        let x = t.offset.x + (lastVisible.minX - worldBounds.minX) * t.scale
        let y = t.offset.y + (lastVisible.minY - worldBounds.minY) * t.scale
        let w = max(6, lastVisible.width * t.scale)
        let h = max(6, lastVisible.height * t.scale)
        let newRect = CGRect(x: x, y: y, width: w, height: h)
        if !viewportLayer.isHidden && !lastViewportRect.isNull
            && abs(newRect.minX - lastViewportRect.minX) < 0.5
            && abs(newRect.minY - lastViewportRect.minY) < 0.5
            && abs(newRect.width - lastViewportRect.width) < 0.5
            && abs(newRect.height - lastViewportRect.height) < 0.5 {
            return
        }
        lastViewportRect = newRect
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        viewportLayer.isHidden = false
        viewportLayer.frame = newRect
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        placeViewport()
    }

    override func mouseDown(with event: NSEvent) {
        guard !collapsed else { return }
        jump(for: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard !collapsed else { return }
        jump(for: event)
    }

    private func jump(for event: NSEvent) {
        guard let t = mapTransform() else { return }
        let local = content.convert(event.locationInWindow, from: nil)
        let docX = worldBounds.minX + (local.x - t.offset.x) / t.scale
        let docY = worldBounds.minY + (local.y - t.offset.y) / t.scale
        onJump?(NSPoint(x: docX, y: docY))
    }
}

@MainActor
private final class MinimapContentView: NSView {
    var groups: [CanvasMinimap.MapGroup] = []
    var tiles: [CanvasMinimap.MapTile] = []
    var worldBounds = NSRect.zero

    nonisolated override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard !worldBounds.isEmpty else { return }
        let pad: CGFloat = 8
        let usableW = bounds.width - 2 * pad
        let usableH = bounds.height - 2 * pad
        guard usableW > 0, usableH > 0 else { return }
        let scale = min(usableW / worldBounds.width, usableH / worldBounds.height)
        let ox = pad + (usableW - worldBounds.width * scale) / 2
        let oy = pad + (usableH - worldBounds.height * scale) / 2

        func map(_ r: NSRect) -> NSRect {
            NSRect(x: ox + (r.minX - worldBounds.minX) * scale,
                   y: oy + (r.minY - worldBounds.minY) * scale,
                   width: max(2, r.width * scale),
                   height: max(2, r.height * scale))
        }

        NSColor.controlAccentColor.withAlphaComponent(0.08).setFill()
        NSColor.controlAccentColor.withAlphaComponent(0.35).setStroke()
        for g in groups {
            let path = NSBezierPath(roundedRect: map(g.frame), xRadius: 2, yRadius: 2)
            path.fill()
            path.lineWidth = 0.75
            path.stroke()
        }
        for t in tiles {
            let fill = (t.color ?? NSColor.secondaryLabelColor).withAlphaComponent(t.color == nil ? 0.45 : 0.9)
            fill.setFill()
            NSBezierPath(roundedRect: map(t.frame), xRadius: 1.5, yRadius: 1.5).fill()
        }
    }
}
