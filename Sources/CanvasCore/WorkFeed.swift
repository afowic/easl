import Darwin
import Foundation

// MARK: - Work Panel v1 Protocol Models

public enum WorkState: String, Codable, Sendable, Equatable, Comparable, CaseIterable {
    case needsYou = "needs_you"
    case failed
    case working
    case waiting
    case ready
    case done
    case idle

    private var rank: Int {
        switch self {
        case .needsYou: 0
        case .failed: 1
        case .working: 2
        case .waiting: 3
        case .ready: 4
        case .done: 5
        case .idle: 6
        }
    }

    public static func < (lhs: WorkState, rhs: WorkState) -> Bool {
        lhs.rank < rhs.rank
    }

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = WorkState(rawValue: raw) ?? .idle
    }
}

public struct WorkProgress: Codable, Sendable, Equatable {
    public var done: Int
    public var total: Int

    public init(done: Int, total: Int) {
        self.done = max(0, done)
        self.total = max(0, total)
    }
}

public struct WorkAction: Codable, Sendable, Equatable {
    public var id: String?
    public var label: String
    public var command: [String]

    public init(id: String? = nil, label: String, command: [String]) {
        self.id = id
        self.label = label
        self.command = command
    }

    private enum CodingKeys: String, CodingKey { case id, label, command }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id)
        label = try c.decode(String.self, forKey: .label)
        let argv = try c.decode([String].self, forKey: .command)
        guard let first = argv.first, !first.isEmpty, !argv.contains(where: { $0.contains("\0") }) else {
            throw DecodingError.dataCorruptedError(forKey: .command, in: c, debugDescription: "a command names no program")
        }
        command = argv
    }
}

public struct WorkItem: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var state: WorkState
    public var status: String?
    public var detail: String?
    public var project: String?
    public var at: Date?
    public var progress: WorkProgress?
    public var url: String?
    public var object: String?
    public var image: String?
    public var video: String?
    public var copy: String?
    public var steps: [String]
    public var actions: [WorkAction]
    public var items: [WorkItem]

    public init(
        id: String,
        title: String,
        state: WorkState = .idle,
        status: String? = nil,
        detail: String? = nil,
        project: String? = nil,
        at: Date? = nil,
        progress: WorkProgress? = nil,
        url: String? = nil,
        object: String? = nil,
        image: String? = nil,
        video: String? = nil,
        copy: String? = nil,
        steps: [String] = [],
        actions: [WorkAction] = [],
        items: [WorkItem] = []
    ) {
        self.id = id
        self.title = title
        self.state = state
        self.status = status
        self.detail = detail
        self.project = project
        self.at = at
        self.progress = progress
        self.url = url
        self.object = object
        self.image = image
        self.video = video
        self.copy = copy
        self.steps = steps
        self.actions = actions
        self.items = items
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, state, status, detail, project, at, progress, url, object, image, video, copy, steps, actions, items
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        state = try c.decodeIfPresent(WorkState.self, forKey: .state) ?? .idle
        status = try c.decodeIfPresent(String.self, forKey: .status)
        detail = try c.decodeIfPresent(String.self, forKey: .detail)
        project = try c.decodeIfPresent(String.self, forKey: .project)
        at = (try c.decodeIfPresent(String.self, forKey: .at)).flatMap(WorkFeedParser.parseRFC3339)
        progress = try c.decodeIfPresent(WorkProgress.self, forKey: .progress)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        object = try c.decodeIfPresent(String.self, forKey: .object)
        image = try c.decodeIfPresent(String.self, forKey: .image)
        video = try c.decodeIfPresent(String.self, forKey: .video)
        copy = try c.decodeIfPresent(String.self, forKey: .copy)
        steps = try c.decodeIfPresent([String].self, forKey: .steps) ?? []
        actions = try c.decodeIfPresent([WorkAction].self, forKey: .actions) ?? []
        items = try c.decodeIfPresent([WorkItem].self, forKey: .items) ?? []
    }
}

public struct WorkSection: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var total: Int
    public var asOf: Date?
    public var error: String?
    public var items: [WorkItem]

    public init(id: String, title: String = "", total: Int = 0, asOf: Date? = nil, error: String? = nil, items: [WorkItem] = []) {
        self.id = id
        self.title = title
        self.total = total
        self.asOf = asOf
        self.error = error
        self.items = items
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, total, asOf, error, items
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? 0
        asOf = (try c.decodeIfPresent(String.self, forKey: .asOf)).flatMap(WorkFeedParser.parseRFC3339)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        items = try c.decodeIfPresent([WorkItem].self, forKey: .items) ?? []
    }
}

public struct WorkFeedSpec: Sendable, Equatable {
    public var run: [String]
    public var every: Int
    public var isBuiltInPulls: Bool

    public init(run: [String], every: Int = 60, isBuiltInPulls: Bool = false) {
        self.run = run
        self.every = max(WorkFeedLimits.minIntervalSeconds, every)
        self.isBuiltInPulls = isBuiltInPulls
    }
}

public struct WorkFeedResult: Sendable, Equatable {
    public var feed: WorkFeedSpec
    public var sections: [WorkSection]
    public var error: String?
    public var readAt: Date?

    public init(feed: WorkFeedSpec, sections: [WorkSection] = [], error: String? = nil, readAt: Date? = nil) {
        self.feed = feed
        self.sections = sections
        self.error = error
        self.readAt = readAt
    }
}

public struct WorkFeedSnapshot: Sendable, Equatable {
    public var results: [WorkFeedResult]
    public var configError: String?
    public var hostHome: String?

    public init(results: [WorkFeedResult] = [], configError: String? = nil, hostHome: String? = nil) {
        self.results = results
        self.configError = configError
        self.hostHome = hostHome
    }
}

public struct WorkFeedError: Error, Sendable, Equatable, CustomStringConvertible {
    public let message: String
    public var description: String { message }
    public init(_ message: String) { self.message = message }
}

public enum WorkFeedLimits {
    public static let commandTimeoutSeconds: TimeInterval = 20
    public static let loginTimeoutSeconds: TimeInterval = 5
    public static let configPollSeconds: TimeInterval = 10
    public static let minIntervalSeconds = 10
    public static let maxOutputBytes = 1 << 20
    public static let maxRowsPerSection = 200
    public static let maxTextLength = 500
    public static let maxFeeds = 16
    public static let maxDepth = 3
    public static let pullsQuery = "query{viewer{pullRequests(states:OPEN,first:100,orderBy:{field:UPDATED_AT,direction:DESC}){totalCount nodes{number title url isDraft updatedAt reviewDecision mergeable repository{nameWithOwner} commits(last:1){nodes{commit{statusCheckRollup{state}}}}}}}}"
}

// MARK: - Media Path Resolution

public enum WorkMediaPath {
    public enum Kind: Sendable {
        case image
        case video
    }

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "tif", "tiff", "heic"]
    private static let videoExtensions: Set<String> = ["mp4", "m4v", "mov"]

    public static func resolve(_ raw: String, kind: Kind, root: String?, home: String?) -> String? {
        guard !raw.isEmpty, !hasControlChars(raw) else { return nil }
        let ext = (raw as NSString).pathExtension.lowercased()
        let allowed = kind == .image ? imageExtensions : videoExtensions
        guard allowed.contains(ext) else { return nil }

        if raw.hasPrefix("/") {
            return raw
        }
        if raw.contains("://") || raw.lowercased().hasPrefix("file:") {
            return nil
        }

        let baseFolder: String?
        let relative: String
        if raw.hasPrefix("~/") {
            guard let home, !home.isEmpty else { return nil }
            baseFolder = home
            relative = String(raw.dropFirst(2))
        } else {
            baseFolder = root
            relative = raw
        }

        var parts: [String] = []
        for component in relative.split(separator: "/", omittingEmptySubsequences: false) {
            switch component {
            case "", ".":
                continue
            case "..":
                guard !parts.isEmpty else { return nil }
                parts.removeLast()
            default:
                parts.append(String(component))
            }
        }
        let joined = parts.joined(separator: "/")
        guard !joined.isEmpty else { return nil }
        if let baseFolder, !baseFolder.isEmpty {
            let trimmed = baseFolder.hasSuffix("/") ? String(baseFolder.dropLast()) : baseFolder
            return trimmed + "/" + joined
        }
        return joined
    }

    static func hasControlChars(_ string: String) -> Bool {
        string.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}

// MARK: - Parser & Sanitizer

public enum WorkFeedParser {
    private struct ConfigDTO: Decodable {
        struct FeedDTO: Decodable {
            let run: [String]
            let every: Int?
        }
        let feeds: [FeedDTO]?
    }

    private struct OutputDTO: Decodable {
        let version: Int
        let root: String?
        let sections: [WorkSection]
    }

    public static func builtInPullsFeed() -> WorkFeedSpec {
        WorkFeedSpec(
            run: ["gh", "api", "graphql", "-f", "query=\(WorkFeedLimits.pullsQuery)"],
            every: 60,
            isBuiltInPulls: true
        )
    }

    public static func parseConfig(_ data: Data) throws -> [WorkFeedSpec] {
        let trimmed = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let rawFeeds: [ConfigDTO.FeedDTO]
        if trimmed.isEmpty {
            rawFeeds = []
        } else {
            let dto: ConfigDTO
            do {
                dto = try JSONDecoder().decode(ConfigDTO.self, from: data)
            } catch {
                throw WorkFeedError("work.json: \(error.localizedDescription)")
            }
            rawFeeds = dto.feeds ?? []
        }

        var feeds: [WorkFeedSpec] = []
        for entry in rawFeeds {
            guard let first = entry.run.first, !first.isEmpty, !entry.run.contains(where: { $0.contains("\0") }) else {
                throw WorkFeedError("work.json: a command names no program")
            }
            let spec = WorkFeedSpec(run: entry.run, every: entry.every ?? 60, isBuiltInPulls: false)
            if feeds.count < WorkFeedLimits.maxFeeds && !feeds.contains(where: { $0.run == spec.run }) {
                feeds.append(spec)
            }
        }
        if feeds.isEmpty {
            feeds.append(builtInPullsFeed())
        }
        return feeds
    }

    public static func parseSections(_ data: Data, home: String?, boardRoot: String?) throws -> [WorkSection] {
        let output: OutputDTO
        do {
            output = try JSONDecoder().decode(OutputDTO.self, from: data)
        } catch {
            throw WorkFeedError("Not readable: \(error.localizedDescription)")
        }
        guard output.version == 1 else {
            throw WorkFeedError("Version \(output.version) is newer than this app")
        }
        let validOutputRoot = output.root.flatMap { root in
            root.hasPrefix("/") && !WorkMediaPath.hasControlChars(root) ? root : nil
        }
        let effectiveRoot = validOutputRoot ?? boardRoot
        var sections = output.sections
        for idx in sections.indices {
            var budget = WorkFeedLimits.maxRowsPerSection
            let leaves = tidy(&sections[idx].items, budget: &budget, depth: WorkFeedLimits.maxDepth, root: effectiveRoot, home: home)
            sections[idx].total = max(sections[idx].total, leaves)
            let cleanedTitle = oneLine(sections[idx].title)
            sections[idx].title = cleanedTitle.isEmpty ? oneLine(sections[idx].id) : cleanedTitle
            if let err = sections[idx].error {
                let c = oneLine(err)
                sections[idx].error = c.isEmpty ? nil : c
            }
        }
        return sections
    }

    public static func parsePullRequestsOutput(_ data: Data) throws -> [WorkSection] {
        struct Response: Decodable {
            struct DataBody: Decodable {
                struct Viewer: Decodable {
                    struct Connection: Decodable {
                        let totalCount: Int
                        let nodes: [PRNode]
                    }
                    let pullRequests: Connection
                }
                let viewer: Viewer
            }
            struct PRNode: Decodable {
                struct Repo: Decodable { let nameWithOwner: String }
                struct Commits: Decodable {
                    struct Node: Decodable {
                        struct Commit: Decodable {
                            struct Rollup: Decodable { let state: String? }
                            let statusCheckRollup: Rollup?
                        }
                        let commit: Commit
                    }
                    let nodes: [Node]
                }
                let number: Int
                let title: String
                let url: String
                let isDraft: Bool
                let updatedAt: String
                let reviewDecision: String?
                let mergeable: String?
                let repository: Repo
                let commits: Commits
            }
            let data: DataBody
        }

        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw WorkFeedError("gh pull requests: \(error.localizedDescription)")
        }

        let conn = response.data.viewer.pullRequests
        let items: [WorkItem] = conn.nodes.map { node in
            let rollup = node.commits.nodes.first?.commit.statusCheckRollup?.state
            let state: WorkState
            let statusText: String?
            if node.isDraft {
                state = .idle
                statusText = "draft"
            } else if rollup == "FAILURE" || rollup == "ERROR" {
                state = .failed
                statusText = "checks failed"
            } else if node.mergeable == "CONFLICTING" {
                state = .needsYou
                statusText = "conflicts"
            } else if node.reviewDecision == "CHANGES_REQUESTED" {
                state = .needsYou
                statusText = "changes requested"
            } else if rollup == "PENDING" || rollup == "EXPECTED" {
                state = .working
                statusText = "checks running"
            } else if node.reviewDecision == "APPROVED" {
                state = .ready
                statusText = "approved"
            } else if rollup == "SUCCESS" {
                state = .ready
                statusText = "checks passed"
            } else {
                state = .waiting
                statusText = "open"
            }
            return WorkItem(
                id: "pr:\(node.repository.nameWithOwner)#\(node.number)",
                title: oneLine("#\(node.number) \(node.title)"),
                state: state,
                status: statusText,
                detail: node.repository.nameWithOwner,
                project: node.repository.nameWithOwner.split(separator: "/").last.map(String.init),
                at: parseRFC3339(node.updatedAt),
                url: validWebURL(node.url)
            )
        }
        return [WorkSection(id: "pull_requests", title: "Pull requests", total: conn.totalCount, asOf: Date(), items: items)]
    }

    static func parseRFC3339(_ raw: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: raw) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }

    static func oneLine(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > WorkFeedLimits.maxTextLength || WorkMediaPath.hasControlChars(trimmed) else {
            return trimmed
        }
        var out = String()
        out.reserveCapacity(min(trimmed.count, WorkFeedLimits.maxTextLength))
        for scalar in trimmed.unicodeScalars {
            if out.count >= WorkFeedLimits.maxTextLength { break }
            if CharacterSet.controlCharacters.contains(scalar) {
                out.append(" ")
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    private static func validWebURL(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("https://") || trimmed.hasPrefix("http://") else { return nil }
        return WorkMediaPath.hasControlChars(trimmed) ? nil : trimmed
    }

    private static func tidy(_ items: inout [WorkItem], budget: inout Int, depth: Int, root: String?, home: String?) -> Int {
        var leaves = 0
        var kept: [WorkItem] = []
        kept.reserveCapacity(min(items.count, max(0, budget)))
        for var item in items {
            let keep = budget > 0
            if keep { budget -= 1 }
            item.title = oneLine(item.title)
            item.status = item.status.map(oneLine).flatMap { $0.isEmpty ? nil : $0 }
            item.detail = item.detail.map(oneLine).flatMap { $0.isEmpty ? nil : $0 }
            item.project = item.project.map(oneLine).flatMap { $0.isEmpty ? nil : $0 }
            if item.steps.count > WorkFeedLimits.maxRowsPerSection {
                item.steps = Array(item.steps.prefix(WorkFeedLimits.maxRowsPerSection))
            }
            item.steps = item.steps.map(oneLine)
            for aIdx in item.actions.indices {
                item.actions[aIdx].label = oneLine(item.actions[aIdx].label)
            }
            item.image = item.image.flatMap { WorkMediaPath.resolve($0, kind: .image, root: root, home: home) }
            item.video = item.video.flatMap { WorkMediaPath.resolve($0, kind: .video, root: root, home: home) }
            item.url = validWebURL(item.url)
            if item.items.isEmpty {
                leaves += 1
            } else if depth <= 0 {
                leaves += item.items.count
                item.items = []
            } else {
                leaves += tidy(&item.items, budget: &budget, depth: depth - 1, root: root, home: home)
            }
            if keep { kept.append(item) }
        }
        items = kept
        return leaves
    }
}

// MARK: - Host Feed Runner

public actor WorkFeedRunner {
    private let remoteHost: RemoteHost?
    private let boardRoot: String?
    private let homeOverride: String?
    private let commandTimeout: TimeInterval
    private let configPollInterval: TimeInterval
    private let onUpdate: @MainActor (UInt64, WorkFeedSnapshot) -> Void

    private var running = false
    private var generation: UInt64 = 0
    private var loopTask: Task<Void, Never>?
    private var loginPath: String?
    private var hostHome: String?
    private var feeds: [WorkFeedSpec] = []
    private var results: [WorkFeedResult] = []
    private var lastConfigRead: Date = .distantPast
    private var lastFeedRead: [[String]: Date] = [:]
    private var inFlight: Set<[String]> = []
    private var configError: String?
    private var activeProcesses: [UUID: Process] = [:]

    public init(
        remoteHost: RemoteHost?,
        boardRoot: String?,
        homeOverride: String? = nil,
        commandTimeout: TimeInterval = WorkFeedLimits.commandTimeoutSeconds,
        configPollInterval: TimeInterval = WorkFeedLimits.configPollSeconds,
        onUpdate: @escaping @MainActor (UInt64, WorkFeedSnapshot) -> Void
    ) {
        self.remoteHost = remoteHost
        self.boardRoot = boardRoot
        self.homeOverride = homeOverride
        self.commandTimeout = max(0.1, commandTimeout)
        self.configPollInterval = max(0.1, configPollInterval)
        self.onUpdate = onUpdate
    }

    public func start(generation gen: UInt64) {
        if running && generation == gen { return }
        if running { stop() }
        running = true
        generation = gen
        lastConfigRead = .distantPast
        lastFeedRead.removeAll()
        inFlight.removeAll()
        loopTask = Task { [weak self] in
            await self?.runLoop(generation: gen)
        }
    }

    public func stop() {
        guard running else { return }
        running = false
        generation &+= 1
        loopTask?.cancel()
        loopTask = nil
        for (_, proc) in activeProcesses {
            Self.killProcessGroup(proc)
        }
        activeProcesses.removeAll()
        inFlight.removeAll()
    }

    public func refreshNow() {
        guard running else { return }
        lastConfigRead = .distantPast
        lastFeedRead.removeAll()
        let gen = generation
        Task { [weak self] in
            await self?.tick(generation: gen)
        }
    }

    public func runAction(feed: [String], command: [String]) async -> Result<Void, WorkFeedError> {
        guard !command.isEmpty else { return .failure(WorkFeedError("Empty action command")) }
        let gen = generation
        let out = await execute(argv: command, timeout: commandTimeout, expectJSON: false)
        switch out {
        case .success:
            if running && generation == gen {
                lastFeedRead[feed] = nil
                if let spec = feeds.first(where: { $0.run == feed }) {
                    await poll(feed: spec, generation: gen)
                }
            }
            return .success(())
        case .failure(let error):
            return .failure(error)
        }
    }

    private func runLoop(generation gen: UInt64) async {
        await loadLoginPathIfNeeded()
        while running && generation == gen && !Task.isCancelled {
            await tick(generation: gen)
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    private func tick(generation gen: UInt64) async {
        guard running && generation == gen else { return }
        let now = Date()
        if now.timeIntervalSince(lastConfigRead) >= configPollInterval {
            lastConfigRead = now
            await reloadConfig(generation: gen)
        }
        guard running && generation == gen else { return }
        for feed in feeds {
            guard !inFlight.contains(feed.run) else { continue }
            let last = lastFeedRead[feed.run] ?? .distantPast
            if now.timeIntervalSince(last) >= TimeInterval(feed.every) {
                lastFeedRead[feed.run] = now
                inFlight.insert(feed.run)
                Task { [weak self] in
                    await self?.poll(feed: feed, generation: gen)
                }
            }
        }
    }

    private func loadLoginPathIfNeeded() async {
        guard loginPath == nil else { return }
        let script = #"exec "${SHELL:-/bin/sh}" -lc 'printf "\036%s\036" "$PATH"'"#
        let res = await runShell(script: script, args: [], timeout: min(commandTimeout, WorkFeedLimits.loginTimeoutSeconds))
        if case .success(let data) = res {
            let text = String(decoding: data, as: UTF8.self)
            let parts = text.split(separator: "\u{1e}", omittingEmptySubsequences: false)
            if parts.count >= 3 {
                let candidate = String(parts[1])
                if !candidate.isEmpty { loginPath = candidate }
            }
        }
    }

    private func reloadConfig(generation gen: UInt64) async {
        let script = """
        printf '%s\\n' "$HOME"
        file=$HOME/.config/easl/work.json
        [ ! -e "$file" ] || exec cat "$file"
        """
        let res = await runShell(script: script, args: [], timeout: commandTimeout)
        guard running && generation == gen else { return }
        switch res {
        case .success(let data):
            if let nl = data.firstIndex(of: 0x0a) {
                let home = String(decoding: data[..<nl], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if !home.isEmpty { hostHome = home }
                let body = Data(data[data.index(after: nl)...])
                do {
                    let parsed = try WorkFeedParser.parseConfig(body)
                    configError = nil
                    applyConfig(parsed)
                } catch let err as WorkFeedError {
                    configError = err.message
                    feeds = []
                    results = []
                } catch {
                    configError = error.localizedDescription
                    feeds = []
                    results = []
                }
            } else {
                let home = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if !home.isEmpty { hostHome = home }
                configError = nil
                applyConfig([WorkFeedParser.builtInPullsFeed()])
            }
        case .failure(let err):
            configError = err.message
        }
        await emit(generation: gen)
    }

    private func applyConfig(_ next: [WorkFeedSpec]) {
        feeds = next
        var kept: [WorkFeedResult] = []
        for spec in next {
            if let existing = results.first(where: { $0.feed.run == spec.run }) {
                var updated = existing
                updated.feed = spec
                kept.append(updated)
            } else {
                kept.append(WorkFeedResult(feed: spec))
            }
        }
        results = kept
    }

    private func poll(feed: WorkFeedSpec, generation gen: UInt64) async {
        defer { inFlight.remove(feed.run) }
        guard running && generation == gen else { return }
        let out = await execute(argv: feed.run, timeout: commandTimeout, expectJSON: true)
        guard running && generation == gen else { return }
        guard let idx = results.firstIndex(where: { $0.feed.run == feed.run }) else { return }
        switch out {
        case .success(let data):
            do {
                let sections = feed.isBuiltInPulls
                    ? try WorkFeedParser.parsePullRequestsOutput(data)
                    : try WorkFeedParser.parseSections(data, home: hostHome, boardRoot: boardRoot)
                results[idx].sections = sections
                results[idx].error = nil
                results[idx].readAt = Date()
            } catch let err as WorkFeedError {
                results[idx].error = err.message
            } catch {
                results[idx].error = error.localizedDescription
            }
        case .failure(let err):
            results[idx].error = err.message
        }
        await emit(generation: gen)
    }

    private func execute(argv: [String], timeout: TimeInterval, expectJSON: Bool) async -> Result<Data, WorkFeedError> {
        let script = """
        cd 2>/dev/null
        [ -z "$1" ] || PATH=$1
        export PATH
        shift
        exec "$@" </dev/null
        """
        let pathArg = loginPath ?? ""
        return await runShell(script: script, args: [pathArg] + argv, timeout: timeout)
    }

    private func runShell(script: String, args: [String], timeout: TimeInterval) async -> Result<Data, WorkFeedError> {
        let executable: String
        let launchArgs: [String]
        if let remoteHost {
            executable = RemoteHost.ssh
            let quoted = ([script, "easl"] + args).map(RemoteHost.quote).joined(separator: " ")
            launchArgs = ["-T"] + RemoteHost.batchOptions + [remoteHost.sshTarget, "sh -c " + quoted]
        } else {
            executable = "/bin/sh"
            launchArgs = ["-c", script, "easl"] + args
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = launchArgs
        if remoteHost == nil, let homeOverride {
            var env = ProcessInfo.processInfo.environment
            env["HOME"] = homeOverride
            proc.environment = env
        }
        let stdout = Pipe()
        let stderr = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = stdout
        proc.standardError = stderr

        let pidKey = UUID()
        final class OutputBox: @unchecked Sendable {
            private let lock = NSLock()
            private var data = Data()
            private var errData = Data()
            private var timedOut = false

            func appendStdout(_ chunk: Data) {
                guard !chunk.isEmpty else { return }
                lock.withLock {
                    let remaining = WorkFeedLimits.maxOutputBytes - data.count
                    if remaining > 0 { data.append(chunk.prefix(remaining)) }
                }
            }

            func appendStderr(_ chunk: Data) {
                guard !chunk.isEmpty else { return }
                lock.withLock {
                    if errData.count < 4096 { errData.append(chunk.prefix(4096 - errData.count)) }
                }
            }

            func markTimedOut() {
                lock.withLock { timedOut = true }
            }

            func finalize(tailOut: Data, tailErr: Data) -> (data: Data, errText: String, timedOut: Bool) {
                lock.withLock {
                    let remaining = WorkFeedLimits.maxOutputBytes - data.count
                    if remaining > 0 && !tailOut.isEmpty { data.append(tailOut.prefix(remaining)) }
                    if errData.count < 4096 && !tailErr.isEmpty { errData.append(tailErr.prefix(4096 - errData.count)) }
                    let errText = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    return (data, errText, timedOut)
                }
            }
        }
        let box = OutputBox()

        stdout.fileHandleForReading.readabilityHandler = { handle in
            box.appendStdout(handle.availableData)
        }
        stderr.fileHandleForReading.readabilityHandler = { handle in
            box.appendStderr(handle.availableData)
        }

        do {
            try proc.run()
            // Isolate into its own process group so timeout/stop reaps children cleanly.
            setpgid(proc.processIdentifier, proc.processIdentifier)
        } catch {
            stdout.fileHandleForReading.readabilityHandler = nil
            stderr.fileHandleForReading.readabilityHandler = nil
            return .failure(WorkFeedError(error.localizedDescription))
        }

        activeProcesses[pidKey] = proc
        let timeoutTask = Task {
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            box.markTimedOut()
            Self.killProcessGroup(proc)
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            proc.terminationHandler = { _ in
                continuation.resume()
            }
        }
        timeoutTask.cancel()
        stdout.fileHandleForReading.readabilityHandler = nil
        stderr.fileHandleForReading.readabilityHandler = nil
        let tailOut = stdout.fileHandleForReading.readDataToEndOfFile()
        let tailErr = stderr.fileHandleForReading.readDataToEndOfFile()
        let finished = box.finalize(tailOut: tailOut, tailErr: tailErr)
        let outData = finished.data
        let errText = finished.errText
        let timedOut = finished.timedOut
        activeProcesses.removeValue(forKey: pidKey)

        if timedOut {
            let label = timeout >= 1 ? "\(Int(timeout))s" : String(format: "%.1fs", timeout)
            return .failure(WorkFeedError("Timed out after \(label)"))
        }
        guard proc.terminationStatus == 0 else {
            let reason = errText.split(whereSeparator: \.isNewline).last.map(String.init) ?? "exited \(proc.terminationStatus)"
            return .failure(WorkFeedError(WorkFeedParser.oneLine(reason)))
        }
        return .success(outData)
    }

    private func emit(generation gen: UInt64) async {
        guard running && generation == gen else { return }
        let snapshot = WorkFeedSnapshot(results: results, configError: configError, hostHome: hostHome)
        await MainActor.run {
            onUpdate(gen, snapshot)
        }
    }

    private static func killProcessGroup(_ proc: Process) {
        guard proc.isRunning else { return }
        let pid = proc.processIdentifier
        if pid > 0 {
            _ = kill(-pid, SIGKILL)
            _ = kill(pid, SIGKILL)
        }
    }
}
