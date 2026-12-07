import AppKit
import CanvasCore

/// A group drawn as a titled region behind its members: exactly the group's frame (members'
/// bounds, padding, title band), tinted with its color. Only the title takes the mouse: drag
/// moves the members, double-click enters the group; the rest of the region lets clicks through
/// to the canvas so marquee selection still starts inside it. Title and border are in document
/// space: they scale with the canvas like everything on it and never redraw for a zoom.
@MainActor
final class GroupView: NSView, NSViewToolTipOwner {
    let objectID: ObjectID
    private(set) var spec: GroupSpec
    var members: [ObjectID] { spec.members }
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    /// The group's region in document coordinates.
    private(set) var region: NSRect = .zero
    /// The name of the agent terminal that made the group (`AuthorMark`), drawn small and muted
    /// after the title when the band has room.
    var author: String? {
        didSet {
            guard author != oldValue else { return }
            needsDisplay = true
            refreshToolTip()
        }
    }

    var onPress: ((NSEvent) -> Void)?
    var onDrag: ((NSEvent) -> Void)?
    var onRelease: ((NSEvent) -> Void)?
    var onMenu: (() -> NSMenu?)?

    init?(object: CanvasObject) {
        guard let spec = GroupSpec(object.props) else { return nil }
        objectID = object.id
        self.spec = spec
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(band)
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    nonisolated override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(_ object: CanvasObject) {
        guard let spec = GroupSpec(object.props), spec != self.spec else { return }
        self.spec = spec
        needsDisplay = true
        refreshToolTip()
    }

    /// Places the view for a region (document coordinates).
    func show(region: NSRect) {
        self.region = region
        if frame != region {
            frame = region
            needsDisplay = true
            refreshToolTip()
        }
    }

    private var tint: NSColor { spec.color.map { DrawingStyle.color($0) } ?? .secondaryLabelColor }
    private static let titleFont = NSFont.systemFont(ofSize: 15, weight: .semibold)
    private var displayTitle: String { spec.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Group" }
    private static let authorFont = NSFont.systemFont(ofSize: 12)

    /// Where the author mark draws: after the title, in what the band has left (truncated,
    /// dropped when too little is left); nil without one.
    private var authorRect: NSRect? {
        guard let author else { return nil }
        let natural = (AuthorMark.label(author) as NSString).size(withAttributes: [.font: Self.authorFont]).width.rounded(.up)
        let start = titleRect.maxX - 6
        let shown = min(natural, bounds.width - start - 12)
        guard shown >= min(natural, 40) else { return nil }
        return NSRect(x: start, y: 0, width: shown, height: CGFloat(GroupSpec.titleHeight))
    }

    private func refreshToolTip() {
        removeAllToolTips()
        if let rect = authorRect { addToolTip(rect, owner: self, userData: nil) }
    }

    nonisolated func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        MainActor.assumeIsolated { author.map(AuthorMark.toolTip) ?? "" }
    }

    /// The title's hit and draw area in view coordinates. Hit testing asks on every scroll event
    /// and cursor rects on every pan frame, so the text width is measured once per title.
    var titleRect: NSRect {
        if titleWidth?.title != displayTitle {
            titleWidth = (displayTitle, (displayTitle as NSString).size(withAttributes: [.font: Self.titleFont]).width)
        }
        let width = min(bounds.width, (titleWidth?.width ?? 0) + 28)
        return NSRect(x: 0, y: 0, width: width, height: CGFloat(GroupSpec.titleHeight))
    }

    private var titleWidth: (title: String, width: CGFloat)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let superview else { return nil }
        return titleRect.contains(convert(point, from: superview)) ? self : nil
    }

    /// The region is a layer's fill and border, composited without a backing store: a group can be
    /// far bigger than the view, and a drawn region redraws every strip a pan uncovers. Only the
    /// title band (`TitleBand`) draws.
    override var wantsUpdateLayer: Bool { true }

    private let regionLayer = CALayer()

    override func updateLayer() {
        guard let layer else { return }
        if regionLayer.superlayer == nil { layer.insertSublayer(regionLayer, at: 0) }
        let tint = isSelected ? NSColor.controlAccentColor : self.tint
        let width: CGFloat = isSelected ? 2.5 : 1.5
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            regionLayer.backgroundColor = tint.withAlphaComponent(spec.color == nil ? 0.05 : 0.08).cgColor
            regionLayer.borderColor = tint.withAlphaComponent(0.7).cgColor
        }
        // `draw` strokes a 12 pt rounded rect inset 1 pt; a layer border lies inside its frame.
        regionLayer.frame = bounds.insetBy(dx: 1 - width / 2, dy: 1 - width / 2)
        regionLayer.cornerRadius = 12 + width / 2
        regionLayer.borderWidth = width
        CATransaction.commit()
        band.frame = authorRect.map { titleRect.union($0) } ?? titleRect
        band.needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    /// `cacheDisplay` (view.snapshot, object renders) draws views rather than compositing layers.
    override func draw(_ dirtyRect: NSRect) {
        let box = bounds.insetBy(dx: 1, dy: 1)
        let tint = isSelected ? NSColor.controlAccentColor : self.tint
        let path = NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12)
        tint.withAlphaComponent(spec.color == nil ? 0.05 : 0.08).setFill()
        path.fill()
        path.lineWidth = isSelected ? 2.5 : 1.5
        tint.withAlphaComponent(0.7).setStroke()
        path.stroke()
    }

    private lazy var band = TitleBand(group: self)

    /// The title and author mark, in the group's coordinates (the band sits at its origin).
    fileprivate func drawTitle() {
        let perfStart = DevPerf.mark()
        defer { DevPerf.record("draw.GroupView", since: perfStart) }
        let title = titleRect
        let attributes: [NSAttributedString.Key: Any] = [.font: Self.titleFont, .foregroundColor: isSelected ? NSColor.controlAccentColor : (spec.color == nil ? NSColor.labelColor : tint)]
        let text = displayTitle as NSString
        let size = text.size(withAttributes: attributes)
        let origin = NSPoint(x: title.minX + 14, y: title.midY - size.height / 2 + 2)
        text.draw(with: NSRect(origin: origin, size: NSSize(width: max(0, title.width - 20), height: size.height)),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
        if let author, let rect = authorRect {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            let mark: [NSAttributedString.Key: Any] = [.font: Self.authorFont, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style]
            let label = AuthorMark.label(author) as NSString
            let height = label.size(withAttributes: mark).height
            label.draw(with: NSRect(x: rect.minX, y: origin.y + (size.height - height) / 2 + 1, width: rect.width, height: height),
                       options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: mark)
        }
    }

    override func mouseDown(with event: NSEvent) {
        onPress?(event)
    }

    override func mouseDragged(with event: NSEvent) { onDrag?(event) }
    override func mouseUp(with event: NSEvent) { onRelease?(event) }
    override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }

    override func resetCursorRects() {
        addCursorRect(titleRect, cursor: .openHand)
    }
}

/// A group's title band: a strip the height of the title, so a pan uncovers little of it.
@MainActor
private final class TitleBand: NSView {
    unowned let group: GroupView

    init(group: GroupView) {
        self.group = group
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    nonisolated override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) { group.drawTitle() }
}
