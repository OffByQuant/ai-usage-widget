import Foundation
import Testing
@testable import UsageCore

private let now = ISO8601DateFormatter().date(from: "2026-12-27T09:00:00Z")!
private let january = ISO8601DateFormatter().date(from: "2027-01-01T00:00:00Z")!
private struct Offline: Error {}

private func page(_ results: String..., more: Bool = false) -> Data {
    let buckets = results.map { #"{"object":"bucket","start_time":1,"end_time":2,"results":[\#($0)]}"# }
    return Data(#"{"object":"page","data":[\#(buckets.joined(separator: ","))],"has_more":\#(more),"next_page":null}"#.utf8)
}

private func cost(_ value: String, _ currency: String = "usd") -> String {
    #"{"object":"organization.costs.result","amount":{"value":\#(value),"currency":"\#(currency)"},"line_item":null}"#
}

private func parse(_ body: Data, status: Int = 200, budget: Double? = nil) -> CheckOutcome {
    parseOpenAICosts(status: status, body: body, budget: budget, now: now)
}

private final class Requests: @unchecked Sendable {
    private let lock = NSLock()
    private var _all: [URLRequest] = []
    var all: [URLRequest] { lock.withLock { _all } }
    func add(_ r: URLRequest) { lock.withLock { _all.append(r) } }
}

private func checks(_ key: StoredKey, budget: Double? = nil, fetch: @escaping Fetch) -> Checks {
    Checks(run: { _ in .notFound }, fetch: fetch, openCodeDatabase: URL(filePath: "/nope"),
           openAIKey: { key }, openAIBudget: { budget }, now: { now })
}

@Suite struct OpenAISpendTests {
    @Test func addsUpTheMonth() {
        let body = page(cost("1.25"), "", cost("0.5") + "," + cost("-0.25"))
        #expect(parse(body, budget: 50)
            == .ok(Reading(windows: [], spend: Spend(used: 1.5, budget: 50, currency: "USD", monthEnds: january))))
    }

    @Test func daysWithoutCostsAreZero() {
        #expect(parse(page("", "")) == .ok(Reading(windows: [], spend: Spend(used: 0, budget: nil, currency: "USD", monthEnds: january))))
    }

    /// A total that might be wrong or incomplete is never shown.
    @Test(arguments: [
        page(cost("1"), more: true), page(cost(#""1""#)), page(cost("1"), cost("1", "eur")), page(#"{"object":"x"}"#),
        page(), Data("{}".utf8), Data("no".utf8), Data(#"{"data":[{}],"has_more":false}"#.utf8), Data(#"{"data":[{"results":[]}]}"#.utf8),
    ]) func doubtfulTotalsAreRefused(_ body: Data) {
        #expect(parse(body) == .failed(.badReply))
    }

    @Test func refusedKeyAndServerTrouble() {
        #expect(parse(Data(), status: 401) == .signedOut)
        #expect(parse(Data(), status: 403) == .signedOut)
        #expect(parse(Data(), status: 429) == .failed(.network))
        #expect(parse(Data(), status: 302) == .failed(.network))
    }

    @Test func asksOnlyOpenAIForThisMonth() async throws {
        let sent = Requests()
        let out = await checks(.found("sk-admin-FAKE"), budget: 10) { sent.add($0); return (200, page(cost("2"))) }.all()
        #expect(out[.openaiAPI] == .ok(Reading(windows: [], spend: Spend(used: 2, budget: 10, currency: "USD", monthEnds: january))))
        #expect(sent.all.count == 1)
        let r = try #require(sent.all.first)
        #expect(r.httpMethod == "GET")
        #expect(r.url?.absoluteString == "https://api.openai.com/v1/organization/costs?start_time=1796083200&limit=31")
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer sk-admin-FAKE")
    }

    @Test func withoutAUsableKeyNothingIsSent() async {
        let sent = Requests()
        let missing = await checks(.missing) { sent.add($0); throw Offline() }.all()
        let locked = await checks(.unreadable) { sent.add($0); throw Offline() }.all()
        #expect(missing[.openaiAPI] == .notSetUp)
        #expect(locked[.openaiAPI] == .signedOut)
        #expect(sent.all.isEmpty)
    }

    @Test func offlineIsAFailureNotSignedOut() async {
        #expect(await checks(.found("sk-admin-FAKE")) { _ in throw Offline() }.all()[.openaiAPI] == .failed(.network))
    }

    @Test func onlyAdminKeysAreAccepted() {
        #expect(cleanAdminKey("  sk-admin-abc_DEF-123\n") == "sk-admin-abc_DEF-123")
        for bad in ["", "sk-proj-abc", "sk-admin-", "sk-admin-a b", "sk-admin-a\r\nX: y", "sk-admin-é"] { #expect(cleanAdminKey(bad) == nil) }
    }

    @Test func budgets() {
        #expect(parseBudget(" $50 ") == .some(50))
        #expect(parseBudget("1,000.50") == .some(1000.5))
        #expect(parseBudget("") == .some(nil))
        for bad in ["0", "-5", "abc", "inf", "nan", "1e99"] { #expect(parseBudget(bad) == nil) }
    }

    @Test func spendDisplay() {
        let s = Spend(used: 60, budget: 50, currency: "USD", monthEnds: january)
        let r = Reading(windows: [], spend: s)
        var rec = SourceRecord(id: .openaiAPI, latest: .ok(r), checkedAt: now, lastGood: r, lastGoodAt: now)
        #expect(display(rec, now: now) == .spend(s, dimmedAsOf: nil))
        #expect(display(rec, now: january) == .unavailable)
        #expect(timelineDates(Snapshot(completedAt: now, records: [rec]), now: now).contains(january))
        rec.latest = .failed(.network)
        #expect(display(rec, now: now + 5) == .spend(s, dimmedAsOf: now))
        #expect(s.percent == 120)
        #expect(Spend(used: 1e12, budget: 1, currency: "USD", monthEnds: january).percent == 999)
        #expect(Spend(used: -1, budget: 1, currency: "USD", monthEnds: january).percent == 0)
        #expect(Spend(used: 1, budget: nil, currency: "USD", monthEnds: january).percent == nil)
    }

    /// Removing the key also removes what it fetched.
    @Test func removingTheKeyForgetsTheSpend() {
        let r = Reading(windows: [], spend: Spend(used: 1, budget: nil, currency: "USD", monthEnds: january))
        let old = merge(nil, [.openaiAPI: .ok(r)], at: now)
        #expect(merge(old, [.openaiAPI: .notSetUp], at: now).records[0].lastGood == nil)
    }
}
