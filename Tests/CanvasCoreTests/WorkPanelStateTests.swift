import Foundation
import Testing
@testable import CanvasCore

@Suite("WorkPanelState machine")
struct WorkPanelStateTests {
    private static let now = Date(timeIntervalSince1970: 1_798_430_000)

    private static func sampleBoards() -> [WorkBoardInput] {
        let q = WorkNeedsInput(
            key: "brd1:obj_q1",
            boardKey: "brd1",
            boardTitle: "Main",
            isCurrentBoard: true,
            objectID: "obj_q1",
            title: "Pick deploy target",
            message: "Where should 0.5.5 roll out?",
            reason: .question,
            options: [
                QuestionSpec.Option(id: "opt_a", label: "Canary", why: nil),
                QuestionSpec.Option(id: "opt_b", label: "Full", why: nil),
            ],
            recommendedOption: "opt_a",
            isQuestion: true
        )
        let blocked = WorkNeedsInput(
            key: "brd1:obj_t1",
            boardKey: "brd1",
            boardTitle: "Main",
            isCurrentBoard: true,
            objectID: "obj_t1",
            title: "claude",
            message: "Approve rm -rf build?",
            reason: .blocked,
            isBlockedTerminal: true
        )
        let omp = WorkAgentInput(
            key: "brd1:obj_a1",
            boardKey: "brd1",
            boardTitle: "Main",
            isCurrentBoard: true,
            objectID: "obj_a1",
            title: "omp",
            state: .idle,
            detail: "idle"
        )
        let claude = WorkAgentInput(
            key: "brd1:obj_a2",
            boardKey: "brd1",
            boardTitle: "Main",
            isCurrentBoard: true,
            objectID: "obj_a2",
            title: "claude",
            state: .working,
            detail: "Running tests",
            since: now.addingTimeInterval(-125)
        )
        return [WorkBoardInput(boardKey: "brd1", boardTitle: "Main", isCurrent: true, needsYou: [q, blocked], agents: [omp, claude])]
    }

    private static func sampleSnapshot(custom: Bool = true) -> WorkFeedSnapshot {
        if !custom {
            return WorkFeedSnapshot(results: [
                WorkFeedResult(
                    feed: WorkFeedParser.builtInPullsFeed(),
                    sections: [WorkSection(id: "pull_requests", title: "Pull Requests", total: 0, items: [])]
                ),
            ])
        }
        let jobFeed = WorkFeedSpec(run: ["jobs-feed", "--json"], every: 30, isBuiltInPulls: false)
        let jobItem = WorkItem(
            id: "j1",
            title: "Train LoRA v4",
            state: .working,
            status: "running",
            detail: "epoch 3/5",
            project: "easl",
            at: now.addingTimeInterval(-40),
            progress: WorkProgress(done: 3, total: 5),
            url: "https://example.com/jobs/1",
            copy: "job-1",
            steps: ["Prep dataset", "Train epoch 3"],
            actions: [WorkAction(id: "stop", label: "Stop", command: ["stop-job", "j1"])]
        )
        return WorkFeedSnapshot(results: [
            WorkFeedResult(
                feed: jobFeed,
                sections: [
                    WorkSection(id: "jobs", title: "Running Jobs", total: 1, items: [jobItem]),
                    WorkSection(id: "needs_you", title: "Needs You", total: 2, items: [
                        // Duplicate objectID as live board question -> must be suppressed
                        WorkItem(id: "dup_q", title: "Duplicate ask", state: .needsYou, object: "obj_q1"),
                        // Distinct feed-only item -> must be kept
                        WorkItem(id: "feed_n1", title: "CI flake", state: .needsYou, status: "needs_you"),
                    ]),
                    WorkSection(id: "agents", title: "Agents", total: 2, items: [
                        // Duplicate objectID as live agent -> must be suppressed
                        WorkItem(id: "dup_a", title: "Duplicate omp", state: .idle, object: "obj_a1"),
                        // Distinct feed-only agent -> must be kept
                        WorkItem(id: "feed_a1", title: "remote-bot", state: .waiting, status: "waiting"),
                    ]),
                ]
            ),
        ])
    }

    @Test func fullWorkflowAndStaleGenerationRejection() {
        var state = WorkPanelState()
        #expect(!state.isOpen)
        #expect(state.focus == .none)
        #expect(state.checkInvariants().isEmpty)

        // Closing when already closed is a no-op
        #expect(state.handle(.close, now: Self.now).isEmpty)

        // Open starts feed runner with generation 1
        let openEffects = state.handle(.open, now: Self.now)
        #expect(state.phase == .open(generation: 1))
        #expect(openEffects.contains(.startFeedRunner(generation: 1)))
        #expect(openEffects.contains(.focusPanelView))
        #expect(state.checkInvariants().isEmpty)

        // Boards + stale generation ignored
        _ = state.handle(.boardsUpdated(Self.sampleBoards()), now: Self.now)
        _ = state.handle(.feedUpdated(generation: 99, snapshot: Self.sampleSnapshot()), now: Self.now)
        #expect(state.feedSnapshot.results.isEmpty)

        // Matching generation applied
        _ = state.handle(.feedUpdated(generation: 1, snapshot: Self.sampleSnapshot()), now: Self.now)
        #expect(state.feedSnapshot.results.count == 1)
        #expect(state.checkInvariants().isEmpty)

        // Initial highlight is first Needs You row
        #expect(state.highlightedKey == "needs:brd1:obj_q1")

        // Start answer -> recommended option selected -> toggle option 2 -> submit
        _ = state.handle(.startAnswer, now: Self.now)
        #expect(state.focus == .answering(key: "needs:brd1:obj_q1", option: "opt_a", note: ""))
        _ = state.handle(.pickOption(2), now: Self.now)
        #expect(state.focus == .answering(key: "needs:brd1:obj_q1", option: "opt_b", note: ""))
        _ = state.handle(.updateAnswerNote("ship canary"), now: Self.now)
        let answerEffects = state.handle(.submitAnswer, now: Self.now)
        #expect(answerEffects == [.answerQuestion(boardKey: "brd1", objectID: "obj_q1", option: "opt_b", note: "ship canary")])
        #expect(state.focus == .panel(highlightedKey: "needs:brd1:obj_q1", focusedButtonIndex: nil))

        // Move down to blocked terminal -> reply flow -> layered Esc unwind
        _ = state.handle(.moveHighlight(delta: 1), now: Self.now)
        #expect(state.highlightedKey == "needs:brd1:obj_t1")
        _ = state.handle(.startReply, now: Self.now)
        #expect(state.focus == .replying(key: "needs:brd1:obj_t1", text: ""))
        // Esc exits replying back to panel highlight without closing
        #expect(state.handle(.escape, now: Self.now).isEmpty)
        #expect(state.isOpen)
        #expect(state.focus == .panel(highlightedKey: "needs:brd1:obj_t1", focusedButtonIndex: nil))
        _ = state.handle(.startReply, now: Self.now)
        _ = state.handle(.updateReplyText("y"), now: Self.now)
        let replyEffects = state.handle(.submitReply, now: Self.now)
        #expect(replyEffects == [.sendReply(boardKey: "brd1", terminalID: "obj_t1", text: "y")])

        // Move to Running Jobs item -> stepButton -> Esc clears button first -> trigger one-shot action
        _ = state.handle(.moveHighlight(delta: 1), now: Self.now) // feed_n1
        _ = state.handle(.moveHighlight(delta: 1), now: Self.now) // j1
        #expect(state.highlightedKey == "item:sec:jobs:j1")
        _ = state.handle(.stepButton(backward: false), now: Self.now)
        #expect(state.focusedButtonIndex == 0)
        // Esc clears button focus before closing
        #expect(state.handle(.escape, now: Self.now).isEmpty)
        #expect(state.isOpen)
        #expect(state.focusedButtonIndex == nil)

        // Fold section with Left, unfold with Right
        _ = state.handle(.fold(true), now: Self.now)
        #expect(state.foldedSections.contains("sec:jobs"))
        #expect(state.highlightedKey == "head:sec:jobs")
        _ = state.handle(.fold(false), now: Self.now)
        #expect(!state.foldedSections.contains("sec:jobs"))
        #expect(state.highlightedKey == "item:sec:jobs:j1")

        // One-shot action guard rejects duplicate while pending
        let a1 = state.handle(.triggerAction(rowKey: "item:sec:jobs:j1", feed: ["jobs-feed", "--json"], command: ["stop-job", "j1"]), now: Self.now)
        guard case .runAction(let ticket, _, _, _) = a1.first else {
            Issue.record("Expected runAction effect")
            return
        }
        let a2 = state.handle(.triggerAction(rowKey: "item:sec:jobs:j1", feed: ["jobs-feed", "--json"], command: ["stop-job", "j1"]), now: Self.now)
        #expect(a2.isEmpty)
        // Wrong ticket ignored
        _ = state.handle(.actionCompleted(ticket: ticket + 99, rowKey: "item:sec:jobs:j1", result: .failure(WorkFeedError("stale"))), now: Self.now)
        #expect(state.pendingActions["item:sec:jobs:j1"] == ticket)
        // Matching error surfaces errorText
        _ = state.handle(.actionCompleted(ticket: ticket, rowKey: "item:sec:jobs:j1", result: .failure(WorkFeedError("boom"))), now: Self.now)
        #expect(state.pendingActions["item:sec:jobs:j1"] == nil)
        #expect(state.findRow(key: "item:sec:jobs:j1")?.errorText == "boom")
        // Next run clears error on success
        let a3 = state.handle(.triggerAction(rowKey: "item:sec:jobs:j1", feed: ["jobs-feed", "--json"], command: ["stop-job", "j1"]), now: Self.now)
        guard case .runAction(let ticket2, _, _, _) = a3.first else {
            Issue.record("Expected second runAction effect")
            return
        }
        _ = state.handle(.actionCompleted(ticket: ticket2, rowKey: "item:sec:jobs:j1", result: .success(())), now: Self.now)
        #expect(state.findRow(key: "item:sec:jobs:j1")?.errorText == nil)

        // Esc from panel focus closes and stops feed runner
        let closeEffects = state.handle(.escape, now: Self.now)
        #expect(!state.isOpen)
        #expect(state.focus == .none)
        #expect(closeEffects.contains(.stopFeedRunner))
        #expect(closeEffects.contains(.returnFocusToCanvas))

        // Reopen bumps generation to 2 and ignores generation 1 feed
        let reopenEffects = state.handle(.open, now: Self.now)
        #expect(reopenEffects.contains(.startFeedRunner(generation: 2)))
        let before = state.feedSnapshot
        _ = state.handle(.feedUpdated(generation: 1, snapshot: Self.sampleSnapshot(custom: false)), now: Self.now)
        #expect(state.feedSnapshot == before)
        #expect(state.checkInvariants().isEmpty)
    }

    @Test func mergeDedupsAndNoDuplicateIdleLabel() {
        var state = WorkPanelState()
        _ = state.handle(.open, now: Self.now)
        _ = state.handle(.boardsUpdated(Self.sampleBoards()), now: Self.now)
        _ = state.handle(.feedUpdated(generation: 1, snapshot: Self.sampleSnapshot()), now: Self.now)

        let needsRows = state.lines.compactMap { line -> WorkDisplayRow? in
            if case .row(let r) = line, r.sectionID == "needs_you" { return r }
            return nil
        }
        #expect(needsRows.count == 3) // q1, t1, feed_n1 (dup_q suppressed)
        #expect(!needsRows.contains { $0.title == "Duplicate ask" })

        let agentRows = state.lines.compactMap { line -> WorkDisplayRow? in
            if case .row(let r) = line, r.sectionID == "agents" { return r }
            return nil
        }
        #expect(agentRows.count == 3) // claude, omp, feed_a1 (dup_a suppressed)
        #expect(!agentRows.contains { $0.title == "Duplicate omp" })

        let ompRow = agentRows.first { $0.title == "omp" }
        #expect(ompRow != nil)
        #expect(ompRow?.rightText == "idle")
        #expect(ompRow?.subtitle == nil) // "idle" detail stripped so never "idle / idle"

        let claudeRow = agentRows.first { $0.title == "claude" }
        #expect(claudeRow?.subtitle == "Running tests")
        #expect(claudeRow?.rightText == "2m")

        // Duplicate item IDs in a feed still produce unique row keys
        let dupFeed = WorkFeedSnapshot(results: [
            WorkFeedResult(
                feed: WorkFeedSpec(run: ["dup"], every: 30),
                sections: [WorkSection(id: "dup", title: "Dup", total: 2, items: [
                    WorkItem(id: "same", title: "One"),
                    WorkItem(id: "same", title: "Two"),
                ])]
            ),
        ])
        _ = state.handle(.feedUpdated(generation: 1, snapshot: dupFeed), now: Self.now)
        let dupKeys = state.lines.compactMap { line -> String? in
            if case .row(let r) = line, r.sectionID == "sec:dup" { return r.key }
            return nil
        }
        #expect(dupKeys == ["item:sec:dup:same", "item:sec:dup:same#2"])
        #expect(state.checkInvariants().isEmpty)
    }

    @Test func deterministic500StepInvariantFuzz() {
        struct SplitMix64 {
            var state: UInt64
            mutating func next() -> UInt64 {
                state &+= 0x9E37_79B9_7F4A_7C15
                var z = state
                z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
                z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
                return z ^ (z >> 31)
            }
            mutating func int(_ upper: Int) -> Int {
                Int(next() % UInt64(upper))
            }
        }

        var rng = SplitMix64(state: 0x0550_DEAD_BEEF_2026)
        var state = WorkPanelState()
        let sectionIDs = ["needs_you", "sec:jobs", "agents", "pull_requests"]
        var pendingTickets: [(UInt64, String)] = []

        for step in 0..<500 {
            let event: WorkPanelEvent
            switch rng.int(22) {
            case 0: event = .open
            case 1: event = .close
            case 2: event = .toggle
            case 3: event = .focusPanel
            case 4: event = .blurPanel
            case 5: event = .setSide(rng.int(2) == 0 ? .left : .right)
            case 6: event = .setWidth(Double(rng.int(900) - 50))
            case 7: event = .boardsUpdated(rng.int(4) == 0 ? [] : Self.sampleBoards())
            case 8:
                let gen = rng.int(3) == 0 ? state.nextGeneration + 5 : (state.phase.generation ?? 0)
                event = .feedUpdated(generation: gen, snapshot: Self.sampleSnapshot(custom: rng.int(2) == 0))
            case 9: event = .toggleSectionFold(sectionIDs[rng.int(sectionIDs.count)])
            case 10: event = .moveHighlight(delta: rng.int(2) == 0 ? 1 : -1)
            case 11: event = .stepButton(backward: rng.int(2) == 0)
            case 12: event = .fold(rng.int(2) == 0)
            case 13: event = .activate
            case 14: event = .startAnswer
            case 15: event = .pickOption(rng.int(4))
            case 16: event = .submitAnswer
            case 17: event = .startReply
            case 18: event = .updateReplyText(rng.int(2) == 0 ? "ok" : "   ")
            case 19: event = .submitReply
            case 20:
                if let last = pendingTickets.popLast(), rng.int(2) == 0 {
                    event = .actionCompleted(ticket: last.0, rowKey: last.1, result: rng.int(2) == 0 ? .success(()) : .failure(WorkFeedError("err")))
                } else {
                    event = .triggerAction(rowKey: "item:sec:jobs:j1", feed: ["jobs-feed", "--json"], command: ["stop-job", "j1"])
                }
            default: event = .escape
            }

            let effects = state.handle(event, now: Self.now.addingTimeInterval(TimeInterval(step)))
            for effect in effects {
                if case .runAction(let ticket, let rowKey, _, _) = effect {
                    pendingTickets.append((ticket, rowKey))
                }
            }
            let violations = state.checkInvariants()
            #expect(violations.isEmpty, "Step \(step) event \(event) violated invariants: \(violations)")
        }
    }
}
