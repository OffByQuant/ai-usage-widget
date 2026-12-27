import Foundation
import Testing
@testable import UsageCore

func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")!)
}

private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

/// The signed-in Claude sample with `rate_limits` fields replaced.
private func claudeReply(_ changes: [String: Any]) throws -> Data {
    var root = try JSONSerialization.jsonObject(with: fixture("claude-signed-in")) as! [String: Any]
    var response = root["response"] as! [String: Any]
    var inner = response["response"] as! [String: Any]
    var limits = inner["rate_limits"] as! [String: Any]
    limits.merge(changes) { _, new in new }
    inner["rate_limits"] = limits
    response["response"] = inner
    root["response"] = response
    return try JSONSerialization.data(withJSONObject: root)
}

private func reading(_ o: CheckOutcome) throws -> Reading {
    guard case .ok(let r) = o else { throw Unexpected(outcome: o) }
    return r
}
private struct Unexpected: Error { let outcome: CheckOutcome }

private func json(_ s: String) -> Data { Data(s.utf8) }

private func antigravity(_ data: Data) throws -> CheckOutcome {
    let o = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    let reply = try JSONSerialization.data(withJSONObject: o["reply"]!)
    return parseAntigravity(exit: Int32(o["exit"] as! Int), stdout: reply, stderr: json(o["stderr"] as! String))
}

@Suite struct ParserTests {
    let friday = date("2027-01-01T18:00:00Z")

    @Test func claudeSignedIn() throws {
        let out = parseClaude(try fixture("claude-signed-in"))
        #expect(try reading(out.claude) == Reading(
            plan: "pro",
            windows: [UsageWindow(label: "weekly", usedPercent: 30, resetsAt: friday),
                      UsageWindow(label: "Fable", usedPercent: 10, resetsAt: friday)],
            extra: ExtraUsage(used: 5, limit: 20, currency: "USD")))
        #expect(out.duet == .noCredit)
    }

    @Test func claudeSignedOut() throws {
        let out = parseClaude(try fixture("claude-signed-out"))
        #expect(out.claude == .signedOut)
        #expect(out.duet == .signedOut)
    }

    @Test func claudeFiveHourAppears() throws {
        let out = parseClaude(try claudeReply(["five_hour": ["utilization": 40, "resets_at": "2026-12-26T18:00:00.123456+00:00"]]))
        let first = try reading(out.claude).windows[0]
        #expect(first.label == "5h")
        #expect(first.usedPercent == 40)
        #expect(abs(first.resetsAt!.timeIntervalSince(date("2026-12-26T18:00:00Z"))) < 1)
    }

    @Test func duetActive() throws {
        let out = parseClaude(try claudeReply(["maple_sundial": [
            "started": true, "limit_dollars": 500, "remaining_dollars": 320.5, "ends_at": "2027-01-09T07:59:59Z"]]))
        #expect(try reading(out.duet).credit == Credit(limit: 500, remaining: 320.5, endsAt: date("2027-01-09T07:59:59Z")))
    }

    @Test func duetNotStarted() throws {
        let out = parseClaude(try claudeReply(["maple_sundial": ["started": false, "limit_dollars": 500, "remaining_dollars": 500]]))
        #expect(out.duet == .noCredit)
    }

    @Test func duetMalformed() throws {
        for bad in [["started": true, "limit_dollars": 500, "remaining_dollars": 600],
                    ["started": true, "remaining_dollars": 1],
                    ["started": true, "limit_dollars": 0, "remaining_dollars": 0]] as [[String: Any]] {
            #expect(parseClaude(try claudeReply(["maple_sundial": bad])).duet == .failed(.badReply))
        }
    }

    @Test func codexSignedIn() throws {
        #expect(try reading(parseCodex(fixture("codex-signed-in"))) == Reading(
            plan: "plus",
            windows: [UsageWindow(label: "weekly", usedPercent: 45, resetsAt: Date(timeIntervalSince1970: 1_800_000_000))]))
    }

    @Test func codexNamesOtherWindowsAndLimits() throws {
        let out = parseCodex(json("""
        {"id":2,"result":{"rateLimits":{"limitId":"codex","planType":"pro",
          "primary":{"usedPercent":10,"windowDurationMins":300,"resetsAt":1800000000},
          "secondary":{"usedPercent":20,"windowDurationMins":1440,"resetsAt":1800000000}},
         "rateLimitsByLimitId":{"codex":{"limitId":"codex","primary":{"usedPercent":10,"windowDurationMins":300}},
          "x":{"limitId":"x","limitName":"Spark","primary":{"usedPercent":30,"windowDurationMins":10080,"resetsAt":1800000000}}}}}
        """))
        #expect(try reading(out).windows.map(\.label) == ["5h", "24h", "Spark weekly"])
    }

    @Test func codexHugeWindowDoesNotCrash() throws {
        let out = parseCodex(json(#"{"result":{"rateLimits":{"primary":{"usedPercent":1,"windowDurationMins":1e300}}}}"#))
        #expect(try reading(out).windows.map(\.label) == ["limit"])
    }

    @Test func codexSignedOut() throws {
        #expect(parseCodex(try fixture("codex-signed-out")) == .signedOut)
    }

    @Test func codexOtherError() {
        #expect(parseCodex(json(#"{"id":2,"error":{"code":-32600,"message":"boom"}}"#)) == .failed(.badReply))
    }

    @Test func antigravitySignedIn() throws {
        #expect(try reading(antigravity(fixture("agy-signed-in"))).windows == [
            UsageWindow(label: "weekly", usedPercent: 25, resetsAt: date("2027-01-01T12:00:00Z")),
            UsageWindow(label: "5h", usedPercent: 50, resetsAt: date("2026-12-27T12:00:00Z"))])
    }

    @Test func antigravityReportsUsedNotRemaining() throws {
        let out = parseAntigravity(exit: 0, stdout: json("""
        {"command":{"data":{"groups":[
          {"name":"Gemini","buckets":[{"window":"5h","remaining_fraction":0.25}]},
          {"name":"Other","buckets":[{"window":"weekly","remaining_fraction":1}]}]}}}
        """), stderr: Data())
        #expect(try reading(out).windows == [
            UsageWindow(label: "Gemini 5h", usedPercent: 75, resetsAt: nil),
            UsageWindow(label: "Other weekly", usedPercent: 0, resetsAt: nil)])
    }

    @Test func antigravitySignedOut() throws {
        #expect(try antigravity(fixture("agy-signed-out")) == .signedOut)
        #expect(parseAntigravity(exit: 1, stdout: Data(), stderr: json("network down")) == .failed(.crashed))
    }

    @Test func openCodeGo() throws {
        let body = try fixture("opencode-go-ok")
        #expect(try reading(parseOpenCodeGo(status: 200, body: body)).windows == [
            UsageWindow(label: "5h", usedPercent: 10, resetsAt: date("2026-12-27T12:00:00Z")),
            UsageWindow(label: "wk", usedPercent: 40, resetsAt: date("2026-12-28T00:00:00Z")),
            UsageWindow(label: "mo", usedPercent: 60, resetsAt: date("2027-01-15T12:00:00Z"))])
        #expect(parseOpenCodeGo(status: 401, body: body) == .signedOut)
        #expect(parseOpenCodeGo(status: 403, body: body) == .signedOut)
        #expect(parseOpenCodeGo(status: 500, body: body) == .failed(.network))
    }

    /// A limit that can't be read must show as unreadable. Dropping it would make the row look healthy.
    @Test func claudeNeverDropsALimit() throws {
        let five = ["utilization": 3, "resets_at": "2027-01-01T18:00:00Z"] as [String: Any]
        #expect(parseClaude(try claudeReply(["five_hour": five, "limits": NSNull()])).claude == .failed(.badReply))
        let odd = parseClaude(try claudeReply(["five_hour": five, "limits": [["group": "weekly", "percent": 95], "text"]]))
        #expect(try reading(odd.claude).windows.dropFirst() == [
            UsageWindow(label: "limit", usedPercent: nil, resetsAt: nil), UsageWindow(label: "limit", usedPercent: nil, resetsAt: nil)])
    }

    @Test func claudeSessionLimitShowsWhenFiveHourIsMissing() throws {
        let session = ["kind": "session", "group": "session", "percent": 88] as [String: Any]
        #expect(try reading(parseClaude(claudeReply(["limits": [session]])).claude).windows
            == [UsageWindow(label: "5h", usedPercent: 88, resetsAt: nil)])
    }

    @Test func oddExtraUsageIsIgnored() throws {
        let spend = ["enabled": true, "used": ["amount_minor": 1, "exponent": -400],
                     "limit": ["amount_minor": 1, "exponent": 2, "currency": "USD"]] as [String: Any]
        #expect(try reading(parseClaude(claudeReply(["spend": spend])).claude).extra == nil)
    }

    @Test func openCodeGoMissingWindowIsUnavailable() throws {
        let out = parseOpenCodeGo(status: 200, body: json(#"{"usage":{"rolling":{"percent":3}}}"#))
        #expect(try reading(out).windows.map(\.usedPercent) == [3, nil, nil])
        #expect(parseOpenCodeGo(status: 200, body: json(#"{"usage":{"other":1}}"#)) == .failed(.badReply))
    }

    @Test func antigravityUnreadableGroupIsUnavailable() throws {
        let out = parseAntigravity(exit: 0, stdout: json("""
        {"command":{"data":{"groups":[{"name":"A","buckets":[{"window":"5h","remaining_fraction":1}]},{"name":"B"}]}}}
        """), stderr: Data())
        #expect(try reading(out).windows.last == UsageWindow(label: "B limit", usedPercent: nil, resetsAt: nil))
    }

    @Test(arguments: ["-1", "101", "\"5\"", "true", "null"]) func badPercentIsNil(_ raw: String) throws {
        let out = parseOpenCodeGo(status: 200, body: json(#"{"usage":{"rolling":{"percent":\#(raw)}}}"#))
        #expect(try reading(out).windows.first == UsageWindow(label: "5h", usedPercent: nil, resetsAt: nil))
    }

    @Test(arguments: ["", "[]", "{}", "<html></html>"]) func garbageNeverCrashes(_ raw: String) {
        let d = json(raw), bad = CheckOutcome.failed(.badReply)
        #expect(parseClaude(d).claude == bad)
        #expect(parseClaude(d).duet == bad)
        #expect(parseCodex(d) == bad)
        #expect(parseAntigravity(exit: 0, stdout: d, stderr: Data()) == bad)
        #expect(parseOpenCodeGo(status: 200, body: d) == bad)
    }
}
