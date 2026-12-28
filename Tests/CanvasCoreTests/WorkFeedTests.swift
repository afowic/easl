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
