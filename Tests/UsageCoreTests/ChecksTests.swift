import Foundation
import SQLite3
import Testing
@testable import UsageCore

private let goodBody = try! fixture("opencode-go-ok")

/// Records what the checks asked for. The tools and the network are the only things replaced.
private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _commands: [Command] = [], _requests: [URLRequest] = []
    func add(_ c: Command) { lock.withLock { _commands.append(c) } }
    func add(_ r: URLRequest) { lock.withLock { _requests.append(r) } }
    var requests: [URLRequest] { lock.withLock { _requests } }
    func command(_ tool: String) -> Command? { lock.withLock { _commands.first { $0.candidates[0].hasSuffix("/" + tool) } } }
}

private func goodRun(_ c: Command) -> RunResult {
    switch URL(filePath: c.candidates[0]).lastPathComponent {
    case "claude": return .replied([Data("{}".utf8), try! fixture("claude-signed-in")])
    case "codex": return .replied([Data("{}".utf8), try! fixture("codex-signed-in")])
    default:
        let o = try! JSONSerialization.jsonObject(with: fixture("agy-signed-in")) as! [String: Any]
        return .exited(0, stdout: try! JSONSerialization.data(withJSONObject: o["reply"]!), stderr: Data())
    }
}

private func makeDatabase(_ rows: [(String, String, Int)]) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "uw-\(UUID().uuidString).db")
    var db: OpaquePointer?
    #expect(sqlite3_open(url.path, &db) == SQLITE_OK)
    defer { sqlite3_close(db) }
    var sql = "CREATE TABLE credential (id text, integration_id text, label text, value text, active integer);"
    for (name, value, active) in rows { sql += "INSERT INTO credential VALUES ('i','\(name)','l','\(value)',\(active));" }
    #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    return url
}

private let goRows = [
    ("anthropic", #"{"type":"key","key":"WRONG-1"}"#, 1),
    ("opencode", #"{"type":"oauth","access":"WRONG-2"}"#, 1),
    ("opencode-go", #"{"type":"key","key":"WRONG-3"}"#, 0),
    ("opencode-go", #"{"type":"key","key":"RIGHT"}"#, 1),
]

private struct Offline: Error {}

@Suite struct ChecksTests {
    @Test func picksOnlyActiveGoKey() throws {
        let db = try makeDatabase(goRows)
        defer { try? FileManager.default.removeItem(at: db) }
        #expect(try activeOpenCodeGoKey(database: db) == "RIGHT")
    }

    @Test func noGoRowIsSignedOut() async throws {
        let db = try makeDatabase(Array(goRows.prefix(3)))
        defer { try? FileManager.default.removeItem(at: db) }
        let rec = Recorder()
        let out = await Checks(run: { goodRun($0) }, fetch: { rec.add($0); return (200, goodBody) }, openCodeDatabase: db).all()
        #expect(out[.opencodeGo] == .signedOut)
        #expect(rec.requests.isEmpty)
    }

    /// A row that is switched off costs nothing: its tool isn't run and its key isn't sent.
    @Test func onlyWantedSourcesAreChecked() async throws {
        let db = try makeDatabase(goRows)
        defer { try? FileManager.default.removeItem(at: db) }
        let rec = Recorder()
        let out = await Checks(run: { rec.add($0); return goodRun($0) }, fetch: { rec.add($0); return (200, goodBody) },
                               openCodeDatabase: db, wanted: { [.duet, .claudeAPI] }).all()
        #expect(Set(out.keys) == [.duet, .claudeAPI])
        #expect(rec.command("claude") != nil)
        #expect(rec.command("codex") == nil && rec.command("agy") == nil && rec.requests.isEmpty)
    }

    @Test func findsToolsWhereCommonInstallersPutThem() {
        let home = NSHomeDirectory()
        #expect(paths("x") == [home + "/.local/bin/x", "/opt/homebrew/bin/x", "/usr/local/bin/x", home + "/.npm-global/bin/x",
                               home + "/.bun/bin/x", home + "/.volta/bin/x"])
        #expect(toolPath == paths("x").map { String($0.dropLast(2)) }.joined(separator: ":") + ":/usr/bin:/bin:/usr/sbin:/sbin")
    }

    @Test func missingDatabaseIsToolMissing() async {
        let nowhere = URL(filePath: "/nope/opencode.db")
        let out = await Checks(run: { goodRun($0) }, fetch: { _ in (200, goodBody) }, openCodeDatabase: nowhere).all()
        #expect(out[.opencodeGo] == .failed(.toolMissing))
    }

    @Test func keySentOnlyToOpenCode() async throws {
        let db = try makeDatabase(goRows)
        defer { try? FileManager.default.removeItem(at: db) }
        let rec = Recorder()
        _ = await Checks(run: { rec.add($0); return goodRun($0) }, fetch: { rec.add($0); return (200, goodBody) }, openCodeDatabase: db).all()
        #expect(rec.requests.count == 1)
        let r = try #require(rec.requests.first)
        #expect(r.url?.absoluteString == "https://opencode.ai/inference/go/v1/usage")
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer RIGHT")
        for tool in ["claude", "codex", "agy"] {
            #expect(!String(describing: try #require(rec.command(tool))).contains("RIGHT"))
        }
    }

    @Test func returnsAllSevenSources() async throws {
        let db = try makeDatabase(goRows)
        defer { try? FileManager.default.removeItem(at: db) }
        let out = await Checks(run: { goodRun($0) }, fetch: { _ in (200, goodBody) }, openCodeDatabase: db).all()
        #expect(Set(out.keys) == Set(SourceID.allCases))
        for id in [SourceID.claude, .openai, .antigravity, .opencodeGo] {
            guard case .ok? = out[id] else { Issue.record("\(id) was not ok"); continue }
        }
        #expect(out[.duet] == .noCredit)
        #expect(out[.claudeAPI] == .notSetUp)
        #expect(out[.openaiAPI] == .notSetUp)
    }

    @Test(arguments: [
        (RunResult.notFound, FailureKind.toolMissing), (.timeout, .timeout), (.tooLarge, .tooLarge),
        (.exited(1, stdout: Data(), stderr: Data()), .crashed),
    ]) func mapsRunnerFailures(_ result: RunResult, _ kind: FailureKind) async {
        let out = await Checks(run: { _ in result }, fetch: { _ in throw Offline() }, openCodeDatabase: URL(filePath: "/nope")).all()
        for id in [SourceID.claude, .duet, .openai, .antigravity] { #expect(out[id] == .failed(kind)) }
    }

    @Test func oneFailureLeavesOthers() async throws {
        let db = try makeDatabase(goRows)
        defer { try? FileManager.default.removeItem(at: db) }
        let out = await Checks(run: { $0.candidates[0].hasSuffix("/claude") ? .timeout : goodRun($0) },
                               fetch: { _ in throw Offline() }, openCodeDatabase: db).all()
        #expect(out[.claude] == .failed(.timeout))
        #expect(out[.opencodeGo] == .failed(.network))
        for id in [SourceID.openai, .antigravity] {
            guard case .ok? = out[id] else { Issue.record("\(id) was not ok"); continue }
        }
    }

    @Test func conversationsMatchTheRightReplies() async throws {
        let rec = Recorder()
        _ = await Checks(run: { rec.add($0); return goodRun($0) }, fetch: { _ in throw Offline() }, openCodeDatabase: URL(filePath: "/nope")).all()
        let claude = try #require(rec.command("claude"))
        let asks = claude.exchanges.map(\.line)
        #expect(asks.count == 2 && asks[0].contains("initialize") && asks[1].contains("get_usage"))
        let isUsage = try #require(claude.exchanges[1].isReply)
        #expect(isUsage(Data(#"{"type":"control_response","response":{"request_id":"b"}}"#.utf8)))
        #expect(!isUsage(Data(#"{"type":"control_response","response":{"request_id":"a"}}"#.utf8)))
        #expect(!isUsage(Data("not json".utf8)))
        #expect(claude.arguments.contains("--no-session-persistence"))

        let codex = try #require(rec.command("codex"))
        #expect(codex.exchanges.count == 3 && codex.exchanges[1].isReply == nil)
        let isLimits = try #require(codex.exchanges[2].isReply)
        #expect(isLimits(Data(#"{"id":2,"error":{}}"#.utf8)))
        #expect(!isLimits(Data(#"{"id":1,"result":{}}"#.utf8)))

        let agy = try #require(rec.command("agy"))
        #expect(agy.arguments == ["usage", "--json"])
        #expect(agy.timeout == .seconds(90))
        #expect(agy.extraEnvironment == ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"])
        for c in [claude, codex, agy] {
            for e in c.exchanges { #expect((try? JSONSerialization.jsonObject(with: Data(e.line.utf8))) != nil) }
        }
    }

    @Test func liveFetchRefusesRedirects() async throws {
        let server = try OneShotServer(reply: "HTTP/1.1 302 Found\r\nLocation: https://example.invalid/\r\nContent-Length: 0\r\n\r\n")
        let (status, _) = try await liveFetch()(URLRequest(url: server.url))
        #expect(status == 302)
    }

    @Test func liveFetchReadsBodyAndCapsSize() async throws {
        let ok = try OneShotServer(reply: "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nhi")
        let (status, body) = try await liveFetch()(URLRequest(url: ok.url))
        #expect(status == 200 && body == Data("hi".utf8))
        let huge = String(repeating: "x", count: (1 << 20) + 1)
        let big = try OneShotServer(reply: "HTTP/1.1 200 OK\r\nContent-Length: \(huge.utf8.count)\r\n\r\n\(huge)")
        await #expect(throws: (any Error).self) { try await liveFetch()(URLRequest(url: big.url)) }
    }
}

/// Answers a single HTTP request on localhost.
private final class OneShotServer {
    let url: URL
    init(reply: String) throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { p in
                _ = bind(fd, p, size)
                _ = listen(fd, 1)
                _ = getsockname(fd, p, &size)
            }
        }
        url = URL(string: "http://127.0.0.1:\(UInt16(bigEndian: a.sin_port))/")!
        DispatchQueue.global().async {
            let c = accept(fd, nil, nil)
            var on: Int32 = 1
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
            var buffer = [UInt8](repeating: 0, count: 4096)
            _ = recv(c, &buffer, buffer.count, 0)
            var bytes = Array(reply.utf8)[...]
            while !bytes.isEmpty {
                let n = bytes.withUnsafeBytes { send(c, $0.baseAddress, $0.count, 0) }
                if n <= 0 { break }
                bytes = bytes.dropFirst(n)
            }
            close(c)
            close(fd)
        }
    }
}
