import Foundation
import Testing
@testable import UsageCore

@Suite struct WordingTests {
    @Test func percentages() {
        #expect(percentText(0) == "0%")
        #expect(percentText(0.3) == "<1%")
        #expect(percentText(4.7) == "5%")
        #expect(percentText(100) == "100%")
    }

    @Test func titlesNameThePlanOnlyWhenKnown() {
        #expect(title(.claude, plan: "max") == "Claude Max")
        #expect(title(.claude, plan: nil) == "Claude")
        #expect(title(.openai, plan: "plus") == "OpenAI")
        #expect(title(.antigravity, plan: nil) == "Antigravity")
    }

    @Test func money() {
        #expect(moneyText(320.5, currency: "USD") == "$320.50")
        #expect(moneyText(500, currency: "USD") == "$500")
    }

    @Test func resetTimes() {
        let utc = TimeZone(identifier: "UTC")!
        let now = ISO8601DateFormatter().date(from: "2026-12-26T10:00:00Z")!  // a Saturday
        #expect(resetText(now + 3 * 3600, now: now, zone: utc) == "1:00 PM")
        #expect(resetText(now + 15 * 3600, now: now, zone: utc) == "Sun")
        #expect(resetText(now + 5 * 86_400, now: now, zone: utc) == "Thu")
        #expect(resetText(now + 7 * 86_400, now: now, zone: utc) == "Jan 2")
    }
}
