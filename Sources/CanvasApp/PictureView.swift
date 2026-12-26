import AppKit

/// An image on the board. Its layer shows the image as it is and the compositor scales it:
/// `NSImageView` renders its image again at every step of a zoom.
class PictureView: NSView {
    var image: NSImage? {
        didSet {
            contents = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            needsDisplay = true
        }
    }
    /// Fills the bounds, rather than fitting inside them in proportion.
    var stretches = false {
        didSet { layerContentsPlacement = stretches ? .scaleAxesIndependently : .scaleProportionallyToFit }
    }
    private var contents: CGImage?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layerContentsPlacement = .scaleProportionallyToFit
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.contents = contents }

    /// `cacheDisplay` (view.snapshot) draws views rather than compositing layers.
    override func draw(_ dirtyRect: NSRect) {
        guard let image, image.size.width > 0, image.size.height > 0 else { return }
        if stretches { return image.draw(in: bounds) }
        let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height))
    }
}

extension NSView {
    /// Shows or hides this view in `parent`, which holds it only while it shows: AppKit draws the text
    /// and symbols of even a hidden control again at every step of a zoom.
    func show(_ shown: Bool, in parent: NSView, below sibling: NSView? = nil) {
        isHidden = !shown
        if !shown {
            removeFromSuperview()
        } else if superview !== parent {
            parent.addSubview(self, positioned: sibling == nil ? .above : .below, relativeTo: sibling)
        }
    }
}
