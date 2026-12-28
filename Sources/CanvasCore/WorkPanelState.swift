import Foundation

// MARK: - Pure Input Models

public struct WorkNeedsInput: Sendable, Equatable {
    public var key: String
    public var boardKey: String
    public var boardTitle: String
    public var isCurrentBoard: Bool
    public var objectID: ObjectID
    public var title: String
    public var message: String
    public var reason: NeedsYouItem.Reason
    public var options: [QuestionSpec.Option]
    public var recommendedOption: String?
    public var askConfidence: Bool
    public var isQuestion: Bool
    public var isBlockedTerminal: Bool

    public init(
        key: String,
        boardKey: String,
        boardTitle: String,
        isCurrentBoard: Bool,
        objectID: ObjectID,
        title: String,
        message: String,
        reason: NeedsYouItem.Reason,
        options: [QuestionSpec.Option] = [],
        recommendedOption: String? = nil,
        askConfidence: Bool = false,
        isQuestion: Bool = false,
        isBlockedTerminal: Bool = false
    ) {
        self.key = key
        self.boardKey = boardKey
        self.boardTitle = boardTitle
        self.isCurrentBoard = isCurrentBoard
        self.objectID = objectID
        self.title = title
        self.message = message
        self.reason = reason
        self.options = options
        self.recommendedOption = recommendedOption
        self.askConfidence = askConfidence
        self.isQuestion = isQuestion
        self.isBlockedTerminal = isBlockedTerminal
    }
}

public struct WorkAgentInput: Sendable, Equatable {
    public var key: String
    public var boardKey: String
    public var boardTitle: String
    public var isCurrentBoard: Bool
    public var objectID: ObjectID
    public var title: String
    public var state: LifecycleState
    public var detail: String?
    public var since: Date?

    public init(
        key: String,
        boardKey: String,
        boardTitle: String,
        isCurrentBoard: Bool,
        objectID: ObjectID,
        title: String,
        state: LifecycleState,
        detail: String? = nil,
        since: Date? = nil
    ) {
        self.key = key
        self.boardKey = boardKey
        self.boardTitle = boardTitle
        self.isCurrentBoard = isCurrentBoard
        self.objectID = objectID
        self.title = title
        self.state = state
        self.detail = detail
        self.since = since
    }
}

public struct WorkBoardInput: Sendable, Equatable {
    public var boardKey: String
    public var boardTitle: String
    public var isCurrent: Bool
    public var needsYou: [WorkNeedsInput]
    public var agents: [WorkAgentInput]

    public init(
        boardKey: String,
        boardTitle: String,
        isCurrent: Bool,
        needsYou: [WorkNeedsInput] = [],
        agents: [WorkAgentInput] = []
    ) {
        self.boardKey = boardKey
        self.boardTitle = boardTitle
        self.isCurrent = isCurrent
        self.needsYou = needsYou
        self.agents = agents
    }
}

// MARK: - Display Lines & Buttons

public enum WorkRowButton: Sendable, Equatable {
    case action(index: Int, label: String, feed: [String], command: [String], busy: Bool)
    case copy(text: String)
    case openURL(String)
    case jumpTile(boardKey: String, objectID: ObjectID, label: String)
    case answer(boardKey: String, objectID: ObjectID)
    case dismiss(boardKey: String, objectID: ObjectID)

    public var label: String {
        switch self {
        case .action(_, let label, _, _, let busy): busy ? "…" : label
        case .copy: "Copy"
        case .openURL: "Open"
        case .jumpTile(_, _, let label): label
        case .answer: "Answer"
        case .dismiss: "Dismiss"
        }
    }
}

public struct WorkSectionHeader: Sendable, Equatable {
    public var id: String
    public var title: String
    public var count: Int
    public var folded: Bool
    public var error: String?

    public init(id: String, title: String, count: Int, folded: Bool, error: String? = nil) {
        self.id = id
        self.title = title
        self.count = count
        self.folded = folded
        self.error = error
    }
}

public enum WorkRowKind: Sendable, Equatable {
    case needsYou(WorkNeedsInput)
    case agent(WorkAgentInput)
    case feedItem(WorkItem, feed: [String], depth: Int, parentSectionID: String)
}

public struct WorkDisplayRow: Sendable, Equatable {
    public var key: String
    public var sectionID: String
    public var kind: WorkRowKind
    public var title: String
    public var subtitle: String?
    public var rightText: String?
    public var state: WorkState
    public var progress: WorkProgress?
    public var mediaPath: String?
    public var mediaIsVideo: Bool
    public var steps: [String]
    public var hasChildren: Bool
    public var isGroupFolded: Bool
    public var isExpanded: Bool
    public var buttons: [WorkRowButton]
    public var errorText: String?
    public var boardKey: String?
    public var objectID: ObjectID?

    public var highlightable: Bool { true }
}

public enum WorkLine: Sendable, Equatable {
    case problem(String)
    case head(WorkSectionHeader)
    case row(WorkDisplayRow)

    public var highlightKey: String? {
        switch self {
        case .problem: nil
        case .head(let h): h.folded ? "head:\(h.id)" : nil
        case .row(let r): r.key
        }
    }

    public var sectionID: String? {
        switch self {
        case .problem: nil
        case .head(let h): h.id
        case .row(let r): r.sectionID
        }
    }
}

// MARK: - State Machine Events & Effects

public enum WorkPanelEvent: Sendable {
    case open
    case close
    case toggle
    case focusPanel
    case blurPanel
    case setSide(WorkPanelState.Side)
    case setWidth(Double)
    case boardsUpdated([WorkBoardInput])
    case feedUpdated(generation: UInt64, snapshot: WorkFeedSnapshot)
    case toggleSectionFold(String)
    case moveHighlight(delta: Int)
    case stepButton(backward: Bool)
    case fold(Bool)
    case activate
    case clickRow(String)
    case startAnswer
    case pickOption(Int)
    case updateAnswerNote(String)
    case submitAnswer
    case dismissAsk
    case startReply
    case updateReplyText(String)
    case submitReply
    case triggerAction(rowKey: String, feed: [String], command: [String])
    case actionCompleted(ticket: UInt64, rowKey: String, result: Result<Void, WorkFeedError>)
    case escape
    case refreshRequested
}

public enum WorkPanelEffect: Sendable, Equatable {
    case startFeedRunner(generation: UInt64)
    case stopFeedRunner
    case refreshFeeds
    case returnFocusToCanvas
    case focusPanelView
    case jumpToTile(boardKey: String, objectID: ObjectID)
    case openURL(String)
    case copyText(String)
    case answerQuestion(boardKey: String, objectID: ObjectID, option: String?, note: String?)
    case dismissQuestion(boardKey: String, objectID: ObjectID)
    case sendReply(boardKey: String, terminalID: ObjectID, text: String)
    case runAction(ticket: UInt64, rowKey: String, feed: [String], command: [String])
    case persistPreferences(open: Bool, side: WorkPanelState.Side, width: Double, foldedSections: [String])
}

// MARK: - Deterministic State Machine

public struct WorkPanelState: Sendable, Equatable {
    public enum Side: String, Sendable, Equatable {
        case right
        case left
    }

    public enum Phase: Sendable, Equatable {
        case closed
        case open(generation: UInt64)

        public var isOpen: Bool {
            if case .open = self { return true }
            return false
        }

        public var generation: UInt64? {
            if case .open(let g) = self { return g }
            return nil
        }
    }

    public enum Focus: Sendable, Equatable {
        case none
        case panel(highlightedKey: String?, focusedButtonIndex: Int?)
        case answering(key: String, option: String?, note: String)
        case replying(key: String, text: String)
    }

    public static let minWidth: Double = 280
    public static let maxWidth: Double = 640
    public static let defaultWidth: Double = 320

    public private(set) var phase: Phase = .closed
    public private(set) var nextGeneration: UInt64 = 1
    public private(set) var side: Side
    public private(set) var width: Double
    public private(set) var foldedSections: Set<String>
    public private(set) var foldedGroups: Set<String> = []
    public private(set) var expandedRows: Set<String> = []
    public private(set) var focus: Focus = .none
    public private(set) var pendingActions: [String: UInt64] = [:]
    public private(set) var nextActionTicket: UInt64 = 1
    public private(set) var actionErrors: [String: String] = [:]

    public private(set) var boards: [WorkBoardInput] = []
    public private(set) var feedSnapshot = WorkFeedSnapshot()
    public private(set) var lines: [WorkLine] = []

    public init(
        isOpen: Bool = false,
        side: Side = .right,
        width: Double = defaultWidth,
        foldedSections: Set<String> = []
    ) {
        self.side = side
        self.width = Self.clampWidth(width)
        self.foldedSections = foldedSections
        if isOpen {
            self.phase = .open(generation: 1)
            self.nextGeneration = 2
            self.focus = .panel(highlightedKey: nil, focusedButtonIndex: nil)
        }
        rebuildLines()
    }

    public var isOpen: Bool { phase.isOpen }

    public var highlightableKeys: [String] {
        lines.compactMap(\.highlightKey)
    }

    public var highlightedKey: String? {
        switch focus {
        case .none: nil
        case .panel(let key, _): key
        case .answering(let key, _, _), .replying(let key, _): key
        }
    }

    public var focusedButtonIndex: Int? {
        if case .panel(_, let idx) = focus { return idx }
        return nil
    }

    public static func clampWidth(_ value: Double) -> Double {
        guard value.isFinite else { return defaultWidth }
        return min(maxWidth, max(minWidth, value))
    }

    @discardableResult
    public mutating func handle(_ event: WorkPanelEvent, now: Date = Date()) -> [WorkPanelEffect] {
        switch event {
        case .open:
            guard !phase.isOpen else { return [.focusPanelView] }
            let gen = nextGeneration
            nextGeneration &+= 1
            phase = .open(generation: gen)
            rebuildLines(now: now)
            focus = .panel(highlightedKey: highlightableKeys.first, focusedButtonIndex: nil)
            return [
                .startFeedRunner(generation: gen),
                .focusPanelView,
                persistEffect(),
            ]

        case .close:
            guard phase.isOpen else { return [] }
            phase = .closed
            focus = .none
            pendingActions.removeAll()
            actionErrors.removeAll()
            return [
                .stopFeedRunner,
                .returnFocusToCanvas,
                persistEffect(),
            ]

        case .toggle:
            return handle(phase.isOpen ? .close : .open, now: now)

        case .focusPanel:
            guard phase.isOpen else { return [] }
            if case .none = focus {
                focus = .panel(highlightedKey: highlightableKeys.first, focusedButtonIndex: nil)
            }
            return []

        case .blurPanel:
            if case .panel = focus {
                focus = .none
            }
            return []

        case .setSide(let newSide):
            guard side != newSide else { return [] }
            side = newSide
            return [persistEffect()]

        case .setWidth(let newWidth):
            let clamped = Self.clampWidth(newWidth)
            guard clamped != width else { return [] }
            width = clamped
            return [persistEffect()]

        case .boardsUpdated(let nextBoards):
            boards = nextBoards
            rebuildLines(now: now)
            reconcileFocus()
            return []

        case .feedUpdated(let generation, let snapshot):
            guard case .open(let currentGen) = phase, generation == currentGen else {
                return []
            }
            feedSnapshot = snapshot
            rebuildLines(now: now)
            reconcileFocus()
            return []

        case .toggleSectionFold(let sectionID):
            if foldedSections.contains(sectionID) {
                foldedSections.remove(sectionID)
            } else {
                foldedSections.insert(sectionID)
            }
            rebuildLines(now: now)
            reconcileFocus()
            return [persistEffect()]

        case .moveHighlight(let delta):
            guard phase.isOpen else { return [] }
            let keys = highlightableKeys
            guard !keys.isEmpty else {
                focus = .panel(highlightedKey: nil, focusedButtonIndex: nil)
                return []
            }
            let currentIdx = highlightedKey.flatMap { keys.firstIndex(of: $0) }
            let nextIdx: Int
            if let currentIdx {
                nextIdx = max(0, min(keys.count - 1, currentIdx + delta))
            } else {
                nextIdx = delta >= 0 ? 0 : keys.count - 1
            }
            focus = .panel(highlightedKey: keys[nextIdx], focusedButtonIndex: nil)
            return []

        case .stepButton(let backward):
            guard case .panel(let key, let btnIdx) = focus,
                  let key, let row = findRow(key: key), !row.buttons.isEmpty else {
                if case .panel(let key, _) = focus {
                    focus = .panel(highlightedKey: key, focusedButtonIndex: nil)
                }
                return []
            }
            let count = row.buttons.count
            let nextIdx: Int
            if let btnIdx {
                let raw = (btnIdx + (backward ? -1 : 1)) % count
                nextIdx = raw < 0 ? raw + count : raw
            } else {
                nextIdx = backward ? count - 1 : 0
            }
            focus = .panel(highlightedKey: key, focusedButtonIndex: nextIdx)
            return []

        case .fold(let shouldFold):
            guard case .panel(let key, _) = focus, let key else { return [] }
            if key.hasPrefix("head:") {
                let sectionID = String(key.dropFirst("head:".count))
                if !shouldFold && foldedSections.contains(sectionID) {
                    foldedSections.remove(sectionID)
                    rebuildLines(now: now)
                    let firstChild = lines.first { if case .row(let r) = $0, r.sectionID == sectionID { return true }; return false }?.highlightKey
                    focus = .panel(highlightedKey: firstChild ?? highlightableKeys.first, focusedButtonIndex: nil)
                    return [persistEffect()]
                }
                return []
            }
            guard let row = findRow(key: key) else { return [] }
            if shouldFold {
                if row.hasChildren && !foldedGroups.contains(key) {
                    foldedGroups.insert(key)
                    rebuildLines(now: now)
                    reconcileFocus()
                    return []
                }
                let sectionID = row.sectionID
                foldedSections.insert(sectionID)
                rebuildLines(now: now)
                focus = .panel(highlightedKey: "head:\(sectionID)", focusedButtonIndex: nil)
                return [persistEffect()]
            } else {
                if row.hasChildren && foldedGroups.contains(key) {
                    foldedGroups.remove(key)
                    rebuildLines(now: now)
                    reconcileFocus()
                    return []
                }
                if !expandedRows.contains(key) && rowCanExpand(row) {
                    expandedRows.insert(key)
                    rebuildLines(now: now)
                    reconcileFocus()
                }
                return []
            }

        case .activate:
            switch focus {
            case .answering:
                return handle(.submitAnswer, now: now)
            case .replying:
                return handle(.submitReply, now: now)
            case .none:
                return []
            case .panel(let key, let btnIdx):
                guard let key else { return [] }
                if key.hasPrefix("head:") {
                    let sectionID = String(key.dropFirst("head:".count))
                    foldedSections.remove(sectionID)
                    rebuildLines(now: now)
                    let firstChild = lines.first { if case .row(let r) = $0, r.sectionID == sectionID { return true }; return false }?.highlightKey
                    focus = .panel(highlightedKey: firstChild ?? highlightableKeys.first, focusedButtonIndex: nil)
                    return [persistEffect()]
                }
                guard let row = findRow(key: key) else { return [] }
                if let btnIdx, row.buttons.indices.contains(btnIdx) {
                    return executeButton(row.buttons[btnIdx], rowKey: row.key)
                }
                return activateRow(row)
            }

        case .clickRow(let key):
            guard phase.isOpen else { return [] }
            if key.hasPrefix("head:") {
                let sectionID = String(key.dropFirst("head:".count))
                return handle(.toggleSectionFold(sectionID), now: now)
            }
            guard let row = findRow(key: key) else { return [] }
            focus = .panel(highlightedKey: key, focusedButtonIndex: nil)
            return activateRow(row)

        case .startAnswer:
            guard phase.isOpen, let key = highlightedKey, let row = findRow(key: key) else { return [] }
            if case .needsYou(let needs) = row.kind {
                if needs.isQuestion {
                    expandedRows.insert(key)
                    let defaultOpt = needs.recommendedOption ?? needs.options.first?.id
                    focus = .answering(key: key, option: defaultOpt, note: "")
                    rebuildLines(now: now)
                    return []
                }
                if needs.isBlockedTerminal {
                    expandedRows.insert(key)
                    focus = .replying(key: key, text: "")
                    rebuildLines(now: now)
                    return []
                }
            }
            return []

        case .pickOption(let index):
            guard case .answering(let key, let current, let note) = focus,
                  let row = findRow(key: key),
                  case .needsYou(let needs) = row.kind,
                  needs.isQuestion,
                  index >= 1, index <= needs.options.count else {
                return []
            }
            let pickedID = needs.options[index - 1].id
            focus = .answering(key: key, option: current == pickedID ? nil : pickedID, note: note)
            return []

        case .updateAnswerNote(let note):
            guard case .answering(let key, let opt, _) = focus else { return [] }
            focus = .answering(key: key, option: opt, note: note)
            return []

        case .submitAnswer:
            guard case .answering(let key, let opt, let note) = focus,
                  let row = findRow(key: key),
                  case .needsYou(let needs) = row.kind else {
                return []
            }
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard opt != nil || !trimmed.isEmpty else { return [] }
            expandedRows.remove(key)
            focus = .panel(highlightedKey: key, focusedButtonIndex: nil)
            rebuildLines(now: now)
            return [.answerQuestion(boardKey: needs.boardKey, objectID: needs.objectID, option: opt, note: trimmed.isEmpty ? nil : trimmed)]

        case .dismissAsk:
            guard let key = highlightedKey,
                  let row = findRow(key: key),
                  case .needsYou(let needs) = row.kind,
                  needs.isQuestion else {
                return []
            }
            expandedRows.remove(key)
            focus = .panel(highlightedKey: key, focusedButtonIndex: nil)
            rebuildLines(now: now)
            return [.dismissQuestion(boardKey: needs.boardKey, objectID: needs.objectID)]

        case .startReply:
            guard phase.isOpen, let key = highlightedKey, let row = findRow(key: key),
                  case .needsYou(let needs) = row.kind, needs.isBlockedTerminal else {
                return []
            }
            expandedRows.insert(key)
            focus = .replying(key: key, text: "")
            rebuildLines(now: now)
            return []

        case .updateReplyText(let text):
            guard case .replying(let key, _) = focus else { return [] }
            focus = .replying(key: key, text: text)
            return []

        case .submitReply:
            guard case .replying(let key, let text) = focus,
                  let row = findRow(key: key),
                  case .needsYou(let needs) = row.kind, needs.isBlockedTerminal else {
                return []
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return [] }
            expandedRows.remove(key)
            focus = .panel(highlightedKey: key, focusedButtonIndex: nil)
            rebuildLines(now: now)
            return [.sendReply(boardKey: needs.boardKey, terminalID: needs.objectID, text: trimmed)]

        case .triggerAction(let rowKey, let feed, let command):
            guard phase.isOpen, !command.isEmpty, pendingActions[rowKey] == nil else {
                return []
            }
            let ticket = nextActionTicket
            nextActionTicket &+= 1
            pendingActions[rowKey] = ticket
            actionErrors.removeValue(forKey: rowKey)
            rebuildLines(now: now)
            return [.runAction(ticket: ticket, rowKey: rowKey, feed: feed, command: command)]

        case .actionCompleted(let ticket, let rowKey, let result):
            guard pendingActions[rowKey] == ticket else { return [] }
            pendingActions.removeValue(forKey: rowKey)
            switch result {
            case .success:
                actionErrors.removeValue(forKey: rowKey)
            case .failure(let err):
                actionErrors[rowKey] = err.message
            }
            rebuildLines(now: now)
            return []

        case .escape:
            switch focus {
            case .answering(let key, _, _), .replying(let key, _):
                focus = .panel(highlightedKey: key, focusedButtonIndex: nil)
                return []
            case .panel(let key, let btnIdx) where btnIdx != nil:
                focus = .panel(highlightedKey: key, focusedButtonIndex: nil)
                return []
            case .panel, .none:
                return handle(.close, now: now)
            }

        case .refreshRequested:
            guard phase.isOpen else { return [] }
            return [.refreshFeeds]
        }
    }

    // MARK: - Invariant Checker

    public func checkInvariants() -> [String] {
        var violations: [String] = []
        if !phase.isOpen && focus != .none {
            violations.append("Closed panel must have focus == .none, got \(focus)")
        }
        if width < Self.minWidth || width > Self.maxWidth {
            violations.append("Width \(width) outside [\(Self.minWidth), \(Self.maxWidth)]")
        }
        var seenRowKeys = Set<String>()
        for line in lines {
            if case .row(let row) = line {
                if !seenRowKeys.insert(row.key).inserted {
                    violations.append("Duplicate row key: \(row.key)")
                }
                if case .agent(let agent) = row.kind,
                   agent.state == .idle,
                   row.subtitle?.lowercased() == "idle",
                   row.rightText?.lowercased() == "idle" {
                    violations.append("Agent row \(row.key) duplicates 'idle' in subtitle and rightText")
                }
            }
        }
        let validKeys = Set(highlightableKeys)
        switch focus {
        case .none:
            break
        case .panel(let key, let btnIdx):
            if let key, !validKeys.contains(key) {
                violations.append("Highlighted key \(key) not present in highlightableKeys")
            }
            if let btnIdx {
                if let key, let row = findRow(key: key) {
                    if btnIdx < 0 || btnIdx >= row.buttons.count {
                        violations.append("Focused button index \(btnIdx) out of bounds for \(key) (count \(row.buttons.count))")
                    }
                } else {
                    violations.append("Focused button index \(btnIdx) set with no matching row")
                }
            }
        case .answering(let key, _, _), .replying(let key, _):
            if !seenRowKeys.contains(key) {
                violations.append("Inline input key \(key) not present in lines")
            }
        }
        return violations
    }

    // MARK: - Helpers

    public func findRow(key: String) -> WorkDisplayRow? {
        for line in lines {
            if case .row(let row) = line, row.key == key {
                return row
            }
        }
        return nil
    }

    public func badgeSummary() -> (count: Int, highestState: WorkState?) {
        let needsItems = boards.flatMap(\.needsYou)
        let jobItems = feedSnapshot.results
            .filter { !$0.feed.isBuiltInPulls }
            .flatMap(\.sections)
            .filter { $0.id != "pull_requests" }
            .flatMap(\.items)
        let activeJobs = jobItems.filter { $0.state == .needsYou || $0.state == .failed || $0.state == .working }
        let total = needsItems.count + activeJobs.count

        var best: WorkState?
        for item in needsItems {
            let s: WorkState = item.reason == .blocked ? .needsYou : item.reason == .question ? .needsYou : item.reason == .marked ? .needsYou : .done
            if let b = best { if s < b { best = s } } else { best = s }
        }
        for job in activeJobs {
            if let b = best { if job.state < b { best = job.state } } else { best = job.state }
        }
        return (total, best)
    }

    private func persistEffect() -> WorkPanelEffect {
        .persistPreferences(open: phase.isOpen, side: side, width: width, foldedSections: foldedSections.sorted())
    }

    private func rowCanExpand(_ row: WorkDisplayRow) -> Bool {
        switch row.kind {
        case .needsYou(let n): n.isQuestion || n.isBlockedTerminal
        case .agent: false
        case .feedItem(let item, _, _, _):
            !item.steps.isEmpty || !item.items.isEmpty || item.image != nil || item.video != nil
        }
    }

    private mutating func activateRow(_ row: WorkDisplayRow) -> [WorkPanelEffect] {
        switch row.kind {
        case .needsYou(let needs):
            if needs.isQuestion {
                if expandedRows.contains(row.key) {
                    expandedRows.remove(row.key)
                    focus = .panel(highlightedKey: row.key, focusedButtonIndex: nil)
                } else {
                    expandedRows.insert(row.key)
                    let defaultOpt = needs.recommendedOption ?? needs.options.first?.id
                    focus = .answering(key: row.key, option: defaultOpt, note: "")
                }
                rebuildLines()
                return []
            }
            if needs.isBlockedTerminal {
                if expandedRows.contains(row.key) {
                    expandedRows.remove(row.key)
                    focus = .panel(highlightedKey: row.key, focusedButtonIndex: nil)
                } else {
                    expandedRows.insert(row.key)
                    focus = .replying(key: row.key, text: "")
                }
                rebuildLines()
                return []
            }
            return [.jumpToTile(boardKey: needs.boardKey, objectID: needs.objectID)]

        case .agent(let agent):
            return [.jumpToTile(boardKey: agent.boardKey, objectID: agent.objectID)]

        case .feedItem(let item, _, _, _):
            if rowCanExpand(row) {
                if row.hasChildren {
                    if foldedGroups.contains(row.key) {
                        foldedGroups.remove(row.key)
                    } else {
                        foldedGroups.insert(row.key)
                    }
                }
                if expandedRows.contains(row.key) {
                    expandedRows.remove(row.key)
                } else {
                    expandedRows.insert(row.key)
                }
                rebuildLines()
                reconcileFocus()
                return []
            }
            if let objID = item.object, let current = boards.first(where: \.isCurrent)?.boardKey {
                return [.jumpToTile(boardKey: current, objectID: objID)]
            }
            if let url = item.url {
                return [.openURL(url)]
            }
            return []
        }
    }

    private mutating func executeButton(_ button: WorkRowButton, rowKey: String) -> [WorkPanelEffect] {
        switch button {
        case .action(_, _, let feed, let command, _):
            return handle(.triggerAction(rowKey: rowKey, feed: feed, command: command))
        case .copy(let text):
            return [.copyText(text)]
        case .openURL(let url):
            return [.openURL(url)]
        case .jumpTile(let boardKey, let objectID, _):
            return [.jumpToTile(boardKey: boardKey, objectID: objectID)]
        case .answer:
            return handle(.submitAnswer)
        case .dismiss:
            return handle(.dismissAsk)
        }
    }

    private mutating func reconcileFocus() {
        let validKeys = Set(highlightableKeys)
        let rowKeys = Set(lines.compactMap { if case .row(let r) = $0 { return r.key }; return nil })
        switch focus {
        case .none:
            break
        case .answering(let key, _, _), .replying(let key, _):
            if !rowKeys.contains(key) {
                focus = .panel(highlightedKey: validKeys.first, focusedButtonIndex: nil)
            }
        case .panel(let key, let btnIdx):
            let resolvedKey = key.flatMap { validKeys.contains($0) ? $0 : nil } ?? highlightableKeys.first
            var resolvedBtn: Int?
            if let btnIdx, let rk = resolvedKey, let row = findRow(key: rk), btnIdx >= 0, btnIdx < row.buttons.count {
                resolvedBtn = btnIdx
            }
            focus = .panel(highlightedKey: resolvedKey, focusedButtonIndex: resolvedBtn)
        }
    }

    // MARK: - Line Construction

    private mutating func rebuildLines(now: Date = Date()) {
        var out: [WorkLine] = []
        var usedKeys = Set<String>()

        func uniqueKey(_ base: String) -> String {
            if usedKeys.insert(base).inserted { return base }
            var n = 2
            while !usedKeys.insert("\(base)#\(n)").inserted { n += 1 }
            return "\(base)#\(n)"
        }

        if let configError = feedSnapshot.configError, !configError.isEmpty {
            out.append(.problem(configError))
        }

        let currentBoardKey = boards.first(where: \.isCurrent)?.boardKey

        // Gather feed sections (latest feed wins on duplicate section id).
        var mergedCustomSections: [(feed: [String], section: WorkSection, error: String?)] = []
        var feedNeeds: [(feed: [String], section: WorkSection, error: String?)] = []
        var feedAgents: [(feed: [String], section: WorkSection, error: String?)] = []
        var hasCustomFeeds = false

        for result in feedSnapshot.results where !result.feed.isBuiltInPulls {
            hasCustomFeeds = true
            if result.sections.isEmpty {
                if let err = result.error {
                    let name = result.feed.run.first ?? "Feed"
                    out.append(.problem("\(name): \(err)"))
                }
                continue
            }
            for section in result.sections {
                let err = section.error ?? result.error
                switch section.id {
                case "needs_you":
                    feedNeeds.append((result.feed.run, section, err))
                case "agents":
                    feedAgents.append((result.feed.run, section, err))
                default:
                    if let idx = mergedCustomSections.firstIndex(where: { $0.section.id == section.id }) {
                        mergedCustomSections[idx] = (result.feed.run, section, err)
                    } else {
                        mergedCustomSections.append((result.feed.run, section, err))
                    }
                }
            }
        }

        // 1. Needs You
        let liveNeeds = boards.flatMap(\.needsYou)
        let liveNeedsObjects = Set(liveNeeds.map(\.objectID))
        let extraFeedNeeds = feedNeeds.flatMap { entry in
            entry.section.items.filter { item in
                guard let obj = item.object else { return true }
                return !liveNeedsObjects.contains(obj)
            }.map { (entry.feed, $0) }
        }
        let needsCount = liveNeeds.count + extraFeedNeeds.count
        let needsFolded = foldedSections.contains("needs_you")
        let needsError = feedNeeds.compactMap(\.error).first
        out.append(.head(WorkSectionHeader(id: "needs_you", title: "Needs You", count: needsCount, folded: needsFolded, error: needsError)))
        if !needsFolded {
            for item in liveNeeds {
                let key = uniqueKey("needs:\(item.key)")
                let state: WorkState = item.reason == .done ? .done : .needsYou
                let expanded = expandedRows.contains(key)
                var buttons: [WorkRowButton] = []
                if expanded && item.isQuestion {
                    buttons.append(.jumpTile(boardKey: item.boardKey, objectID: item.objectID, label: "Go to tile"))
                    buttons.append(.dismiss(boardKey: item.boardKey, objectID: item.objectID))
                    buttons.append(.answer(boardKey: item.boardKey, objectID: item.objectID))
                } else if expanded && item.isBlockedTerminal {
                    buttons.append(.jumpTile(boardKey: item.boardKey, objectID: item.objectID, label: "Open Terminal"))
                }
                let subtitle = item.message.isEmpty ? nil : item.message
                out.append(.row(WorkDisplayRow(
                    key: key,
                    sectionID: "needs_you",
                    kind: .needsYou(item),
                    title: item.title,
                    subtitle: subtitle,
                    rightText: item.isCurrentBoard ? nil : item.boardTitle,
                    state: state,
                    progress: nil,
                    mediaPath: nil,
                    mediaIsVideo: false,
                    steps: [],
                    hasChildren: false,
                    isGroupFolded: false,
                    isExpanded: expanded,
                    buttons: buttons,
                    errorText: nil,
                    boardKey: item.boardKey,
                    objectID: item.objectID
                )))
            }
            for (feed, item) in extraFeedNeeds {
                appendFeedItem(item, feed: feed, sectionID: "needs_you", depth: 0, currentBoardKey: currentBoardKey, now: now, uniqueKey: uniqueKey, into: &out)
            }
        }

        // 2. Custom work.json sections (Running Jobs, etc.)
        for entry in mergedCustomSections {
            let sec = entry.section
            let secID = "sec:\(sec.id)"
            let folded = foldedSections.contains(secID)
            out.append(.head(WorkSectionHeader(id: secID, title: sec.title.isEmpty ? sec.id : sec.title, count: max(sec.total, sec.items.count), folded: folded, error: entry.error)))
            if !folded {
                for item in sec.items {
                    appendFeedItem(item, feed: entry.feed, sectionID: secID, depth: 0, currentBoardKey: currentBoardKey, now: now, uniqueKey: uniqueKey, into: &out)
                }
            }
        }

        // 3. Agents (waiting longest first, idle last)
        let liveAgents = boards.flatMap(\.agents).sorted { lhs, rhs in
            let lr = agentRank(lhs.state), rr = agentRank(rhs.state)
            if lr != rr { return lr < rr }
            if let ls = lhs.since, let rs = rhs.since, ls != rs { return ls < rs }
            return lhs.title < rhs.title
        }
        let liveAgentObjects = Set(liveAgents.map(\.objectID))
        let extraFeedAgents = feedAgents.flatMap { entry in
            entry.section.items.filter { item in
                guard let obj = item.object else { return true }
                return !liveAgentObjects.contains(obj)
            }.map { (entry.feed, $0) }
        }
        let agentsCount = liveAgents.count + extraFeedAgents.count
        let agentsFolded = foldedSections.contains("agents")
        let agentsError = feedAgents.compactMap(\.error).first
        out.append(.head(WorkSectionHeader(id: "agents", title: "Agents", count: agentsCount, folded: agentsFolded, error: agentsError)))
        if !agentsFolded {
            for agent in liveAgents {
                let key = uniqueKey("agent:\(agent.key)")
                let state = workState(for: agent.state)
                let cleanedDetail = agent.detail?.trimmingCharacters(in: .whitespacesAndNewlines)
                let nonRedundantDetail: String? = cleanedDetail.flatMap { d in
                    guard !d.isEmpty else { return nil }
                    if d.caseInsensitiveCompare(agent.state.rawValue) == .orderedSame { return nil }
                    return d
                }
                let subtitle: String?
                if agent.isCurrentBoard {
                    subtitle = nonRedundantDetail
                } else if let nonRedundantDetail {
                    subtitle = "\(nonRedundantDetail) · \(agent.boardTitle)"
                } else {
                    subtitle = agent.boardTitle
                }
                let rightText: String? = agent.since.map { Self.relativeAge($0, now: now) } ?? (agent.state == .idle ? "idle" : agent.state.rawValue)
                out.append(.row(WorkDisplayRow(
                    key: key,
                    sectionID: "agents",
                    kind: .agent(agent),
                    title: agent.title,
                    subtitle: subtitle,
                    rightText: rightText,
                    state: state,
                    progress: nil,
                    mediaPath: nil,
                    mediaIsVideo: false,
                    steps: [],
                    hasChildren: false,
                    isGroupFolded: false,
                    isExpanded: false,
                    buttons: [],
                    errorText: nil,
                    boardKey: agent.boardKey,
                    objectID: agent.objectID
                )))
            }
            for (feed, item) in extraFeedAgents {
                appendFeedItem(item, feed: feed, sectionID: "agents", depth: 0, currentBoardKey: currentBoardKey, now: now, uniqueKey: uniqueKey, into: &out)
            }
        }

        // 4. Built-in gh Pull Requests fallback (only when work.json has no custom feeds)
        if !hasCustomFeeds, let prResult = feedSnapshot.results.first(where: { $0.feed.isBuiltInPulls }) {
            let section = prResult.sections.first
            let items = section?.items ?? []
            let count = max(section?.total ?? 0, items.count)
            let folded = foldedSections.contains("pull_requests")
            out.append(.head(WorkSectionHeader(id: "pull_requests", title: "Pull Requests", count: count, folded: folded, error: prResult.error)))
            if !folded {
                for item in items {
                    appendFeedItem(item, feed: prResult.feed.run, sectionID: "pull_requests", depth: 0, currentBoardKey: currentBoardKey, now: now, uniqueKey: uniqueKey, into: &out)
                }
            }
        }

        lines = out
    }

    private func appendFeedItem(
        _ item: WorkItem,
        feed: [String],
        sectionID: String,
        depth: Int,
        currentBoardKey: String?,
        now: Date,
        uniqueKey: (String) -> String,
        into out: inout [WorkLine]
    ) {
        let key = uniqueKey("item:\(sectionID):\(item.id)")
        let hasChildren = !item.items.isEmpty
        let isGroupFolded = hasChildren && foldedGroups.contains(key)
        let isExpanded = expandedRows.contains(key)
        let busy = pendingActions[key] != nil

        var metaParts: [String] = []
        if let status = item.status, !status.isEmpty, status.caseInsensitiveCompare(item.state.rawValue) != .orderedSame {
            metaParts.append(status)
        }
        if let detail = item.detail, !detail.isEmpty { metaParts.append(detail) }
        if let project = item.project, !project.isEmpty, project != item.title { metaParts.append(project) }
        let subtitle = metaParts.isEmpty ? nil : metaParts.joined(separator: " · ")

        var buttons: [WorkRowButton] = []
        for (idx, action) in item.actions.prefix(3).enumerated() {
            buttons.append(.action(index: idx, label: action.label, feed: feed, command: action.command, busy: busy))
        }
        if let copy = item.copy, !copy.isEmpty {
            buttons.append(.copy(text: copy))
        }
        if let url = item.url, !url.isEmpty {
            buttons.append(.openURL(url))
        }
        if let objID = item.object, let boardKey = currentBoardKey {
            buttons.append(.jumpTile(boardKey: boardKey, objectID: objID, label: "Tile"))
        }

        out.append(.row(WorkDisplayRow(
            key: key,
            sectionID: sectionID,
            kind: .feedItem(item, feed: feed, depth: depth, parentSectionID: sectionID),
            title: item.title,
            subtitle: subtitle,
            rightText: item.at.map { Self.relativeAge($0, now: now) },
            state: item.state,
            progress: item.progress,
            mediaPath: item.image ?? item.video,
            mediaIsVideo: item.image == nil && item.video != nil,
            steps: item.steps,
            hasChildren: hasChildren,
            isGroupFolded: isGroupFolded,
            isExpanded: isExpanded,
            buttons: buttons,
            errorText: actionErrors[key],
            boardKey: item.object != nil ? currentBoardKey : nil,
            objectID: item.object
        )))

        if hasChildren && !isGroupFolded && depth < WorkFeedLimits.maxDepth {
            for child in item.items {
                appendFeedItem(child, feed: feed, sectionID: sectionID, depth: depth + 1, currentBoardKey: currentBoardKey, now: now, uniqueKey: uniqueKey, into: &out)
            }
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

    private func workState(for state: LifecycleState) -> WorkState {
        switch state {
        case .blocked: .needsYou
        case .working: .working
        case .done: .done
        case .idle, .unknown: .idle
        }
    }

    public static func relativeAge(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "\(seconds)s" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        return "\(hours / 24)d"
    }
}
