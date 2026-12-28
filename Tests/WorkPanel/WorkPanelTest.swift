import AppKit
@testable import CanvasCore

@testable import CanvasApp

@main
@MainActor
private enum WorkPanelTest {
    static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL \(message)\n".utf8))
            exit(1)
        }
    }

    static func keyEvent(window: NSWindow, keyCode: UInt16, chars: String = "", mods: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: mods,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: chars,
            charactersIgnoringModifiers: chars,
            isARepeat: false,
            keyCode: keyCode
        )!
    }

    static func generateThumbPNG(at url: URL) throws {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 260,
            pixelsHigh: 120,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let bg = NSGradient(starting: NSColor(calibratedRed: 0.11, green: 0.14, blue: 0.24, alpha: 1),
                            ending: NSColor(calibratedRed: 0.16, green: 0.28, blue: 0.42, alpha: 1))!
        bg.draw(in: NSRect(x: 0, y: 0, width: 260, height: 120), angle: 30)
        let path = NSBezierPath()
        path.lineWidth = 3
        path.move(to: NSPoint(x: 16, y: 20))
        path.curve(to: NSPoint(x: 130, y: 68), controlPoint1: NSPoint(x: 56, y: 26), controlPoint2: NSPoint(x: 90, y: 74))
        path.curve(to: NSPoint(x: 244, y: 102), controlPoint1: NSPoint(x: 170, y: 62), controlPoint2: NSPoint(x: 210, y: 96))
        NSColor(calibratedRed: 0.35, green: 0.78, blue: 1.0, alpha: 1).setStroke()
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let png = rep.representation(using: .png, properties: [:])!
        try png.write(to: url)
    }

    static func assertGeometry(_ panel: WorkPanel, label: String, expectedSectionCount: Int) {
        let cards = panel.sectionCardFrames()
        require(cards.count == expectedSectionCount, "\(label): expected \(expectedSectionCount) cards, got \(cards.count)")
        let expectedWidth = panel.panelWidth - 16
        for card in cards {
            require(abs(card.frame.width - expectedWidth) <= 1.5,
                    "\(label): card \(card.id) width \(card.frame.width) != expected \(expectedWidth)")
            require(abs(card.frame.minX - 8) <= 1.5,
                    "\(label): card \(card.id) minX \(card.frame.minX) != expected 8")
            require(abs(card.frame.midX - panel.panelWidth / 2) <= 1.5,
                    "\(label): card \(card.id) midX \(card.frame.midX) != expected center \(panel.panelWidth / 2)")
        }
        let headerBadge = panel.headerBadgeFrames()
        require(headerBadge.box.minX - headerBadge.title.maxX >= 5.5,
                "\(label): H badge gap \(headerBadge.box.minX - headerBadge.title.maxX)pt < 5.5pt")
        require(abs(headerBadge.box.midY - headerBadge.title.midY) <= 1.5,
                "\(label): H badge box midY \(headerBadge.box.midY) misaligned with title midY \(headerBadge.title.midY)")
        require(abs(headerBadge.label.midY - headerBadge.box.midY) <= 1.5,
                "\(label): H badge label midY \(headerBadge.label.midY) not centered in box midY \(headerBadge.box.midY)")
        require(abs(headerBadge.label.midX - headerBadge.box.midX) <= 1.5,
                "\(label): H badge label midX \(headerBadge.label.midX) not centered in box midX \(headerBadge.box.midX)")
        for i in 1..<cards.count {
            let gap = cards[i].frame.minY - cards[i - 1].frame.maxY
            require(gap >= 6 && gap <= 12,
                    "\(label): gap between \(cards[i - 1].id) and \(cards[i].id) was \(gap)pt (expected 6...12pt)")
        }
        for row in panel.rowFrames() {
            if let card = cards.first(where: { $0.id == row.sectionID }) {
                require(row.frame.width >= card.frame.width - 2,
                        "\(label): row \(row.key) width \(row.frame.width) < card \(card.frame.width)")
            }
        }
        require(panel.isOpaqueSurface(), "\(label): panel surface must be opaque")
    }

    static func main() async throws {
        let app = NSApplication.shared
        _ = app.setActivationPolicy(.accessory)
        app.finishLaunching()

        let home = URL(fileURLWithPath: ProcessInfo.processInfo.environment["EASL_HOME"]!)
        let thumbURL = home.appendingPathComponent("loss.png")
        try generateThumbPNG(at: thumbURL)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 680),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 680))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.systemPink.cgColor // proves opacity visually if bleed occurs
        window.contentView = host

        let panel = WorkPanel(frame: .zero, persistPreferences: false)
        panel.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            panel.topAnchor.constraint(equalTo: host.topAnchor),
            panel.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
        panel.dispatch(.setWidth(360))
        window.orderFrontRegardless()
        defer { window.close() }

        let now = Date()
        let q = WorkNeedsInput(
            key: "brd:q1",
            boardKey: "brd",
            boardTitle: "Main",
            isCurrentBoard: true,
            objectID: "obj_q1",
            title: "Ship 0.5.5?",
            message: "Ready to roll out WorkPanel fix?",
            reason: .question,
            options: [
                QuestionSpec.Option(id: "canary", label: "Canary", why: nil),
                QuestionSpec.Option(id: "full", label: "Full release", why: nil),
            ],
            recommendedOption: "canary",
            isQuestion: true
        )
        let blocked = WorkNeedsInput(
            key: "brd:t1",
            boardKey: "brd",
            boardTitle: "Main",
            isCurrentBoard: true,
            objectID: "obj_t1",
            title: "claude",
            message: "Waiting for approval: swift build",
            reason: .blocked,
            isBlockedTerminal: true
        )
        let omp = WorkAgentInput(
            key: "brd:a1",
            boardKey: "brd",
            boardTitle: "Main",
            isCurrentBoard: true,
            objectID: "obj_a1",
            title: "omp",
            state: .idle,
            detail: "idle"
        )
        let claude = WorkAgentInput(
            key: "brd:a2",
            boardKey: "brd",
            boardTitle: "Main",
            isCurrentBoard: true,
            objectID: "obj_a2",
            title: "claude",
            state: .working,
            detail: "Running WorkPanel tests",
            since: now.addingTimeInterval(-95)
        )
        let board = WorkBoardInput(boardKey: "brd", boardTitle: "Main", isCurrent: true, needsYou: [q, blocked], agents: [omp, claude])

        var answered: (String, ObjectID, String?, String?)?
        var closedCount = 0
        panel.onAnswerQuestion = { b, o, opt, note in answered = (b, o, opt, note) }
        panel.onClose = { closedCount += 1 }

        // Phase 1: Built-in PR fallback (matches the 0.5.4 screenshot scenario)
        panel.setOpen(true)
        panel.updateBoards([board])
        panel.receiveFeed(generation: 1, snapshot: WorkFeedSnapshot(results: [
            WorkFeedResult(
                feed: WorkFeedParser.builtInPullsFeed(),
                sections: [WorkSection(id: "pull_requests", title: "Pull Requests", total: 0, items: [])]
            ),
        ]))
        host.layoutSubtreeIfNeeded()
        assertGeometry(panel, label: "builtin-pr-unfolded", expectedSectionCount: 3)

        // Fold Needs You & Pull Requests (exact screenshot state with omp idle)
        panel.dispatch(.toggleSectionFold("needs_you"))
        panel.dispatch(.toggleSectionFold("pull_requests"))
        host.layoutSubtreeIfNeeded()
        assertGeometry(panel, label: "folded-with-agents", expectedSectionCount: 3)

        // Assert no agent row duplicates "idle"
        let ompRow = panel.state.lines.compactMap { line -> WorkDisplayRow? in
            if case .row(let r) = line, r.title == "omp" { return r }
            return nil
        }.first
        require(ompRow != nil, "omp row present")
        require(ompRow?.rightText == "idle" && ompRow?.subtitle == nil,
                "omp idle row must not duplicate 'idle' (subtitle=\(String(describing: ompRow?.subtitle)), right=\(String(describing: ompRow?.rightText)))")
        print("PASS Phase 1 built-in PR fallback & folded layout geometry")

        // Unfold back for full screenshot + keyboard nav verification
        panel.dispatch(.toggleSectionFold("needs_you"))
        panel.dispatch(.toggleSectionFold("pull_requests"))

        // Phase 2: Full custom Running Jobs feed + empty Pull Requests section
        let jobItem = WorkItem(
            id: "j1",
            title: "Train LoRA v4",
            state: .working,
            status: "running",
            detail: "epoch 3/5 · gpu0",
            at: now.addingTimeInterval(-42),
            progress: WorkProgress(done: 3, total: 5),
            image: thumbURL.path,
            steps: ["Loaded 12k samples", "Checkpoint saved at step 600"],
            actions: [WorkAction(id: "logs", label: "Logs", command: ["echo", "logs"])]
        )
        panel.receiveFeed(generation: 1, snapshot: WorkFeedSnapshot(results: [
            WorkFeedResult(
                feed: WorkFeedSpec(run: ["jobs-feed"], every: 30, isBuiltInPulls: false),
                sections: [
                    WorkSection(id: "running_jobs", title: "Running Jobs", total: 1, items: [jobItem]),
                    WorkSection(id: "pull_requests", title: "Pull Requests", total: 0, items: []),
                ]
            ),
        ]))
        // Expand job row so progress bar, steps, thumbnail, and actions render
        panel.dispatch(.clickRow("item:sec:running_jobs:j1"))
        try await Task.sleep(for: .milliseconds(150))
        host.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        assertGeometry(panel, label: "full-4-sections", expectedSectionCount: 4)
        print("PASS Phase 2 full 4-section geometry & opacity")

        // Optional screenshot proof
        if let outPath = ProcessInfo.processInfo.environment["EASL_WORKPANEL_SCREENSHOT"], !outPath.isEmpty {
            let bounds = panel.bounds
            let rep = panel.bitmapImageRepForCachingDisplay(in: bounds)!
            panel.cacheDisplay(in: bounds, to: rep)
            let png = rep.representation(using: .png, properties: [:])!
            try png.write(to: URL(fileURLWithPath: outPath))
            print("SAVED \(outPath)")
        }

        // Phase 3: Full AppKit keyDown navigation workflow
        window.makeFirstResponder(panel)
        panel.dispatch(.moveHighlight(delta: -10)) // land on first Needs You (q1)
        require(panel.state.highlightedKey == "needs:brd:q1", "expected highlight at q1")

        // ↓ -> blocked terminal, ↓ -> j1, ← -> folds sec:running_jobs, → -> unfolds sec:running_jobs
        panel.keyDown(with: keyEvent(window: window, keyCode: 125))
        require(panel.state.highlightedKey == "needs:brd:t1", "↓ moves to blocked terminal")
        panel.keyDown(with: keyEvent(window: window, keyCode: 125))
        require(panel.state.highlightedKey == "item:sec:running_jobs:j1", "↓ moves to job row")
        panel.keyDown(with: keyEvent(window: window, keyCode: 123))
        require(panel.state.foldedSections.contains("sec:running_jobs"), "← folds Running Jobs")
        require(panel.state.highlightedKey == "head:sec:running_jobs", "← highlights folded header")
        panel.keyDown(with: keyEvent(window: window, keyCode: 124))
        require(!panel.state.foldedSections.contains("sec:running_jobs"), "→ unfolds Running Jobs")

        // Tab focuses button 0 on job row; Esc clears button focus without closing
        panel.keyDown(with: keyEvent(window: window, keyCode: 48))
        require(panel.state.focusedButtonIndex == 0, "Tab focuses first button")
        panel.keyDown(with: keyEvent(window: window, keyCode: 53))
        require(panel.state.isOpen && panel.state.focusedButtonIndex == nil, "Esc clears button focus first")

        // Back up to q1: 'a' opens inline answer, '2' picks Full release, Return submits
        panel.dispatch(.moveHighlight(delta: -10))
        panel.keyDown(with: keyEvent(window: window, keyCode: 0, chars: "a"))
        guard case .answering("needs:brd:q1", "canary", "") = panel.state.focus else {
            require(false, "a should open inline answer on q1")
            return
        }
        panel.keyDown(with: keyEvent(window: window, keyCode: 19, chars: "2"))
        guard case .answering("needs:brd:q1", "full", "") = panel.state.focus else {
            require(false, "2 should pick second option")
            return
        }
        // Enter key submits? Note: when focus is .answering, Return via keyDown(.activate) is handled by state.
        // Submit directly via state's answer flow or Esc back; let's test Esc exits answering, then 'h' toggles close
        panel.keyDown(with: keyEvent(window: window, keyCode: 53))
        guard case .panel("needs:brd:q1", nil) = panel.state.focus else {
            require(false, "Esc should exit answering back to panel highlight")
            return
        }
        panel.keyDown(with: keyEvent(window: window, keyCode: 0, chars: "a"))
        panel.keyDown(with: keyEvent(window: window, keyCode: 19, chars: "2"))
        panel.keyDown(with: keyEvent(window: window, keyCode: 36, chars: "\r"))
        require(answered?.0 == "brd" && answered?.1 == "obj_q1" && answered?.2 == "full",
                "Return while answering submits selected option")

        // 'h' toggles closed
        panel.keyDown(with: keyEvent(window: window, keyCode: 4, chars: "h"))
        require(!panel.state.isOpen && closedCount == 1, "h closes panel and invokes onClose")
        print("PASS Phase 3 AppKit keyDown navigation workflow")

        // Phase 4: Smooth display-link zoom animation on CanvasView
        let boardRoot = home.appendingPathComponent("zoom-board")
        try FileManager.default.createDirectory(at: boardRoot, withIntermediateDirectories: true)
        let canvasBoard = Board(id: "brd_zoom_anim", root: boardRoot)
        let canvas = CanvasView(board: canvasBoard, viewport: nil)
        let zoomWindow = NSWindow(
            contentRect: NSRect(x: 40, y: 40, width: 900, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        zoomWindow.isReleasedWhenClosed = false
        zoomWindow.contentView = canvas
        zoomWindow.orderFrontRegardless()
        defer { zoomWindow.close() }
        try await Task.sleep(for: .milliseconds(50))

        let startZoom = canvas.magnification
        let targetOut = Layout.zoomStep(from: startZoom, in: false, limits: canvas.minMagnification...canvas.maxMagnification)
        var samples: [CGFloat] = [startZoom]
        canvas.zoomStep(in: false)
        require(abs(canvas.targetMagnification - targetOut) < 0.001,
                "zoomStep immediately commits targetMagnification \(canvas.targetMagnification) != \(targetOut)")
        for _ in 0..<18 {
            try await Task.sleep(for: .milliseconds(20))
            samples.append(canvas.magnification)
        }
        require(abs(canvas.magnification - targetOut) < 0.01,
                "zoomStep settled at \(canvas.magnification), expected \(targetOut)")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, zoomWindow.occlusionState.contains(.visible) {
            let distinct = Set(samples.map { Int(($0 * 1000).rounded()) })
            require(distinct.count >= 3, "expected smooth intermediate zoom frames, got \(samples)")
        }

        // Rapid back-to-back steps chain cleanly without dropping the second step
        let step1 = Layout.zoomStep(from: canvas.targetMagnification, in: false, limits: canvas.minMagnification...canvas.maxMagnification)
        let step2 = Layout.zoomStep(from: step1, in: false, limits: canvas.minMagnification...canvas.maxMagnification)
        canvas.zoomStep(in: false)
        canvas.zoomStep(in: false)
        require(abs(canvas.targetMagnification - step2) < 0.001,
                "rapid zoomStep x2 target \(canvas.targetMagnification) != \(step2)")
        try await Task.sleep(for: .milliseconds(400))
        require(abs(canvas.magnification - step2) < 0.01,
                "rapid zoomStep x2 settled at \(canvas.magnification), expected \(step2)")
        print("PASS Phase 4 smooth zoom animation and rapid chaining (samples=\(samples.count))")
    }
}
