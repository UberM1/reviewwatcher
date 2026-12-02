import Foundation

/// Reaches Jira through a command line tool, so it inherits that tool's login: Atlassian's acli, or twg,
/// the Teamwork Graph CLI. Both hand back Jira REST issues; acli nests their fields under `fields` while twg
/// lays them out beside the key, which the decoders accept either way.
struct JiraClient {
    let cli: JiraCLI

    /// launchd hands the agent a bare PATH, so the tool is located explicitly.
    private static let searchPaths = ToolPaths.search

    /// What acli returns when asked for no fields in particular; twg needs them named.
    private static let defaultFields = ["issuetype", "assignee", "priority", "status", "summary"]
    /// The largest page Jira's search hands out.
    private static let twgPageSize = 100

    init(cli: JiraCLI = .acli) {
        self.cli = cli
    }

    static func locate(_ cli: JiraCLI) throws -> String {
        let candidates = searchPaths.map { "\($0)/\(cli.rawValue)" }
        guard let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw WatcherError.setup("\(cli.rawValue) not found in \(searchPaths.joined(separator: ", "))")
        }
        return found
    }

    /// Without a limit, every page of results is fetched. Without fields, the type, key, assignee, priority,
    /// status and summary come back.
    func search(_ jql: String, fields: [String]? = nil, limit: Int? = nil) throws -> [Ticket] {
        switch cli {
        case .acli:
            let scope = limit.map { ["--limit", String($0)] } ?? ["--paginate"]
            let fieldList = fields.map { ["--fields", $0.joined(separator: ",")] } ?? []
            let arguments = ["jira", "workitem", "search", "--jql", jql, "--json"] + fieldList + scope
            return try decode([Ticket].self, from: run(arguments))
        case .twg:
            return try twgSearch(jql, fields: fields ?? Self.defaultFields, limit: limit)
        }
    }

    /// acli prints a bare null, not an issue without a parent field, when the issue has no parent.
    func parent(of key: String) throws -> ParentLink? {
        switch cli {
        case .acli:
            return try decode(ParentView?.self, from: run(["jira", "workitem", "view", key, "--fields", "parent", "--json"]))?
                .fields.parent
        case .twg:
            return try twgIssue(key, fields: "parent", as: TwgParentView.self).parent
        }
    }

    func assign(_ key: String, toAccount accountID: String) throws {
        switch cli {
        case .acli: try runAcliChange(["jira", "workitem", "assign", "--key", key, "--assignee", accountID])
        case .twg: try runTwgChange(["jira", "workitem", "update", "--id", key, "--assignee", accountID])
        }
    }

    /// Each read spends a second or more on start-up and the round trip, so they run side by side.
    func activities(of keys: [String]) throws -> [String: TicketActivity] {
        var activities: [String: TicketActivity] = [:]
        for (key, result) in zip(keys, concurrently(keys, activity(of:))) {
            do {
                activities[key] = try result.get()
            } catch {
                throw WatcherError.jira(cli, "could not read \(key): \(error.localizedDescription)")
            }
        }
        return activities
    }

    func transition(_ key: String, to status: String) throws {
        switch cli {
        case .acli: try runAcliChange(["jira", "workitem", "transition", "--key", key, "--status", status])
        case .twg: try runTwgChange(["jira", "workitem", "transition", "--id", key, "--transition-id", status])
        }
    }

    func assignToMe(_ key: String) throws {
        switch cli {
        case .acli: try runAcliChange(["jira", "workitem", "assign", "--key", key, "--assignee", "@me"])
        case .twg: try runTwgChange(["jira", "workitem", "update", "--id", key, "--assignee", "me"])
        }
    }

    func unassign(_ key: String) throws {
        switch cli {
        case .acli: try runAcliChange(["jira", "workitem", "assign", "--key", key, "--remove-assignee"])
        case .twg: try runTwgChange(["jira", "workitem", "update", "--id", key, "--assignee", "none"])
        }
    }

    private func activity(of key: String) throws -> TicketActivity {
        switch cli {
        case .acli:
            return try decode(TicketActivity.self,
                              from: run(["jira", "workitem", "view", key, "--fields", "parent,comment", "--json"]))
        case .twg:
            return try twgIssue(key, fields: "parent,comment", as: TicketActivity.self)
        }
    }

    // MARK: acli

    /// acli exits 0 even when Jira refuses the change; only the per-item results tell.
    private func runAcliChange(_ arguments: [String]) throws {
        let outcome = try decode(ChangeOutcome.self, from: run(arguments + ["--yes", "--json"]))
        guard outcome.successCount == outcome.totalCount else {
            let refusal = outcome.results.first { $0.status == "FAILURE" }?.message
            throw WatcherError.jira(cli, refusal ?? "\(outcome.successCount) of \(outcome.totalCount) changes applied")
        }
    }

    // MARK: twg

    private static let twgOutput = ["-o", "json", "--output-summary", "none"]

    /// twg pages by cursor; each page is one process, so a limit stops as soon as it is met.
    private func twgSearch(_ jql: String, fields: [String], limit: Int?) throws -> [Ticket] {
        var tickets: [Ticket] = []
        var cursor: String?
        repeat {
            let wanted = limit.map { min($0 - tickets.count, Self.twgPageSize) } ?? Self.twgPageSize
            var arguments = Self.twgOutput + ["jira", "workitem", "query", "--jql", jql,
                                              "--fields", fields.joined(separator: ","), "--limit", String(wanted)]
            if let cursor { arguments += ["--after", cursor] }
            let page = try decode(TwgSearchPage.self, from: run(arguments))
            tickets += page.data.issues
            cursor = page.pageInfo?.hasNextPage == true ? page.pageInfo?.nextCursor : nil
        } while cursor != nil && limit.map({ tickets.count < $0 }) ?? true
        return tickets
    }

    /// `get` with a single key answers with a one-element array.
    private func twgIssue<Issue: Decodable>(_ key: String, fields: String, as type: Issue.Type) throws -> Issue {
        let arguments = Self.twgOutput + ["jira", "workitem", "get", key, "--fields", fields]
        guard let issue = try decode(TwgIssues<Issue>.self, from: run(arguments)).data.first else {
            throw WatcherError.jira(cli, "\(key) came back empty")
        }
        return issue
    }

    /// twg exits non-zero when Jira refuses a change, so the exit status is the whole answer.
    private func runTwgChange(_ arguments: [String]) throws {
        _ = try run(Self.twgOutput + arguments)
    }

    // MARK: Running

    private func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            let excerpt = String(decoding: data.prefix(200), as: UTF8.self)
            throw WatcherError.jira(cli, "expected \(Value.self) as JSON, got \(excerpt): \(error)")
        }
    }

    private func run(_ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: try Self.locate(cli))
        process.arguments = arguments

        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = Self.searchPaths.joined(separator: ":") + ":/bin"
        process.environment = environment

        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors

        try process.run()
        let stdout = output.fileHandleForReading.readDataToEndOfFile()
        let stderr = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            throw WatcherError.jira(cli, Self.failure(stderr: stderr, stdout: stdout) ?? "exit \(process.terminationStatus)")
        }
        return stdout
    }

    /// The first line worth showing: acli prefixes it with ✗, twg with "Error:" and follows it with request details.
    private static func failure(stderr: Data, stdout: Data) -> String? {
        [stderr, stdout]
            .map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
            .map { text in
                let line = text.split(separator: "\n").first.map(String.init) ?? text
                return line.replacingOccurrences(of: #"^(✗ )?(Error: )?"#, with: "", options: .regularExpression)
            }
    }

    private struct ChangeOutcome: Decodable {
        let results: [ItemResult]
        let totalCount: Int
        let successCount: Int

        struct ItemResult: Decodable {
            let status: String
            let message: String?
        }
    }

    private struct TwgSearchPage: Decodable {
        let data: Issues
        let pageInfo: PageInfo?

        struct Issues: Decodable {
            let issues: [Ticket]
        }

        struct PageInfo: Decodable {
            let hasNextPage: Bool
            let nextCursor: String?
        }
    }

    private struct TwgIssues<Issue: Decodable>: Decodable {
        let data: [Issue]
    }

    private struct TwgParentView: Decodable {
        let parent: ParentLink?
    }
}

struct ParentLink: Decodable {
    let key: String
    let summary: String
    /// 1 for an epic, 0 for a story or task, -1 for a subtask.
    let hierarchyLevel: Int

    private enum CodingKeys: String, CodingKey {
        case key, fields
    }

    private struct Fields: Decodable {
        let summary: String?
        let issuetype: IssueType
    }

    private struct IssueType: Decodable {
        let hierarchyLevel: Int
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(String.self, forKey: .key)
        let fields = try container.decode(Fields.self, forKey: .fields)
        summary = fields.summary ?? ""
        hierarchyLevel = fields.issuetype.hierarchyLevel
    }
}

private struct ParentView: Decodable {
    let fields: Fields

    struct Fields: Decodable {
        let parent: ParentLink?
    }
}
