import Darwin
import Foundation
import Testing
@testable import CanvasCore

@Suite("WorkFeed v1 protocol")
struct WorkFeedTests {
    @Test func parseConfigEmptyFallsBackToPulls() throws {
        let feeds = try WorkFeedParser.parseConfig(Data("   \n".utf8))
        #expect(feeds.count == 1)
        #expect(feeds[0].isBuiltInPulls)
        #expect(feeds[0].run.first == "gh")
        #expect(feeds[0].every == 60)
    }

    @Test func parseConfigClampsIntervalAndDedups() throws {
        let raw = """
        {
          "feeds": [
            { "run": ["my-jobs", "--json"], "every": 2 },
            { "run": ["my-jobs", "--json"], "every": 30 },
            { "run": ["other"], "every": 45 }
          ]
        }
        """
        let feeds = try WorkFeedParser.parseConfig(Data(raw.utf8))
        #expect(feeds.count == 2)
        #expect(feeds[0].every == 10)
        #expect(feeds[0].run == ["my-jobs", "--json"])
        #expect(feeds[1].every == 45)
        #expect(!feeds[0].isBuiltInPulls)
    }

    @Test func parseConfigRejectsInvalidJSONAndMax16Feeds() throws {
        #expect(throws: WorkFeedError.self) {
            _ = try WorkFeedParser.parseConfig(Data("{bad".utf8))
        }
        #expect(throws: WorkFeedError.self) {
            _ = try WorkFeedParser.parseConfig(Data(#"{"feeds":[{"run":[""]}]}"#.utf8))
        }
        let entries = (0..<20).map { #"{"run":["cmd-\#($0)"],"every":15}"# }.joined(separator: ",")
        let feeds = try WorkFeedParser.parseConfig(Data(#"{"feeds":[\#(entries)]}"#.utf8))
        #expect(feeds.count == WorkFeedLimits.maxFeeds)
    }

    @Test func parseSectionsSanitizesFieldsAndCapsRowsAndDepth() throws {
        let longTitle = String(repeating: "a", count: 600) + "\\u0007!"
        let raw = """
        {
          "version": 1,
          "root": "/abs/root",
          "sections": [
            {
              "id": "jobs",
              "title": "",
              "items": [
                {
                  "id": "j1",
                  "title": "\(longTitle)",
                  "state": "unknown_future_state",
                  "url": "javascript:alert(1)",
                  "image": "plots/loss.png",
                  "video": "../escape.mp4",
                  "progress": { "done": 3, "total": 5 },
                  "steps": ["step\\n1", "step 2"],
                  "actions": [{ "label": "Retry", "command": ["retry", "j1"] }],
                  "items": [
                    { "id": "d1", "title": "d1", "items": [
                      { "id": "d2", "title": "d2", "items": [
                        { "id": "d3", "title": "d3", "items": [
                          { "id": "d4", "title": "d4" }
                        ]}
                      ]}
                    ]}
                  ]
                }
              ]
            }
          ]
        }
        """
        let sections = try WorkFeedParser.parseSections(Data(raw.utf8), home: "/Users/test", boardRoot: "/board")
        #expect(sections.count == 1)
        #expect(sections[0].title == "jobs")
        let item = try #require(sections[0].items.first)
        #expect(item.title.count == WorkFeedLimits.maxTextLength)
        #expect(!item.title.contains("\u{07}"))
        #expect(item.state == .idle)
        #expect(item.url == nil)
        #expect(item.image == "/abs/root/plots/loss.png")
        #expect(item.video == nil)
        #expect(item.progress == WorkProgress(done: 3, total: 5))
        #expect(item.steps[0] == "step 1")
        // Depth 3: d1 (2) -> d2 (1) -> d3 (0) has d4 cleared
        let d3 = item.items[0].items[0].items[0]
        #expect(d3.items.isEmpty)
    }

    @Test func parseSectionsRejectsNewerVersion() {
        #expect(throws: WorkFeedError.self) {
            _ = try WorkFeedParser.parseSections(Data(#"{"version":2,"sections":[]}"#.utf8), home: nil, boardRoot: nil)
        }
    }

    @Test func mediaPathResolution() {
        #expect(WorkMediaPath.resolve("/tmp/a.png", kind: .image, root: "/r", home: "/h") == "/tmp/a.png")
        #expect(WorkMediaPath.resolve("~/pics/b.webp", kind: .image, root: "/r", home: "/h") == "/h/pics/b.webp")
        #expect(WorkMediaPath.resolve("sub/c.mp4", kind: .video, root: "/r/", home: "/h") == "/r/sub/c.mp4")
        #expect(WorkMediaPath.resolve("../secret.png", kind: .image, root: "/r", home: "/h") == nil)
        #expect(WorkMediaPath.resolve("file:///tmp/a.png", kind: .image, root: "/r", home: "/h") == nil)
        #expect(WorkMediaPath.resolve("https://example.com/a.png", kind: .image, root: "/r", home: "/h") == nil)
        #expect(WorkMediaPath.resolve("script.sh", kind: .image, root: "/r", home: "/h") == nil)
        #expect(WorkMediaPath.resolve("clip.mp4", kind: .image, root: "/r", home: "/h") == nil)
    }

    @Test func workStateOrdering() {
        let sorted = [WorkState.idle, .done, .ready, .waiting, .working, .failed, .needsYou].sorted()
        #expect(sorted == [.needsYou, .failed, .working, .waiting, .ready, .done, .idle])
    }

    @Test func parsePullRequestsOutput() throws {
        let json = """
        {
          "data": {
            "viewer": {
              "pullRequests": {
                "totalCount": 2,
                "nodes": [
                  {
                    "number": 7,
                    "title": "Work panel",
                    "url": "https://github.com/afowic/easl/pull/7",
                    "isDraft": false,
                    "updatedAt": "2026-12-27T21:00:00Z",
                    "reviewDecision": null,
                    "mergeable": "MERGEABLE",
                    "repository": { "nameWithOwner": "afowic/easl" },
                    "commits": { "nodes": [{ "commit": { "statusCheckRollup": { "state": "PENDING" } } }] }
                  },
                  {
                    "number": 6,
                    "title": "Fix regressions",
                    "url": "https://github.com/afowic/easl/pull/6",
                    "isDraft": false,
                    "updatedAt": "2026-12-27T20:00:00Z",
                    "reviewDecision": "APPROVED",
                    "mergeable": "MERGEABLE",
                    "repository": { "nameWithOwner": "afowic/easl" },
                    "commits": { "nodes": [{ "commit": { "statusCheckRollup": { "state": "SUCCESS" } } }] }
                  }
                ]
              }
            }
          }
        }
        """
        let sections = try WorkFeedParser.parsePullRequestsOutput(Data(json.utf8))
        #expect(sections.count == 1)
        #expect(sections[0].id == "pull_requests")
        #expect(sections[0].total == 2)
        #expect(sections[0].items[0].state == .working)
        #expect(sections[0].items[0].status == "checks running")
        #expect(sections[0].items[1].state == .ready)
        #expect(sections[0].items[1].status == "approved")
    }
}

@MainActor
private final class FeedCapture {
    var events: [(UInt64, WorkFeedSnapshot)] = []
}

@Suite("WorkFeedRunner live execution")
struct WorkFeedRunnerLiveTests {
    private static func makeTempHome() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("easl-workfeed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".config/easl"), withIntermediateDirectories: true)
        return dir
    }

    private static func writeScript(_ path: URL, body: String) throws {
        try Data(body.utf8).write(to: path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
    }

    private static func waitUntil(timeout: TimeInterval = 5, _ predicate: @escaping @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await MainActor.run(body: predicate) { return true }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return await MainActor.run(body: predicate)
    }

    private static func processExists(_ pid: pid_t) -> Bool {
        if pid <= 0 { return false }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    @Test func realWorkJsonScriptActionAndReopen() async throws {
        let home = try Self.makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let counterFile = home.appendingPathComponent("action-count.txt")
        let pollFile = home.appendingPathComponent("poll-count.txt")
        let imgFile = home.appendingPathComponent("plots/loss.png")
        try FileManager.default.createDirectory(at: imgFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: imgFile)

        let feedScript = home.appendingPathComponent("feed.sh")
        let actionScript = home.appendingPathComponent("action.sh")
        try Self.writeScript(feedScript, body: """
        #!/bin/sh
        n=0
        [ -f "\(pollFile.path)" ] && n=$(cat "\(pollFile.path)")
        n=$((n + 1))
        printf '%s' "$n" > "\(pollFile.path)"
        cat <<EOF
        {
          "version": 1,
          "root": "\(home.path)",
          "sections": [
            {
              "id": "jobs",
              "title": "Running Jobs",
              "items": [
                {
                  "id": "j1",
                  "title": "Eval #$n",
                  "state": "working",
                  "progress": { "done": 3, "total": 5 },
                  "image": "plots/loss.png",
                  "steps": ["Load", "Eval"],
                  "actions": [{ "label": "Bump", "command": ["\(actionScript.path)"] }]
                }
              ]
            }
          ]
        }
        EOF
        """)
        try Self.writeScript(actionScript, body: """
        #!/bin/sh
        n=0
        [ -f "\(counterFile.path)" ] && n=$(cat "\(counterFile.path)")
        n=$((n + 1))
        printf '%s' "$n" > "\(counterFile.path)"
        """)

        let config = #"{"feeds":[{"run":["\#(feedScript.path)"],"every":60}]}"#
        try Data(config.utf8).write(to: home.appendingPathComponent(".config/easl/work.json"))

        let capture = await MainActor.run { FeedCapture() }
        let runner = WorkFeedRunner(
            remoteHost: nil,
            boardRoot: home.path,
            homeOverride: home.path,
            commandTimeout: 3,
            configPollInterval: 10
        ) { gen, snap in
            capture.events.append((gen, snap))
        }

        await runner.start(generation: 1)
        let gotFirst = await Self.waitUntil {
            capture.events.contains { gen, snap in
                gen == 1 && snap.results.first?.sections.first?.items.first?.title == "Eval #1"
            }
        }
        #expect(gotFirst)

        let snap1 = await MainActor.run { capture.events.last?.1 }
        let item = try #require(snap1?.results.first?.sections.first?.items.first)
        #expect(item.progress == WorkProgress(done: 3, total: 5))
        #expect(item.steps == ["Load", "Eval"])
        #expect(item.image == imgFile.path)
        #expect(item.actions.count == 1)

        // Run action once and verify counter == "1" and fresh re-poll emitted "Eval #2"
        let res = await runner.runAction(feed: [feedScript.path], command: [actionScript.path])
        guard case .success = res else {
            Issue.record("Expected action success, got \(res)")
            return
        }
        let countText = try String(contentsOf: counterFile, encoding: .utf8)
        #expect(countText == "1")
        let gotRepoll = await Self.waitUntil {
            capture.events.contains { gen, snap in
                gen == 1 && snap.results.first?.sections.first?.items.first?.title == "Eval #2"
            }
        }
        #expect(gotRepoll)

        // Stop emits nothing more; reopen starts generation 2 and re-polls immediately ("Eval #3")
        await runner.stop()
        let countAfterStop = await MainActor.run { capture.events.count }
        try await Task.sleep(for: .milliseconds(350))
        let countLater = await MainActor.run { capture.events.count }
        #expect(countAfterStop == countLater)

        await runner.start(generation: 2)
        let gotGen2 = await Self.waitUntil {
            capture.events.contains { gen, snap in
                gen == 2 && snap.results.first?.sections.first?.items.first?.title == "Eval #3"
            }
        }
        #expect(gotGen2)
        await runner.stop()
    }

    @Test func timeoutKillsChildProcessGroup() async throws {
        let home = try Self.makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let pidFile = home.appendingPathComponent("child.pid")
        let hangScript = home.appendingPathComponent("hang.sh")
        try Self.writeScript(hangScript, body: """
        #!/bin/sh
        sleep 30 &
        echo $! > "\(pidFile.path)"
        wait
        """)

        let runner = WorkFeedRunner(
            remoteHost: nil,
            boardRoot: home.path,
            homeOverride: home.path,
            commandTimeout: 0.4,
            configPollInterval: 10
        ) { _, _ in }

        let res = await runner.runAction(feed: [], command: [hangScript.path])
        guard case .failure(let err) = res else {
            Issue.record("Expected timeout error")
            return
        }
        #expect(err.message.contains("Timed out"))

        let rawPID = try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let childPID = try #require(pid_t(rawPID))
        // Allow kernel brief moment to reap killed child
        let dead = await Self.waitUntil(timeout: 2) { !Self.processExists(childPID) }
        #expect(dead, "Child process \(childPID) should have been killed on timeout")
    }

    @Test func stopKillsInFlightChildAndEmitsZeroPostStopUpdates() async throws {
        let home = try Self.makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let pidFile = home.appendingPathComponent("inflight.pid")
        let slowFeed = home.appendingPathComponent("slow-feed.sh")
        try Self.writeScript(slowFeed, body: """
        #!/bin/sh
        sleep 30 &
        echo $! > "\(pidFile.path)"
        wait
        """)
        let config = #"{"feeds":[{"run":["\#(slowFeed.path)"],"every":60}]}"#
        try Data(config.utf8).write(to: home.appendingPathComponent(".config/easl/work.json"))

        let capture = await MainActor.run { FeedCapture() }
        let runner = WorkFeedRunner(
            remoteHost: nil,
            boardRoot: home.path,
            homeOverride: home.path,
            commandTimeout: 10,
            configPollInterval: 10
        ) { gen, snap in
            capture.events.append((gen, snap))
        }

        await runner.start(generation: 1)
        let spawned = await Self.waitUntil(timeout: 5) {
            FileManager.default.fileExists(atPath: pidFile.path)
        }
        #expect(spawned)
        let rawPID = try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let childPID = try #require(pid_t(rawPID))

        await runner.stop()
        let countAtStop = await MainActor.run { capture.events.count }
        let dead = await Self.waitUntil(timeout: 2) { !Self.processExists(childPID) }
        #expect(dead, "In-flight child \(childPID) should have been killed on stop()")

        try await Task.sleep(for: .milliseconds(350))
        let countAfterWait = await MainActor.run { capture.events.count }
        #expect(countAtStop == countAfterWait)
    }
}
