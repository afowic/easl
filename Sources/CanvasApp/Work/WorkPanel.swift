import AppKit
import AVFoundation
import CanvasCore

/// Docked, resizable Work & Running Jobs side panel (Tim's `work_panel.rs` + `work_feed.rs` v1 protocol).
/// Single opaque/translucent surface layer (no nested `NSVisualEffectView` backdrop passes).
@MainActor
final class WorkPanel: NSView {
    enum Side: String {
        case right
        case left
    }

    struct BoardSnapshot {
        let boardKey: String
        let boardTitle: String
        let isCurrent: Bool
        let needsYou: [NeedsRow]
        let agents: [AgentRow]
    }

    struct NeedsRow {
        let key: String
        let boardKey: String
        let boardTitle: String
        let isCurrentBoard: Bool
        let objectID: ObjectID
        let title: String
        let message: String
        let reason: NeedsYouItem.Reason
        let options: [QuestionSpec.Option]
        let askConfidence: Bool
        let isQuestion: Bool
        let isBlockedTerminal: Bool
    }

    struct AgentRow {
        let key: String
        let boardKey: String
        let boardTitle: String
        let isCurrentBoard: Bool
        let objectID: ObjectID
        let title: String
        let state: LifecycleState
        let detail: String
        let since: Date?
    }

    // Callbacks
    var onClose: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onLayoutChange: ((_ side: Side, _ width: CGFloat) -> Void)?
    var onJumpToTile: ((_ boardKey: String, _ objectID: ObjectID) -> Void)?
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
    private static let defaultWidth: CGFloat = 320
    static let minWidth: CGFloat = 280
    static let maxWidth: CGFloat = 640

    private(set) var side: Side
    private(set) var panelWidth: CGFloat
    private var foldedSections: Set<String>
    private var expandedRows: Set<String> = []
    private var pickedAskOptions: [String: String] = [:]
    private var askNoteDrafts: [String: String] = [:]
    private var pendingActions: Set<String> = []
    private var actionErrors: [String: String] = [:]

    private var boardSnapshots: [BoardSnapshot] = []
    private var feedSnapshot = WorkFeedSnapshot()

    // Thumbnail LRU cache (max 64)
    private var thumbCache: [String: NSImage] = [:]
    private var thumbOrder: [String] = []
    private var thumbLoading: Set<String> = []

    // Views
    private let header = NSView()
    private let headerDivider = NSView()
    private let titleLabel = NSTextField(labelWithString: "Work")
    private let hintBadge = NSTextField(labelWithString: "H")
    private let flipButton = NSButton()
    private let refreshButton = NSButton()
    private let closeButton = NSButton()
    private let borderLine = NSView()
    private let resizeHandle = ResizeEdgeView()
    private let scroll = NSScrollView()
    private let contentStack = NSStackView()

    override init(frame frameRect: NSRect) {
        let defaults = UserDefaults.standard
        side = defaults.string(forKey: Self.defaultsSideKey).flatMap(Side.init(rawValue:)) ?? .right
        let savedWidth = CGFloat(defaults.double(forKey: Self.defaultsWidthKey))
        panelWidth = savedWidth >= Self.minWidth ? min(savedWidth, Self.maxWidth) : Self.defaultWidth
        foldedSections = Set(defaults.stringArray(forKey: Self.defaultsFoldedKey) ?? [])
        super.init(frame: frameRect)
        wantsLayer = true
        buildUI()
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    private func buildUI() {
        header.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        hintBadge.font = .monospacedSystemFont(ofSize: 10, weight: .semibold)
        hintBadge.textColor = .secondaryLabelColor
        hintBadge.alignment = .center
        hintBadge.wantsLayer = true
        hintBadge.layer?.cornerRadius = 4
        hintBadge.translatesAutoresizingMaskIntoConstraints = false

        configureIconButton(flipButton, symbol: "arrow.left.arrow.right", tooltip: "Move panel left/right", action: #selector(flipSideClicked))
        configureIconButton(refreshButton, symbol: "arrow.clockwise", tooltip: "Refresh feeds", action: #selector(refreshClicked))
        configureIconButton(closeButton, symbol: "xmark", tooltip: "Close Work panel (H)", action: #selector(closeClicked))

        headerDivider.wantsLayer = true
        headerDivider.translatesAutoresizingMaskIntoConstraints = false

        header.addSubview(titleLabel)
        header.addSubview(hintBadge)
        header.addSubview(flipButton)
        header.addSubview(refreshButton)
        header.addSubview(closeButton)
        header.addSubview(headerDivider)

        borderLine.wantsLayer = true
        borderLine.translatesAutoresizingMaskIntoConstraints = false

        resizeHandle.translatesAutoresizingMaskIntoConstraints = false
        resizeHandle.onDragDelta = { [weak self] dx in
            guard let self else { return }
            let delta = self.side == .right ? -dx : dx
            self.setWidth(self.panelWidth + delta)
        }
        resizeHandle.onDoubleClick = { [weak self] in
            self?.setWidth(Self.defaultWidth)
        }

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let docView = FlippedStackContainer()
        docView.translatesAutoresizingMaskIntoConstraints = false
        contentStack.orientation = .vertical
        contentStack.alignment = .width
        contentStack.spacing = 8
        contentStack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 16, right: 8)
        contentStack.translatesAutoresizingMaskIntoConstraints = false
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
            hintBadge.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6),
            hintBadge.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            hintBadge.widthAnchor.constraint(equalToConstant: 18),
            hintBadge.heightAnchor.constraint(equalToConstant: 16),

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

            contentStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            contentStack.topAnchor.constraint(equalTo: docView.topAnchor),
            contentStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor),
            docView.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),

            borderLine.topAnchor.constraint(equalTo: topAnchor),
            borderLine.bottomAnchor.constraint(equalTo: bottomAnchor),
            borderLine.widthAnchor.constraint(equalToConstant: 1),

            resizeHandle.topAnchor.constraint(equalTo: topAnchor),
            resizeHandle.bottomAnchor.constraint(equalTo: bottomAnchor),
            resizeHandle.widthAnchor.constraint(equalToConstant: 6),
        ])
        placeSideEdgeConstraints()
    }

    private var edgeConstraints: [NSLayoutConstraint] = []

    private func placeSideEdgeConstraints() {
        NSLayoutConstraint.deactivate(edgeConstraints)
        if side == .right {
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
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.96).cgColor
            borderLine.layer?.backgroundColor = NSColor.separatorColor.cgColor
            headerDivider.layer?.backgroundColor = NSColor.separatorColor.cgColor
            hintBadge.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        }
    }

    func setWidth(_ width: CGFloat) {
        let clamped = min(Self.maxWidth, max(Self.minWidth, width))
        guard clamped != panelWidth else { return }
        panelWidth = clamped
        UserDefaults.standard.set(Double(clamped), forKey: Self.defaultsWidthKey)
        onLayoutChange?(side, panelWidth)
    }

    @objc private func flipSideClicked() {
        side = side == .right ? .left : .right
        UserDefaults.standard.set(side.rawValue, forKey: Self.defaultsSideKey)
        placeSideEdgeConstraints()
        onLayoutChange?(side, panelWidth)
    }

    @objc private func refreshClicked() { onRefresh?() }
    @objc private func closeClicked() { onClose?() }

    func update(boards: [BoardSnapshot], feeds: WorkFeedSnapshot? = nil) {
        boardSnapshots = boards
        if let feeds { feedSnapshot = feeds }
        rebuild()
    }

    func badgeSummary() -> (count: Int, tone: NSColor?) {
        let needsCount = boardSnapshots.reduce(0) { $0 + $1.needsYou.count }
        let blocked = boardSnapshots.contains { $0.needsYou.contains { $0.reason == .blocked } }
        let asks = boardSnapshots.contains { $0.needsYou.contains { $0.reason == .question } }
        let marked = boardSnapshots.contains { $0.needsYou.contains { $0.reason == .marked } }
        let jobItems = feedSnapshot.results.flatMap(\.sections).filter { $0.id != "pull_requests" }.flatMap(\.items)
        let activeJobs = jobItems.filter { $0.state == .needsYou || $0.state == .failed || $0.state == .working }.count
        let failedJob = jobItems.contains { $0.state == .failed }
        let workingJob = jobItems.contains { $0.state == .working }
        let total = needsCount + activeJobs
        let tone: NSColor? = blocked ? .systemOrange : failedJob ? .systemRed : asks ? .systemPurple : marked ? .systemPink : workingJob ? .systemBlue : (total > 0 ? .systemGreen : nil)
        return (total, tone)
    }

    // MARK: - Rebuild

    private func rebuild() {
        for view in contentStack.arrangedSubviews {
            contentStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        if let configError = feedSnapshot.configError {
            let banner = makeNoticeBanner(text: configError, tone: .systemOrange)
            contentStack.addArrangedSubview(banner)
        }

        // 1. Needs You across all open boards
        let allNeeds = boardSnapshots.flatMap(\.needsYou)
        contentStack.addArrangedSubview(makeSection(id: "needs_you", title: "Needs You", count: allNeeds.count, error: nil) { body in
            if allNeeds.isEmpty {
                body.addArrangedSubview(self.makeEmptyLabel("Nothing waiting on you."))
            } else {
                for row in allNeeds {
                    body.addArrangedSubview(self.makeNeedsRow(row))
                }
            }
        })

        // 2. Custom work.json sections (Running Jobs, etc.)
        let nonPRResults = feedSnapshot.results.filter { !$0.feed.isBuiltInPulls }
        var hasCustomFeeds = false
        for result in nonPRResults {
            hasCustomFeeds = true
            if result.sections.isEmpty {
                let err = result.error
                let title = (result.feed.run.first ?? "Feed")
                contentStack.addArrangedSubview(makeSection(id: "feed:\(title)", title: title, count: 0, error: err) { body in
                    body.addArrangedSubview(self.makeEmptyLabel(err ?? "Loading…"))
                })
                continue
            }
            for section in result.sections {
                let secErr = section.error ?? result.error
                contentStack.addArrangedSubview(makeSection(id: "sec:\(section.id)", title: section.title, count: section.total, error: secErr) { body in
                    if section.items.isEmpty {
                        body.addArrangedSubview(self.makeEmptyLabel(secErr ?? "No items."))
                    } else {
                        for item in section.items {
                            self.appendWorkItem(item, feed: result.feed.run, depth: 0, into: body)
                        }
                    }
                })
            }
        }

        // 3. Agents across all open boards (waiting longest first, idle last)
        let allAgents = boardSnapshots.flatMap(\.agents).sorted { lhs, rhs in
            let lRank = agentRank(lhs.state), rRank = agentRank(rhs.state)
            if lRank != rRank { return lRank < rRank }
            if let ls = lhs.since, let rs = rhs.since, ls != rs { return ls < rs }
            return lhs.title < rhs.title
        }
        contentStack.addArrangedSubview(makeSection(id: "agents", title: "Agents", count: allAgents.count, error: nil) { body in
            if allAgents.isEmpty {
                body.addArrangedSubview(self.makeEmptyLabel("No active agents."))
            } else {
                for agent in allAgents {
                    body.addArrangedSubview(self.makeAgentRow(agent))
                }
            }
        })

        // 4. Built-in gh Pull Requests fallback (only when work.json has no custom feeds)
        if !hasCustomFeeds, let prResult = feedSnapshot.results.first(where: { $0.feed.isBuiltInPulls }) {
            let section = prResult.sections.first
            let items = section?.items ?? []
            let count = section?.total ?? items.count
            contentStack.addArrangedSubview(makeSection(id: "pull_requests", title: "Pull Requests", count: count, error: prResult.error) { body in
                if items.isEmpty {
                    body.addArrangedSubview(self.makeEmptyLabel(prResult.error ?? "No open pull requests."))
                } else {
                    for item in items {
                        self.appendWorkItem(item, feed: prResult.feed.run, depth: 0, into: body)
                    }
                }
            })
        }
    }

    private func agentRank(_ state: LifecycleState) -> Int {
        switch state {
        case .blocked: 0
        case .working: 1
        case .done: 2
        case .idle, .unknown: 3
        }
    }

    // MARK: - Section & Row Builders

    private func makeSection(id: String, title: String, count: Int, error: String?, populate: (NSStackView) -> Void) -> NSView {
        let folded = foldedSections.contains(id)
        let card = NSView()
        card.wantsLayer = true
        card.layer?.cornerRadius = 9
        card.layer?.borderWidth = 1
        effectiveAppearance.performAsCurrentDrawingAppearance {
            card.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            card.layer?.borderColor = NSColor.separatorColor.cgColor
        }

        let headerBtn = SectionHeaderButton(title: title, count: count, folded: folded, hasError: error != nil) { [weak self] in
            guard let self else { return }
            if self.foldedSections.contains(id) {
                self.foldedSections.remove(id)
            } else {
                self.foldedSections.insert(id)
            }
            UserDefaults.standard.set(Array(self.foldedSections), forKey: Self.defaultsFoldedKey)
            self.rebuild()
        }
        headerBtn.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(headerBtn)

        if !folded {
            if let error, !error.isEmpty {
                stack.addArrangedSubview(makeDivider())
                let errRow = makeNoticeBanner(text: error, tone: .systemOrange)
                stack.addArrangedSubview(errRow)
            }
            let body = NSStackView()
            body.orientation = .vertical
            body.alignment = .width
            body.spacing = 0
            populate(body)
            stack.addArrangedSubview(makeDivider())
            stack.addArrangedSubview(body)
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

    private func makeNeedsRow(_ row: NeedsRow) -> NSView {
        let expanded = expandedRows.contains(row.key)
        let color: NSColor = switch row.reason {
        case .blocked: .systemOrange
        case .question: .systemPurple
        case .marked: .systemPink
        case .done: .systemGreen
        }
        let vStack = NSStackView()
        vStack.orientation = .vertical
        vStack.alignment = .width
        vStack.spacing = 5
        vStack.edgeInsets = NSEdgeInsets(top: 7, left: 9, bottom: 7, right: 9)

        let topLine = makeRowTop(dotColor: color, title: row.title, rightText: row.isCurrentBoard ? nil : row.boardTitle)
        vStack.addArrangedSubview(topLine)
        if !row.message.isEmpty {
            let sub = makeSubLabel(row.message)
            vStack.addArrangedSubview(sub)
        }

        if expanded && row.isQuestion {
            let picked = pickedAskOptions[row.key]
            if !row.options.isEmpty {
                let optRow = NSStackView()
                optRow.orientation = .vertical
                optRow.alignment = .leading
                optRow.spacing = 3
                for (idx, opt) in row.options.prefix(9).enumerated() {
                    let btn = ActionButton(title: "\(idx + 1). \(opt.label)", prominent: picked == opt.id) { [weak self] in
                        guard let self else { return }
                        self.pickedAskOptions[row.key] = (self.pickedAskOptions[row.key] == opt.id) ? nil : opt.id
                        self.rebuild()
                    }
                    optRow.addArrangedSubview(btn)
                }
                vStack.addArrangedSubview(optRow)
            }
            let noteField = InlineInputField(placeholder: "Optional note…", initialValue: askNoteDrafts[row.key] ?? "")
            noteField.onChange = { [weak self] text in self?.askNoteDrafts[row.key] = text }
            noteField.onSubmit = { [weak self] text in
                guard let self else { return }
                let opt = self.pickedAskOptions[row.key]
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard opt != nil || !trimmed.isEmpty else { return }
                self.onAnswerQuestion?(row.boardKey, row.objectID, opt, trimmed.isEmpty ? nil : trimmed)
                self.pickedAskOptions[row.key] = nil
                self.askNoteDrafts[row.key] = nil
                self.expandedRows.remove(row.key)
            }
            vStack.addArrangedSubview(noteField)

            let actions = NSStackView()
            actions.orientation = .horizontal
            actions.spacing = 6
            let jumpBtn = ActionButton(title: "Go to tile", prominent: false) { [weak self] in
                self?.onJumpToTile?(row.boardKey, row.objectID)
            }
            let dismissBtn = ActionButton(title: "Dismiss", prominent: false) { [weak self] in
                self?.onDismissQuestion?(row.boardKey, row.objectID)
            }
            let answerBtn = ActionButton(title: "Answer", prominent: true) { [weak self] in
                guard let self else { return }
                let opt = self.pickedAskOptions[row.key]
                let note = (self.askNoteDrafts[row.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard opt != nil || !note.isEmpty else { return }
                self.onAnswerQuestion?(row.boardKey, row.objectID, opt, note.isEmpty ? nil : note)
                self.pickedAskOptions[row.key] = nil
                self.askNoteDrafts[row.key] = nil
                self.expandedRows.remove(row.key)
            }
            actions.addArrangedSubview(jumpBtn)
            actions.addArrangedSubview(NSView())
            actions.addArrangedSubview(dismissBtn)
            actions.addArrangedSubview(answerBtn)
            vStack.addArrangedSubview(actions)
        } else if expanded && row.isBlockedTerminal {
            let replyField = InlineInputField(placeholder: "Reply inline & press Return…", initialValue: "")
            replyField.onSubmit = { [weak self] text in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                self?.onSendReply?(row.boardKey, row.objectID, trimmed)
                self?.expandedRows.remove(row.key)
                self?.rebuild()
            }
            vStack.addArrangedSubview(replyField)
            let goBtn = ActionButton(title: "Open Terminal", prominent: false) { [weak self] in
                self?.onJumpToTile?(row.boardKey, row.objectID)
            }
            vStack.addArrangedSubview(goBtn)
        }

        return wrapRow(vStack) { [weak self] in
            guard let self else { return }
            if row.isQuestion || row.isBlockedTerminal {
                if self.expandedRows.contains(row.key) {
                    self.expandedRows.remove(row.key)
                } else {
                    self.expandedRows.insert(row.key)
                }
                self.rebuild()
            } else {
                self.onJumpToTile?(row.boardKey, row.objectID)
            }
        }
    }

    private func makeAgentRow(_ agent: AgentRow) -> NSView {
        let color: NSColor = switch agent.state {
        case .blocked: .systemOrange
        case .working: .systemBlue
        case .done: .systemGreen
        case .idle, .unknown: .tertiaryLabelColor
        }
        let vStack = NSStackView()
        vStack.orientation = .vertical
        vStack.alignment = .width
        vStack.spacing = 2
        vStack.edgeInsets = NSEdgeInsets(top: 6, left: 9, bottom: 6, right: 9)
        let ageText = agent.since.map(Self.relativeAge) ?? (agent.state == .idle ? "idle" : nil)
        vStack.addArrangedSubview(makeRowTop(dotColor: color, title: agent.title, rightText: ageText))
        let subText = agent.isCurrentBoard ? agent.detail : "\(agent.detail) · \(agent.boardTitle)"
        vStack.addArrangedSubview(makeSubLabel(subText))
        return wrapRow(vStack) { [weak self] in
            self?.onJumpToTile?(agent.boardKey, agent.objectID)
        }
    }

    private func appendWorkItem(_ item: WorkItem, feed: [String], depth: Int, into body: NSStackView) {
        let rowKey = "item:\(feed.joined(separator: "\u{1f}")):\(item.id)"
        let expanded = expandedRows.contains(rowKey)
        let hasDetails = !item.steps.isEmpty || !item.items.isEmpty || item.image != nil || item.video != nil
        let color = workStateColor(item.state)

        let vStack = NSStackView()
        vStack.orientation = .vertical
        vStack.alignment = .width
        vStack.spacing = 4
        vStack.edgeInsets = NSEdgeInsets(top: 7, left: CGFloat(9 + depth * 12), bottom: 7, right: 9)

        vStack.addArrangedSubview(makeRowTop(dotColor: color, title: item.title, rightText: item.at.map(Self.relativeAge)))

        let meta = [item.status, item.detail, item.project].compactMap { $0 }.joined(separator: " · ")
        if !meta.isEmpty {
            vStack.addArrangedSubview(makeSubLabel(meta))
        }

        if let progress = item.progress, progress.total > 0 {
            let ratio = min(1, max(0, CGFloat(progress.done) / CGFloat(progress.total)))
            let barRow = NSStackView()
            barRow.orientation = .horizontal
            barRow.alignment = .centerY
            barRow.spacing = 6
            let bar = ProgressBarView(fraction: ratio, color: color)
            bar.translatesAutoresizingMaskIntoConstraints = false
            bar.heightAnchor.constraint(equalToConstant: 4).isActive = true
            let lbl = NSTextField(labelWithString: "\(progress.done)/\(progress.total)")
            lbl.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
            lbl.textColor = .secondaryLabelColor
            barRow.addArrangedSubview(bar)
            barRow.addArrangedSubview(lbl)
            vStack.addArrangedSubview(barRow)
        }

        if let mediaPath = item.image ?? item.video {
            let isVideo = item.image == nil
            let targetHeight: CGFloat = expanded ? 180 : 45
            let targetWidth: CGFloat = expanded ? 280 : 72
            let thumbView = MediaThumbView(path: mediaPath, isVideo: isVideo, width: targetWidth, height: targetHeight)
            if let cached = thumbCache[mediaPath] {
                thumbView.image = cached
            } else {
                loadThumbnail(path: mediaPath, isVideo: isVideo)
            }
            thumbView.onClick = { [weak self] in
                self?.onOpenLocalFile?(mediaPath)
            }
            vStack.addArrangedSubview(thumbView)
        }

        if expanded && !item.steps.isEmpty {
            let stepsStack = NSStackView()
            stepsStack.orientation = .vertical
            stepsStack.alignment = .leading
            stepsStack.spacing = 2
            for step in item.steps.prefix(40) {
                let lbl = NSTextField(wrappingLabelWithString: "• " + step)
                lbl.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
                lbl.textColor = .secondaryLabelColor
                stepsStack.addArrangedSubview(lbl)
            }
            vStack.addArrangedSubview(stepsStack)
        }

        if !item.actions.isEmpty || item.copy != nil || item.url != nil || item.object != nil {
            let btnRow = NSStackView()
            btnRow.orientation = .horizontal
            btnRow.spacing = 5
            for (idx, action) in item.actions.prefix(3).enumerated() {
                let actKey = "\(rowKey):act:\(idx)"
                let busy = pendingActions.contains(actKey)
                let btn = ActionButton(title: busy ? "…" : action.label, prominent: false) { [weak self] in
                    guard let self, !self.pendingActions.contains(actKey) else { return }
                    self.pendingActions.insert(actKey)
                    self.actionErrors[rowKey] = nil
                    self.rebuild()
                    Task { [weak self] in
                        guard let self else { return }
                        let res = await self.onRunAction?(feed, action.command) ?? .failure(WorkFeedError("Runner unavailable"))
                        self.pendingActions.remove(actKey)
                        if case .failure(let err) = res {
                            self.actionErrors[rowKey] = err.message
                        }
                        self.rebuild()
                    }
                }
                btn.isEnabled = !busy
                btnRow.addArrangedSubview(btn)
            }
            if let copyText = item.copy, !copyText.isEmpty {
                btnRow.addArrangedSubview(ActionButton(title: "Copy", prominent: false) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(copyText, forType: .string)
                })
            }
            if let urlStr = item.url, let url = URL(string: urlStr) {
                btnRow.addArrangedSubview(ActionButton(title: "Open", prominent: false) {
                    NSWorkspace.shared.open(url)
                })
            }
            if let objID = item.object {
                let boardKey = boardSnapshots.first(where: \.isCurrent)?.boardKey ?? ""
                btnRow.addArrangedSubview(ActionButton(title: "Tile", prominent: false) { [weak self] in
                    self?.onJumpToTile?(boardKey, objID)
                })
            }
            btnRow.addArrangedSubview(NSView())
            vStack.addArrangedSubview(btnRow)
        }

        if let err = actionErrors[rowKey] {
            let errLbl = NSTextField(wrappingLabelWithString: err)
            errLbl.font = .systemFont(ofSize: 10)
            errLbl.textColor = .systemRed
            vStack.addArrangedSubview(errLbl)
        }

        body.addArrangedSubview(wrapRow(vStack) { [weak self] in
            guard let self else { return }
            if hasDetails {
                if self.expandedRows.contains(rowKey) {
                    self.expandedRows.remove(rowKey)
                } else {
                    self.expandedRows.insert(rowKey)
                }
                self.rebuild()
            } else if let objID = item.object, let boardKey = self.boardSnapshots.first(where: \.isCurrent)?.boardKey {
                self.onJumpToTile?(boardKey, objID)
            } else if let urlStr = item.url, let url = URL(string: urlStr) {
                NSWorkspace.shared.open(url)
            }
        })

        if expanded && !item.items.isEmpty {
            for child in item.items {
                appendWorkItem(child, feed: feed, depth: min(depth + 1, 3), into: body)
            }
        }
    }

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
        let url = URL(fileURLWithPath: path)
        let asset = AVURLAsset(url: url)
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

    // MARK: - Small UI Helpers

    private func workStateColor(_ state: WorkState) -> NSColor {
        switch state {
        case .needsYou: .systemOrange
        case .failed: .systemRed
        case .working: .systemBlue
        case .waiting: .secondaryLabelColor
        case .ready, .done: .systemGreen
        case .idle: .tertiaryLabelColor
        }
    }

    private func makeRowTop(dotColor: NSColor, title: String, rightText: String?) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6

        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.layer?.backgroundColor = dotColor.cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.widthAnchor.constraint(equalToConstant: 7).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 7).isActive = true

        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = .systemFont(ofSize: 11.5, weight: .semibold)
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        row.addArrangedSubview(dot)
        row.addArrangedSubview(titleLbl)
        if let rightText, !rightText.isEmpty {
            let right = NSTextField(labelWithString: rightText)
            right.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
            right.textColor = .tertiaryLabelColor
            right.setContentHuggingPriority(.required, for: .horizontal)
            right.setContentCompressionResistancePriority(.required, for: .horizontal)
            row.addArrangedSubview(right)
        }
        return row
    }

    private func makeSubLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 10.5)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    private func makeEmptyLabel(_ text: String) -> NSView {
        let wrapper = NSView()
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 10.5)
        label.textColor = .tertiaryLabelColor
        label.lineBreakMode = .byTruncatingTail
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
        div.wantsLayer = true
        effectiveAppearance.performAsCurrentDrawingAppearance {
            div.layer?.backgroundColor = NSColor.separatorColor.cgColor
        }
        div.translatesAutoresizingMaskIntoConstraints = false
        div.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return div
    }

    private func wrapRow(_ content: NSView, onClick: @escaping () -> Void) -> NSView {
        let button = ClickableRowView(content: content, onClick: onClick)
        return button
    }

    private static func relativeAge(_ date: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 60 { return "\(seconds)s" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        return "\(hours / 24)d"
    }
}

// MARK: - Helper Subviews

private final class FlippedStackContainer: NSView {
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

    init(title: String, count: Int, folded: Bool, hasError: Bool, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        wantsLayer = true
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.04).cgColor
        }
        let chev = NSTextField(labelWithString: folded ? "▸" : "▾")
        chev.font = .systemFont(ofSize: 10, weight: .semibold)
        chev.textColor = .tertiaryLabelColor
        let name = NSTextField(labelWithString: title)
        name.font = .systemFont(ofSize: 11, weight: .semibold)
        name.textColor = hasError ? .systemOrange : .labelColor
        let countLbl = NSTextField(labelWithString: "\(count)")
        countLbl.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        countLbl.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [chev, name, NSView(), countLbl])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 9, bottom: 5, right: 9)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("unused") }
    override func mouseDown(with event: NSEvent) { onClick() }
}

private final class ClickableRowView: NSView {
    private let onClick: () -> Void
    private var hovered = false

    init(content: NSView, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        wantsLayer = true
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
        hovered = true
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
        }
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func mouseDown(with event: NSEvent) { onClick() }
}

private final class ActionButton: NSButton {
    private let onTap: () -> Void

    init(title: String, prominent: Bool, onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(frame: .zero)
        isBordered = false
        refusesFirstResponder = true
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.borderWidth = prominent ? 0 : 1
        let fg: NSColor = prominent ? .white : .labelColor
        let bg: NSColor = prominent ? .controlAccentColor : NSColor.labelColor.withAlphaComponent(0.06)
        attributedTitle = NSAttributedString(string: "  \(title)  ", attributes: [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: fg,
        ])
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = bg.cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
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
