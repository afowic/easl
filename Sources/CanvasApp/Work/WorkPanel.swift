import AppKit
import AVFoundation
import CanvasCore

/// Docked, resizable Work & Running Jobs side panel driven strictly by `WorkPanelState`.
/// Uses an opaque `NSColor.windowBackgroundColor` surface and explicit full-width constraints
/// so cards never shrink, right-align, drift apart, or bleed canvas dots through.
@MainActor
final class WorkPanel: NSView {
    // Effect callbacks
    var onClose: (() -> Void)?
    var onStartFeeds: ((_ generation: UInt64) -> Void)?
    var onStopFeeds: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onReturnFocusToCanvas: (() -> Void)?
    var onLayoutChange: ((_ side: WorkPanelState.Side, _ width: CGFloat) -> Void)?
    var onJumpToTile: ((_ boardKey: String, _ objectID: ObjectID) -> Void)?
    var onOpenURL: ((_ url: String) -> Void)?
    var onCopyText: ((_ text: String) -> Void)?
    var onAnswerQuestion: ((_ boardKey: String, _ objectID: ObjectID, _ option: String?, _ note: String?) -> Void)?
    var onDismissQuestion: ((_ boardKey: String, _ objectID: ObjectID) -> Void)?
    var onSendReply: ((_ boardKey: String, _ terminalID: ObjectID, _ text: String) -> Void)?
    var onRunAction: ((_ feed: [String], _ command: [String]) async -> Result<Void, WorkFeedError>)?
    var onLoadRemoteImage: ((_ path: String) async -> NSImage?)?
    var onOpenLocalFile: ((_ path: String) -> Void)?

    // Persistence keys
    private static let defaultsSideKey = "workPanel.side"
    private static let defaultsWidthKey = "workPanel.width"
    private static let defaultsFoldedKey = "workPanel.foldedSections"
    private static let defaultsOpenKey = "workPanel.open"

    private(set) var state: WorkPanelState

    var side: WorkPanelState.Side { state.side }
    var panelWidth: CGFloat { CGFloat(state.width) }
    var isOpen: Bool { state.isOpen }

    // Thumbnail LRU cache (max 64)
    private var thumbCache: [String: NSImage] = [:]
    private var thumbOrder: [String] = []
    private var thumbLoading: Set<String> = []

    // Views
    private let header = NSView()
    private let headerDivider = NSView()
    private let titleLabel = NSTextField(labelWithString: "Work")
    private let hintBadgeBox = NSView()
    private let hintBadge = NSTextField(labelWithString: "H")
    private let flipButton = NSButton()
    private let refreshButton = NSButton()
    private let closeButton = NSButton()
    private let borderLine = NSView()
    private let resizeHandle = ResizeEdgeView()
    private let scroll = NSScrollView()
    private let docView = FlippedDocumentView()
    private let contentStack = NSStackView()
    private var edgeConstraints: [NSLayoutConstraint] = []

    // Tracked for deterministic layout assertions in tests
    private var sectionCards: [String: NSView] = [:]
    private var rowViews: [String: NSView] = [:]

    init(frame frameRect: NSRect = .zero, persistPreferences: Bool = true) {
        self.persistPreferences = persistPreferences
        if persistPreferences {
            let defaults = UserDefaults.standard
            let savedSide = defaults.string(forKey: Self.defaultsSideKey).flatMap(WorkPanelState.Side.init(rawValue:)) ?? .right
            let savedWidth = defaults.double(forKey: Self.defaultsWidthKey)
            let width = savedWidth >= WorkPanelState.minWidth ? savedWidth : WorkPanelState.defaultWidth
            let folded = Set(defaults.stringArray(forKey: Self.defaultsFoldedKey) ?? [])
            self.state = WorkPanelState(isOpen: false, side: savedSide, width: width, foldedSections: folded)
        } else {
            self.state = WorkPanelState(isOpen: false, side: .right, width: WorkPanelState.defaultWidth, foldedSections: [])
        }
        super.init(frame: frameRect)
        wantsLayer = true
        buildUI()
        applyColors()
    }

    private let persistPreferences: Bool

    required init?(coder: NSCoder) { fatalError("unused") }

    override var acceptsFirstResponder: Bool { true }

    static func savedOpenPreference() -> Bool {
        UserDefaults.standard.bool(forKey: defaultsOpenKey)
    }

    // MARK: - Event Dispatch

    @discardableResult
    func dispatch(_ event: WorkPanelEvent, now: Date = Date()) -> [WorkPanelEffect] {
        let prevSide = state.side
        let prevWidth = state.width
        let effects = state.handle(event, now: now)
        if state.side != prevSide || state.width != prevWidth {
            placeSideEdgeConstraints()
            onLayoutChange?(state.side, CGFloat(state.width))
        }
        rebuild()
        for effect in effects {
            execute(effect)
        }
        return effects
    }

    private func execute(_ effect: WorkPanelEffect) {
        switch effect {
        case .startFeedRunner(let generation):
            onStartFeeds?(generation)
        case .stopFeedRunner:
            onStopFeeds?()
        case .refreshFeeds:
            onRefresh?()
        case .returnFocusToCanvas:
            onReturnFocusToCanvas?()
            onClose?()
        case .focusPanelView:
            window?.makeFirstResponder(self)
        case .jumpToTile(let boardKey, let objectID):
            onJumpToTile?(boardKey, objectID)
        case .openURL(let url):
            if let u = URL(string: url) {
                if let onOpenURL { onOpenURL(url) } else { NSWorkspace.shared.open(u) }
            }
        case .copyText(let text):
            if let onCopyText {
                onCopyText(text)
            } else {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        case .answerQuestion(let boardKey, let objectID, let option, let note):
            onAnswerQuestion?(boardKey, objectID, option, note)
        case .dismissQuestion(let boardKey, let objectID):
            onDismissQuestion?(boardKey, objectID)
        case .sendReply(let boardKey, let terminalID, let text):
            onSendReply?(boardKey, terminalID, text)
        case .runAction(let ticket, let rowKey, let feed, let command):
            Task { [weak self] in
                guard let self else { return }
                let res = await self.onRunAction?(feed, command) ?? .failure(WorkFeedError("Work runner unavailable"))
                self.dispatch(.actionCompleted(ticket: ticket, rowKey: rowKey, result: res))
            }
        case .persistPreferences(let open, let side, let width, let foldedSections):
            guard persistPreferences else { return }
            let d = UserDefaults.standard
            d.set(open, forKey: Self.defaultsOpenKey)
            d.set(side.rawValue, forKey: Self.defaultsSideKey)
            d.set(width, forKey: Self.defaultsWidthKey)
            d.set(foldedSections, forKey: Self.defaultsFoldedKey)
        }
    }

    // MARK: - Public API

    func setOpen(_ open: Bool) {
        dispatch(open ? .open : .close)
    }

    func updateBoards(_ boards: [WorkBoardInput]) {
        dispatch(.boardsUpdated(boards))
    }

    func receiveFeed(generation: UInt64, snapshot: WorkFeedSnapshot) {
        dispatch(.feedUpdated(generation: generation, snapshot: snapshot))
    }

    func badgeSummary() -> (count: Int, tone: NSColor?) {
        let summary = state.badgeSummary()
        let tone: NSColor? = switch summary.highestState {
        case .needsYou: .systemOrange
        case .failed: .systemRed
        case .working: .systemBlue
        case .done, .ready: .systemGreen
        case .waiting, .idle, .none: nil
        }
        return (summary.count, tone)
    }

    // MARK: - Inspection Helpers (Tests)

    func sectionCardFrames() -> [(id: String, frame: NSRect)] {
        sectionCards.compactMap { id, view in
            guard view.superview != nil else { return nil }
            let rect = view.convert(view.bounds, to: scroll.contentView)
            return (id, rect)
        }.sorted { $0.frame.minY < $1.frame.minY }
    }

    func rowFrames() -> [(key: String, sectionID: String, frame: NSRect)] {
        var out: [(key: String, sectionID: String, frame: NSRect)] = []
        for line in state.lines {
            if case .row(let row) = line, let view = rowViews[row.key], view.superview != nil {
                let rect = view.convert(view.bounds, to: scroll.contentView)
                out.append((row.key, row.sectionID, rect))
            }
        }
        return out
    }

    func headerBadgeFrames() -> (title: NSRect, box: NSRect, label: NSRect) {
        (
            titleLabel.convert(titleLabel.bounds, to: header),
            hintBadgeBox.convert(hintBadgeBox.bounds, to: header),
            hintBadge.convert(hintBadge.bounds, to: header)
        )
    }

    func isOpaqueSurface() -> Bool {
        guard let bg = layer?.backgroundColor else { return false }
        return bg.alpha >= 0.99 && scroll.drawsBackground && scroll.backgroundColor.alphaComponent >= 0.99
    }

    // MARK: - Keyboard Navigation

    override func keyDown(with event: NSEvent) {
        if let editor = window?.firstResponder as? NSText, editor.isDescendant(of: self) {
            super.keyDown(with: event)
            return
        }
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty else {
            super.keyDown(with: event)
            return
        }
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 125: dispatch(.moveHighlight(delta: 1))   // ↓
        case 126: dispatch(.moveHighlight(delta: -1))  // ↑
        case 123: dispatch(.fold(true))                // ←
        case 124: dispatch(.fold(false))               // →
        case 36, 76: dispatch(.activate)               // Return / Enter
        case 48: dispatch(.stepButton(backward: shift)) // Tab / ⇧Tab
        case 53: dispatch(.escape)                     // Esc
        default:
            guard let chars = event.charactersIgnoringModifiers?.lowercased(), !chars.isEmpty else {
                super.keyDown(with: event)
                return
            }
            if case .answering = state.focus, let ch = chars.first, let num = Int(String(ch)), (1...9).contains(num) {
                dispatch(.pickOption(num))
                return
            }
            switch chars {
            case "j": dispatch(.moveHighlight(delta: 1))
            case "k": dispatch(.moveHighlight(delta: -1))
            case "a": dispatch(.startAnswer)
            case "h": dispatch(.toggle)
            default: super.keyDown(with: event)
            }
        }
    }

    override func becomeFirstResponder() -> Bool {
        dispatch(.focusPanel)
        return true
    }

    override func resignFirstResponder() -> Bool {
        if case .panel = state.focus {
            dispatch(.blurPanel)
        }
        return true
    }

    // MARK: - UI Setup

    private func buildUI() {
        header.translatesAutoresizingMaskIntoConstraints = false
        header.wantsLayer = true
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        hintBadgeBox.wantsLayer = true
        hintBadgeBox.layer?.cornerRadius = 4.5
        hintBadgeBox.layer?.borderWidth = 1
        hintBadgeBox.translatesAutoresizingMaskIntoConstraints = false

        hintBadge.font = .monospacedSystemFont(ofSize: 10, weight: .semibold)
        hintBadge.textColor = .secondaryLabelColor
        hintBadge.alignment = .center
        hintBadge.translatesAutoresizingMaskIntoConstraints = false
        hintBadgeBox.addSubview(hintBadge)

        configureIconButton(flipButton, symbol: "arrow.left.arrow.right", tooltip: "Move panel left/right", action: #selector(flipSideClicked))
        configureIconButton(refreshButton, symbol: "arrow.clockwise", tooltip: "Refresh feeds", action: #selector(refreshClicked))
        configureIconButton(closeButton, symbol: "xmark", tooltip: "Close Work panel (H)", action: #selector(closeClicked))

        headerDivider.wantsLayer = true
        headerDivider.translatesAutoresizingMaskIntoConstraints = false

        header.addSubview(titleLabel)
        header.addSubview(hintBadgeBox)
        header.addSubview(flipButton)
        header.addSubview(refreshButton)
        header.addSubview(closeButton)
        header.addSubview(headerDivider)

        borderLine.wantsLayer = true
        borderLine.translatesAutoresizingMaskIntoConstraints = false

        resizeHandle.translatesAutoresizingMaskIntoConstraints = false
        resizeHandle.onDragDelta = { [weak self] dx in
            guard let self else { return }
            let delta = self.state.side == .right ? -dx : dx
            self.dispatch(.setWidth(self.state.width + Double(delta)))
        }
        resizeHandle.onDoubleClick = { [weak self] in
            self?.dispatch(.setWidth(WorkPanelState.defaultWidth))
        }

        scroll.drawsBackground = true
        scroll.backgroundColor = .windowBackgroundColor
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.translatesAutoresizingMaskIntoConstraints = false

        docView.wantsLayer = true
        docView.translatesAutoresizingMaskIntoConstraints = false
        contentStack.orientation = .vertical
        contentStack.alignment = .width
        contentStack.distribution = .fill
        contentStack.spacing = 8
        contentStack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 12, right: 8)
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.setHuggingPriority(.required, for: .vertical)
        docView.addSubview(contentStack)
        scroll.documentView = docView

        addSubview(header)
        addSubview(scroll)
        addSubview(borderLine)
        addSubview(resizeHandle)

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.topAnchor.constraint(equalTo: topAnchor),
            header.heightAnchor.constraint(equalToConstant: 36),

            titleLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 12),
            titleLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            hintBadgeBox.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 8),
            hintBadgeBox.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            hintBadgeBox.widthAnchor.constraint(greaterThanOrEqualToConstant: 20),
            hintBadgeBox.heightAnchor.constraint(equalToConstant: 18),
            hintBadge.centerXAnchor.constraint(equalTo: hintBadgeBox.centerXAnchor),
            hintBadge.centerYAnchor.constraint(equalTo: hintBadgeBox.centerYAnchor),

            closeButton.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -8),
            closeButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            refreshButton.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -2),
            refreshButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            flipButton.trailingAnchor.constraint(equalTo: refreshButton.leadingAnchor, constant: -2),
            flipButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            headerDivider.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            headerDivider.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            headerDivider.heightAnchor.constraint(equalToConstant: 1),

            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),

            docView.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            docView.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            docView.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),

            contentStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            contentStack.topAnchor.constraint(equalTo: docView.topAnchor),
            contentStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor),

            borderLine.topAnchor.constraint(equalTo: topAnchor),
            borderLine.bottomAnchor.constraint(equalTo: bottomAnchor),
            borderLine.widthAnchor.constraint(equalToConstant: 1),

            resizeHandle.topAnchor.constraint(equalTo: topAnchor),
            resizeHandle.bottomAnchor.constraint(equalTo: bottomAnchor),
            resizeHandle.widthAnchor.constraint(equalToConstant: 6),
        ])
        placeSideEdgeConstraints()
    }

    private func placeSideEdgeConstraints() {
        NSLayoutConstraint.deactivate(edgeConstraints)
        if state.side == .right {
            edgeConstraints = [
                borderLine.leadingAnchor.constraint(equalTo: leadingAnchor),
                resizeHandle.leadingAnchor.constraint(equalTo: leadingAnchor),
            ]
        } else {
            edgeConstraints = [
                borderLine.trailingAnchor.constraint(equalTo: trailingAnchor),
                resizeHandle.trailingAnchor.constraint(equalTo: trailingAnchor),
            ]
        }
        NSLayoutConstraint.activate(edgeConstraints)
    }

    private func configureIconButton(_ button: NSButton, symbol: String, tooltip: String, action: Selector) {
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.refusesFirstResponder = true
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = tooltip
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        button.heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
        rebuild()
    }

    private func applyColors() {
        scroll.backgroundColor = .windowBackgroundColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            header.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            docView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            borderLine.layer?.backgroundColor = NSColor.separatorColor.cgColor
            headerDivider.layer?.backgroundColor = NSColor.separatorColor.cgColor
            hintBadgeBox.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
            hintBadgeBox.layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    @objc private func flipSideClicked() {
        dispatch(.setSide(state.side == .right ? .left : .right))
    }

    @objc private func refreshClicked() { dispatch(.refreshRequested) }
    @objc private func closeClicked() { dispatch(.close) }

    // MARK: - Rebuild from WorkPanelState.lines

    private func rebuild() {
        for view in contentStack.arrangedSubviews {
            contentStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        sectionCards.removeAll()
        rowViews.removeAll()

        let hasCustomFeeds = state.feedSnapshot.results.contains { !$0.feed.isBuiltInPulls }

        var idx = 0
        while idx < state.lines.count {
            let line = state.lines[idx]
            switch line {
            case .problem(let text):
                let banner = makeNoticeBanner(text: text, tone: .systemOrange)
                contentStack.addArrangedSubview(banner)
                banner.widthAnchor.constraint(equalTo: contentStack.widthAnchor, constant: -16).isActive = true
                idx += 1

            case .head(let head):
                var rows: [WorkDisplayRow] = []
                idx += 1
                while idx < state.lines.count, case .row(let row) = state.lines[idx] {
                    rows.append(row)
                    idx += 1
                }
                let card = makeSectionCard(head: head, rows: rows, hasCustomFeeds: hasCustomFeeds)
                sectionCards[head.id] = card
                contentStack.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: contentStack.widthAnchor, constant: -16).isActive = true

            case .row:
                idx += 1
            }
        }
        contentStack.needsLayout = true
        docView.needsLayout = true
    }

    private func makeSectionCard(head: WorkSectionHeader, rows: [WorkDisplayRow], hasCustomFeeds: Bool) -> NSView {
        let card = NSView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.wantsLayer = true
        card.layer?.cornerRadius = 9
        card.layer?.borderWidth = (head.folded && state.highlightedKey == "head:\(head.id)") ? 1.5 : 1
        card.layer?.masksToBounds = true
        effectiveAppearance.performAsCurrentDrawingAppearance {
            card.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            card.layer?.borderColor = (head.folded && state.highlightedKey == "head:\(head.id)")
                ? NSColor.controlAccentColor.cgColor
                : NSColor.separatorColor.cgColor
        }

        let headerView = SectionHeaderButton(
            title: head.title,
            count: head.count,
            folded: head.folded,
            hasError: head.error != nil,
            highlighted: head.folded && state.highlightedKey == "head:\(head.id)"
        ) { [weak self] in
            self?.dispatch(.toggleSectionFold(head.id))
        }
        headerView.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .width
        stack.distribution = .fill
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        func appendFullWidth(_ view: NSView) {
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        appendFullWidth(headerView)

        if !head.folded {
            if let error = head.error, !error.isEmpty {
                appendFullWidth(makeDivider())
                appendFullWidth(makeNoticeBanner(text: error, tone: .systemOrange))
            }
            appendFullWidth(makeDivider())
            if rows.isEmpty {
                let emptyText: String
                switch head.id {
                case "needs_you": emptyText = "Nothing waiting on you."
                case "agents": emptyText = "No active agents."
                case "pull_requests", "sec:pull_requests":
                    emptyText = hasCustomFeeds
                        ? "No open pull requests."
                        : "No open pull requests. Add ~/.config/easl/work.json for custom jobs."
                default: emptyText = head.error ?? "No items."
                }
                appendFullWidth(makeEmptyLabel(emptyText))
            } else {
                for (rIdx, row) in rows.enumerated() {
                    if rIdx > 0 {
                        appendFullWidth(makeDivider())
                    }
                    let rv = makeRowView(row)
                    rowViews[row.key] = rv
                    appendFullWidth(rv)
                }
            }
        }

        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])
        return card
    }

    private func makeRowView(_ row: WorkDisplayRow) -> NSView {
        let isHighlighted = state.highlightedKey == row.key
        let focusedBtnIdx: Int? = (state.highlightedKey == row.key) ? state.focusedButtonIndex : nil
        let depth: Int
        if case .feedItem(_, _, let d, _) = row.kind { depth = d } else { depth = 0 }

        let leftInset = CGFloat(10 + depth * 12)
        let rightInset: CGFloat = 10
        let vStack = NSStackView()
        vStack.orientation = .vertical
        vStack.alignment = .leading
        vStack.distribution = .fill
        vStack.spacing = 4
        vStack.edgeInsets = NSEdgeInsets(top: 7, left: leftInset, bottom: 7, right: rightInset)
        vStack.translatesAutoresizingMaskIntoConstraints = false

        func addRowLine(_ view: NSView) {
            vStack.addArrangedSubview(view)
            view.leadingAnchor.constraint(equalTo: vStack.leadingAnchor, constant: leftInset).isActive = true
            view.trailingAnchor.constraint(equalTo: vStack.trailingAnchor, constant: -rightInset).isActive = true
        }

        let dotColor = color(for: row)
        addRowLine(makeRowTop(dotColor: dotColor, title: row.title, rightText: row.rightText))

        if let subtitle = row.subtitle, !subtitle.isEmpty {
            addRowLine(makeSubLabel(subtitle))
        }

        if let progress = row.progress, progress.total > 0 {
            let ratio = min(1, max(0, CGFloat(progress.done) / CGFloat(progress.total)))
            let barRow = NSStackView()
            barRow.orientation = .horizontal
            barRow.alignment = .centerY
            barRow.spacing = 6
            barRow.translatesAutoresizingMaskIntoConstraints = false
            let bar = ProgressBarView(fraction: ratio, color: dotColor)
            bar.translatesAutoresizingMaskIntoConstraints = false
            bar.setContentHuggingPriority(.defaultLow, for: .horizontal)
            bar.heightAnchor.constraint(equalToConstant: 4).isActive = true
            let lbl = NSTextField(labelWithString: "\(progress.done)/\(progress.total)")
            lbl.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
            lbl.textColor = .secondaryLabelColor
            lbl.setContentHuggingPriority(.required, for: .horizontal)
            barRow.addArrangedSubview(bar)
            barRow.addArrangedSubview(lbl)
            addRowLine(barRow)
        }

        if let mediaPath = row.mediaPath {
            let targetHeight: CGFloat = row.isExpanded ? 160 : 45
            let targetWidth: CGFloat = row.isExpanded ? 260 : 72
            let thumbView = MediaThumbView(path: mediaPath, isVideo: row.mediaIsVideo, width: targetWidth, height: targetHeight)
            if let cached = thumbCache[mediaPath] {
                thumbView.image = cached
            } else {
                loadThumbnail(path: mediaPath, isVideo: row.mediaIsVideo)
            }
            thumbView.onClick = { [weak self] in
                self?.onOpenLocalFile?(mediaPath)
            }
            let thumbWrap = NSStackView(views: [thumbView, flexibleSpacer()])
            thumbWrap.orientation = .horizontal
            thumbWrap.translatesAutoresizingMaskIntoConstraints = false
            addRowLine(thumbWrap)
        }

        if row.isExpanded && !row.steps.isEmpty {
            let stepsStack = NSStackView()
            stepsStack.orientation = .vertical
            stepsStack.alignment = .leading
            stepsStack.spacing = 2
            stepsStack.translatesAutoresizingMaskIntoConstraints = false
            for step in row.steps.prefix(40) {
                let lbl = NSTextField(wrappingLabelWithString: "• " + step)
                lbl.alignment = .left
                lbl.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
                lbl.textColor = .secondaryLabelColor
                lbl.translatesAutoresizingMaskIntoConstraints = false
                stepsStack.addArrangedSubview(lbl)
                lbl.leadingAnchor.constraint(equalTo: stepsStack.leadingAnchor).isActive = true
                lbl.trailingAnchor.constraint(equalTo: stepsStack.trailingAnchor).isActive = true
            }
            addRowLine(stepsStack)
        }

        // Inline Ask answering controls
        if case .needsYou(let needs) = row.kind, needs.isQuestion, row.isExpanded {
            let selectedOpt: String?
            let noteText: String
            if case .answering(let key, let opt, let note) = state.focus, key == row.key {
                selectedOpt = opt
                noteText = note
            } else {
                selectedOpt = needs.recommendedOption
                noteText = ""
            }
            for (idx, opt) in needs.options.prefix(9).enumerated() {
                let btn = ActionButton(title: "\(idx + 1). \(opt.label)", prominent: selectedOpt == opt.id, focused: false) { [weak self] in
                    guard let self else { return }
                    if case .answering(let k, _, _) = self.state.focus, k == row.key {
                        self.dispatch(.pickOption(idx + 1))
                    } else {
                        self.dispatch(.clickRow(row.key))
                        self.dispatch(.pickOption(idx + 1))
                    }
                }
                addRowLine(btn)
            }
            let noteField = InlineInputField(placeholder: "Optional note…", initialValue: noteText)
            noteField.onChange = { [weak self] text in self?.dispatchQuiet(.updateAnswerNote(text)) }
            noteField.onSubmit = { [weak self] text in
                self?.dispatchQuiet(.updateAnswerNote(text))
                self?.dispatch(.submitAnswer)
            }
            addRowLine(noteField)
        }

        // Inline blocked terminal quick-reply
        if case .needsYou(let needs) = row.kind, needs.isBlockedTerminal, row.isExpanded {
            let replyText: String
            if case .replying(let key, let text) = state.focus, key == row.key {
                replyText = text
            } else {
                replyText = ""
            }
            let replyField = InlineInputField(placeholder: "Reply inline & press Return…", initialValue: replyText)
            replyField.onChange = { [weak self] text in self?.dispatchQuiet(.updateReplyText(text)) }
            replyField.onSubmit = { [weak self] text in
                self?.dispatchQuiet(.updateReplyText(text))
                self?.dispatch(.submitReply)
            }
            addRowLine(replyField)
        }

        if !row.buttons.isEmpty {
            let btnRow = NSStackView()
            btnRow.orientation = .horizontal
            btnRow.alignment = .centerY
            btnRow.spacing = 5
            btnRow.translatesAutoresizingMaskIntoConstraints = false
            for (bIdx, button) in row.buttons.enumerated() {
                let prominent: Bool
                let enabled: Bool
                switch button {
                case .answer: prominent = true; enabled = true
                case .action(_, _, _, _, let busy): prominent = false; enabled = !busy
                default: prominent = false; enabled = true
                }
                let btn = ActionButton(title: button.label, prominent: prominent, focused: focusedBtnIdx == bIdx) { [weak self] in
                    guard let self else { return }
                    switch button {
                    case .action(_, _, let feed, let command, _):
                        self.dispatch(.triggerAction(rowKey: row.key, feed: feed, command: command))
                    case .copy(let text):
                        self.execute(.copyText(text))
                    case .openURL(let url):
                        self.execute(.openURL(url))
                    case .jumpTile(let boardKey, let objectID, _):
                        self.execute(.jumpToTile(boardKey: boardKey, objectID: objectID))
                    case .answer:
                        self.dispatch(.submitAnswer)
                    case .dismiss:
                        self.dispatch(.dismissAsk)
                    }
                }
                btn.isEnabled = enabled
                btnRow.addArrangedSubview(btn)
            }
            btnRow.addArrangedSubview(flexibleSpacer())
            addRowLine(btnRow)
        }

        if let err = row.errorText {
            let errLbl = NSTextField(wrappingLabelWithString: err)
            errLbl.alignment = .left
            errLbl.font = .systemFont(ofSize: 10)
            errLbl.textColor = .systemRed
            errLbl.translatesAutoresizingMaskIntoConstraints = false
            addRowLine(errLbl)
        }

        let clickable = ClickableRowView(content: vStack, highlighted: isHighlighted) { [weak self] in
            self?.window?.makeFirstResponder(self)
            self?.dispatch(.clickRow(row.key))
        }
        clickable.translatesAutoresizingMaskIntoConstraints = false
        return clickable
    }

    private func dispatchQuiet(_ event: WorkPanelEvent) {
        _ = state.handle(event)
    }

    private func color(for row: WorkDisplayRow) -> NSColor {
        if case .needsYou(let needs) = row.kind {
            return switch needs.reason {
            case .blocked: .systemOrange
            case .question: .systemPurple
            case .marked: .systemPink
            case .done: .systemGreen
            }
        }
        return switch row.state {
        case .needsYou: .systemOrange
        case .failed: .systemRed
        case .working: .systemBlue
        case .waiting: .secondaryLabelColor
        case .ready, .done: .systemGreen
        case .idle: .tertiaryLabelColor
        }
    }

    // MARK: - Thumbnail Loader

    private func loadThumbnail(path: String, isVideo: Bool) {
        guard !thumbLoading.contains(path) else { return }
        thumbLoading.insert(path)
        Task { [weak self] in
            guard let self else { return }
            let image: NSImage?
            if let remoteLoader = self.onLoadRemoteImage, !isVideo {
                image = await remoteLoader(path)
            } else if FileManager.default.fileExists(atPath: path) {
                if isVideo {
                    image = await Self.videoThumbnail(path: path)
                } else {
                    image = await Task.detached(priority: .utility) {
                        NSImage(contentsOfFile: path)
                    }.value
                }
            } else {
                image = nil
            }
            self.thumbLoading.remove(path)
            guard let image else { return }
            self.cacheThumbnail(image, forKey: path)
            self.rebuild()
        }
    }

    private func cacheThumbnail(_ image: NSImage, forKey key: String) {
        thumbCache[key] = image
        thumbOrder.removeAll { $0 == key }
        thumbOrder.append(key)
        while thumbOrder.count > 64 {
            let evicted = thumbOrder.removeFirst()
            thumbCache.removeValue(forKey: evicted)
        }
    }

    private static func videoThumbnail(path: String) async -> NSImage? {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 280, height: 180)
        return await withCheckedContinuation { continuation in
            generator.generateCGImageAsynchronously(for: .zero) { cgImage, _, _ in
                if let cgImage {
                    continuation.resume(returning: NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    // MARK: - Helpers

    private func makeRowTop(dotColor: NSColor, title: String, rightText: String?) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false

        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.layer?.backgroundColor = dotColor.cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false

        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = .systemFont(ofSize: 11.5, weight: .semibold)
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLbl.translatesAutoresizingMaskIntoConstraints = false

        row.addSubview(dot)
        row.addSubview(titleLbl)

        var constraints: [NSLayoutConstraint] = [
            dot.widthAnchor.constraint(equalToConstant: 7),
            dot.heightAnchor.constraint(equalToConstant: 7),
            dot.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            dot.centerYAnchor.constraint(equalTo: row.centerYAnchor),

            titleLbl.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 6),
            titleLbl.topAnchor.constraint(equalTo: row.topAnchor),
            titleLbl.bottomAnchor.constraint(equalTo: row.bottomAnchor),
        ]

        if let rightText, !rightText.isEmpty {
            let right = NSTextField(labelWithString: rightText)
            right.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
            right.textColor = .tertiaryLabelColor
            right.setContentHuggingPriority(.required, for: .horizontal)
            right.setContentCompressionResistancePriority(.required, for: .horizontal)
            right.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(right)
            constraints += [
                right.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                right.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                titleLbl.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor, constant: -8),
            ]
        } else {
            constraints.append(titleLbl.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor))
        }
        NSLayoutConstraint.activate(constraints)
        return row
    }

    private func makeSubLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.alignment = .left
        label.font = .systemFont(ofSize: 10.5)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    private func makeEmptyLabel(_ text: String) -> NSView {
        let wrapper = NSView()
        wrapper.translatesAutoresizingMaskIntoConstraints = false
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 10.5)
        label.textColor = .tertiaryLabelColor
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -10),
            label.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: 7),
            label.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -7),
        ])
        return wrapper
    }

    private func makeNoticeBanner(text: String, tone: NSColor) -> NSView {
        let view = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.wantsLayer = true
        view.layer?.cornerRadius = 6
        effectiveAppearance.performAsCurrentDrawingAppearance {
            view.layer?.backgroundColor = tone.withAlphaComponent(0.12).cgColor
        }
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 10.5)
        label.textColor = tone
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),
            label.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -5),
        ])
        return view
    }

    private func makeDivider() -> NSView {
        let div = NSView()
        div.translatesAutoresizingMaskIntoConstraints = false
        div.wantsLayer = true
        effectiveAppearance.performAsCurrentDrawingAppearance {
            div.layer?.backgroundColor = NSColor.separatorColor.cgColor
        }
        div.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return div
    }

    private func flexibleSpacer() -> NSView {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return spacer
    }
}

// MARK: - Helper Subviews

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class ResizeEdgeView: NSView {
    var onDragDelta: ((CGFloat) -> Void)?
    var onDoubleClick: (() -> Void)?
    private var startX: CGFloat = 0

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        startX = event.locationInWindow.x
    }

    override func mouseDragged(with event: NSEvent) {
        let x = event.locationInWindow.x
        let delta = x - startX
        startX = x
        onDragDelta?(delta)
    }
}

private final class SectionHeaderButton: NSView {
    private let onClick: () -> Void

    init(title: String, count: Int, folded: Bool, hasError: Bool, highlighted: Bool, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        wantsLayer = true
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = highlighted
                ? NSColor.controlAccentColor.withAlphaComponent(0.16).cgColor
                : NSColor.labelColor.withAlphaComponent(0.045).cgColor
        }
        let chev = NSTextField(labelWithString: folded ? "▸" : "▾")
        chev.font = .systemFont(ofSize: 10, weight: .semibold)
        chev.textColor = .tertiaryLabelColor
        chev.setContentHuggingPriority(.required, for: .horizontal)
        chev.translatesAutoresizingMaskIntoConstraints = false

        let name = NSTextField(labelWithString: title)
        name.font = .systemFont(ofSize: 11, weight: .semibold)
        name.textColor = hasError ? .systemOrange : .labelColor
        name.lineBreakMode = .byTruncatingTail
        name.setContentHuggingPriority(.defaultLow, for: .horizontal)
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        name.translatesAutoresizingMaskIntoConstraints = false

        let countLbl = NSTextField(labelWithString: "\(count)")
        countLbl.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        countLbl.textColor = .secondaryLabelColor
        countLbl.setContentHuggingPriority(.required, for: .horizontal)
        countLbl.setContentCompressionResistancePriority(.required, for: .horizontal)
        countLbl.translatesAutoresizingMaskIntoConstraints = false

        addSubview(chev)
        addSubview(name)
        addSubview(countLbl)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 26),
            chev.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            chev.centerYAnchor.constraint(equalTo: centerYAnchor),
            name.leadingAnchor.constraint(equalTo: chev.trailingAnchor, constant: 6),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
            countLbl.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            countLbl.centerYAnchor.constraint(equalTo: centerYAnchor),
            name.trailingAnchor.constraint(lessThanOrEqualTo: countLbl.leadingAnchor, constant: -8),
        ])
    }

    required init?(coder: NSCoder) { fatalError("unused") }
    override func mouseDown(with event: NSEvent) { onClick() }
}

private final class ClickableRowView: NSView {
    private let onClick: () -> Void
    private let highlighted: Bool

    init(content: NSView, highlighted: Bool, onClick: @escaping () -> Void) {
        self.onClick = onClick
        self.highlighted = highlighted
        super.init(frame: .zero)
        wantsLayer = true
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = highlighted
                ? NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
                : NSColor.clear.cgColor
        }
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    override func mouseEntered(with event: NSEvent) {
        guard !highlighted else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
        }
    }

    override func mouseExited(with event: NSEvent) {
        guard !highlighted else { return }
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func mouseDown(with event: NSEvent) { onClick() }
}

private final class ActionButton: NSButton {
    private let onTap: () -> Void

    init(title: String, prominent: Bool, focused: Bool, onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(frame: .zero)
        isBordered = false
        refusesFirstResponder = true
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.borderWidth = focused ? 1.5 : (prominent ? 0 : 1)
        let fg: NSColor = prominent ? .white : .labelColor
        let bg: NSColor = prominent ? .controlAccentColor : NSColor.labelColor.withAlphaComponent(0.06)
        let pStyle = NSMutableParagraphStyle()
        pStyle.alignment = .center
        attributedTitle = NSAttributedString(string: "  \(title)  ", attributes: [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: fg,
            .paragraphStyle: pStyle,
        ])
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = bg.cgColor
            layer?.borderColor = focused ? NSColor.controlAccentColor.cgColor : NSColor.separatorColor.cgColor
        }
        target = self
        action = #selector(clicked)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 20).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("unused") }
    @objc private func clicked() { onTap() }
}

private final class InlineInputField: NSTextField, NSTextFieldDelegate {
    var onChange: ((String) -> Void)?
    var onSubmit: ((String) -> Void)?

    init(placeholder: String, initialValue: String) {
        super.init(frame: .zero)
        placeholderString = placeholder
        stringValue = initialValue
        font = .systemFont(ofSize: 11)
        isBezeled = true
        bezelStyle = .roundedBezel
        translatesAutoresizingMaskIntoConstraints = false
        delegate = self
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    func controlTextDidChange(_ obj: Notification) {
        onChange?(stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            onSubmit?(stringValue)
            return true
        }
        return false
    }
}

private final class ProgressBarView: NSView {
    private let fraction: CGFloat
    private let barColor: NSColor

    init(fraction: CGFloat, color: NSColor) {
        self.fraction = fraction
        self.barColor = color
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    override func draw(_ dirtyRect: NSRect) {
        let track = NSBezierPath(roundedRect: bounds, xRadius: 2, yRadius: 2)
        NSColor.labelColor.withAlphaComponent(0.12).setFill()
        track.fill()
        let fillW = bounds.width * fraction
        if fillW > 0 {
            let fill = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: fillW, height: bounds.height), xRadius: 2, yRadius: 2)
            barColor.setFill()
            fill.fill()
        }
    }
}

private final class MediaThumbView: NSImageView {
    var onClick: (() -> Void)?

    init(path: String, isVideo: Bool, width: CGFloat, height: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        }
        imageScaling = .scaleProportionallyUpOrDown
        toolTip = (path as NSString).lastPathComponent + (isVideo ? " (video)" : "")
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: width).isActive = true
        heightAnchor.constraint(equalToConstant: height).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("unused") }
    override func mouseDown(with event: NSEvent) { onClick?() }
}
