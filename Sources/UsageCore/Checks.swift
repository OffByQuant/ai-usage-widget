import Foundation

public typealias Runner = @Sendable (Command) async -> RunResult

/// Asks each vendor's own tool, or its usage address, how much has been used.
public struct Checks: Sendable {
    private let run: Runner
    private let fetch: Fetch
    private let openCodeDatabase: URL
    private let openAIKey: @Sendable () -> StoredKey
    private let openAIBudget: @Sendable () -> Double?
    private let now: @Sendable () -> Date
    private let wanted: @Sendable () -> Set<SourceID>

    public init(run: @escaping Runner, fetch: @escaping Fetch, openCodeDatabase: URL,
                openAIKey: @escaping @Sendable () -> StoredKey = { .missing },
                openAIBudget: @escaping @Sendable () -> Double? = { nil }, now: @escaping @Sendable () -> Date = { Date() },
                wanted: @escaping @Sendable () -> Set<SourceID> = { Set(SourceID.allCases) }) {
        self.run = run
        self.fetch = fetch
        self.openCodeDatabase = openCodeDatabase
        self.openAIKey = openAIKey
        self.openAIBudget = openAIBudget
        self.now = now
        self.wanted = wanted
    }

    public static func live(openAIKey: @escaping @Sendable () -> StoredKey, openAIBudget: @escaping @Sendable () -> Double?,
                            wanted: @escaping @Sendable () -> Set<SourceID>) -> Checks {
        Checks(run: UsageCore.run, fetch: liveFetch(),
               openCodeDatabase: URL(filePath: NSHomeDirectory() + "/.local/share/opencode/opencode.db"),
               openAIKey: openAIKey, openAIBudget: openAIBudget, wanted: wanted)
    }

    /// Runs the wanted checks at the same time. Every wanted source is always present in the result, and no other.
    public func all() async -> [SourceID: CheckOutcome] {
        let on = wanted()
        async let anthropic = when(on.contains(.claude) || on.contains(.duet), claude)
        async let openai = when(on.contains(.openai), codex)
        async let google = when(on.contains(.antigravity), antigravity)
        async let go = when(on.contains(.opencodeGo), openCodeGo)
        async let spend = when(on.contains(.openaiAPI), openAISpend)
        let a = await anthropic
        let results: [SourceID: CheckOutcome?] = await [
            .claude: a?.claude, .duet: a?.duet, .openai: openai, .antigravity: google, .opencodeGo: go,
            .claudeAPI: .notSetUp, .openaiAPI: spend,
        ]
        return results.compactMapValues { $0 }.filter { on.contains($0.key) }
    }

    private func claude() async -> (claude: CheckOutcome, duet: CheckOutcome) {
        let result = await run(Command(
            candidates: paths("claude"),
            arguments: ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                        "--strict-mcp-config", "--no-session-persistence",
                        "--settings", #"{"disableAllHooks":true,"remoteControlAtStartup":false}"#],
            exchanges: [
                Exchange(line: #"{"type":"control_request","request_id":"a","request":{"subtype":"initialize"}}"#),
                Exchange(line: #"{"type":"control_request","request_id":"b","request":{"subtype":"get_usage","skip_behaviors":true}}"#,
                         isReply: { (json($0)?["response"] as? [String: Any])?["request_id"] as? String == "b" }),
            ]))
        if case .replied(let lines) = result, let last = lines.last { return parseClaude(last) }
        let failure = CheckOutcome.failed(failureKind(result))
        return (failure, failure)
    }

    private func codex() async -> CheckOutcome {
        let result = await run(Command(
            candidates: paths("codex"),
            arguments: ["-s", "read-only", "-a", "never", "app-server"],
            exchanges: [
                Exchange(line: #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"usage-widget","version":"1"}}}"#,
                         isReply: { json($0)?["id"] as? Int == 1 }),
                Exchange(line: #"{"method":"initialized"}"#),
                Exchange(line: #"{"id":2,"method":"account/rateLimits/read"}"#, isReply: { json($0)?["id"] as? Int == 2 }),
            ]))
        if case .replied(let lines) = result, let last = lines.last { return parseCodex(last) }
        return .failed(failureKind(result))
    }

    private func antigravity() async -> CheckOutcome {
        let result = await run(Command(
            candidates: paths("agy"), arguments: ["usage", "--json"],
            extraEnvironment: ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"], timeout: .seconds(90)))
        if case .exited(let code, let out, let err) = result { return parseAntigravity(exit: code, stdout: out, stderr: err) }
        return .failed(failureKind(result))
    }

    private func openCodeGo() async -> CheckOutcome {
        let key: String?
        do { key = try activeOpenCodeGoKey(database: openCodeDatabase) } catch { return .failed(.toolMissing) }
        guard let key else { return .signedOut }
        guard let reply = try? await fetch(openCodeGoRequest(key: key)) else { return .failed(.network) }
        return parseOpenCodeGo(status: reply.status, body: reply.body)
    }

    private func openAISpend() async -> CheckOutcome {
        let key: String
        switch openAIKey() {
        case .missing: return .notSetUp
        case .unreadable: return .signedOut
        case .found(let saved): key = saved
        }
        let asked = now()
        guard let reply = try? await fetch(openAICostsRequest(key: key, now: asked)) else { return .failed(.network) }
        return parseOpenAICosts(status: reply.status, body: reply.body, budget: openAIBudget(), now: asked)
    }
}

/// Login items don't get the shell's PATH, so tools are looked up where common installers put them.
private let toolFolders = [NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
    + ["/.npm-global/bin", "/.bun/bin", "/.volta/bin"].map { NSHomeDirectory() + $0 }

public func paths(_ tool: String) -> [String] { toolFolders.map { $0 + "/" + tool } }

/// The PATH given to vendor tools, some of which are scripts that need to find Node.
public let toolPath = (toolFolders + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")

private func when<T: Sendable>(_ on: Bool, _ work: @Sendable () async -> T) async -> T? { on ? await work() : nil }

private func json(_ line: Data) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
}

private func failureKind(_ r: RunResult) -> FailureKind {
    switch r {
    case .notFound: .toolMissing
    case .timeout: .timeout
    case .tooLarge: .tooLarge
    case .exited: .crashed
    case .replied: .badReply
    }
}
