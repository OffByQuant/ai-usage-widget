import Foundation
import Testing
@testable import UsageCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let day: TimeInterval = 86_400
private let hour: TimeInterval = 3_600

private func w(_ label: String, _ pct: Double?, _ offset: TimeInterval?) -> UsageWindow {
    UsageWindow(label: label, usedPercent: pct, resetsAt: offset.map { now + $0 })
}

private func good(_ windows: UsageWindow...) -> SourceRecord {
    let r = Reading(windows: windows)
    return SourceRecord(id: .claude, latest: .ok(r), checkedAt: now, lastGood: r, lastGoodAt: now)
}

private func after(_ latest: CheckOutcome, old: UsageWindow?) -> SourceRecord {
    SourceRecord(id: .claude, latest: latest, checkedAt: now,
                 lastGood: old.map { Reading(windows: [$0]) }, lastGoodAt: old.map { _ in now - 3 * hour })
}

@Suite struct DisplayTests {
    @Test func freshShowsValue() {
        let x = w("weekly", 5, day)
        #expect(display(good(x), now: now) == .windows([.value(x)], overflow: 0, reset: now + day))
    }

    @Test func failureKeepsOldValueDimmed() {
        let x = w("weekly", 5, day)
        #expect(display(after(.failed(.network), old: x), now: now)
            == .windows([.dimmed(x, asOf: now - 3 * hour)], overflow: 0, reset: now + day))
    }

    @Test func failureWithoutHistoryIsUnavailable() {
        #expect(display(after(.failed(.timeout), old: nil), now: now) == .unavailable)
    }

    @Test func signedOutBeatsOldValue() {
        #expect(display(after(.signedOut, old: w("weekly", 5, day)), now: now) == .signIn)
    }

    @Test func notSetUpAndNoCredit() {
        #expect(display(after(.notSetUp, old: nil), now: now) == .setUp)
        #expect(display(after(.noCredit, old: nil), now: now) == .noCredit)
    }

    @Test func resetPassedAffectsOnlyThatWindow() {
        let weekly = w("weekly", 5, day)
        #expect(display(good(w("5h", 80, -60), weekly), now: now)
            == .windows([.needsRefresh(label: "5h"), .value(weekly)], overflow: 0, reset: now + day))
    }

    @Test func resetPassedBeatsDimmed() {
        #expect(display(after(.failed(.network), old: w("5h", 80, -60)), now: now)
            == .windows([.needsRefresh(label: "5h")], overflow: 0, reset: nil))
    }

    @Test func keepsThreeHighestInSourceOrder() {
        let b = w("b", 90, day), c = w("c", 20, day), d = w("d", 80, day)
        #expect(display(good(w("a", 10, day), b, c, d), now: now)
            == .windows([.value(b), .value(c), .value(d)], overflow: 1, reset: now + day))
    }

    @Test func resetBelongsToHighestUse() {
        guard case .windows(_, _, let reset) = display(good(w("a", 10, hour), w("b", 40, day)), now: now) else {
            Issue.record("expected windows"); return
        }
        #expect(reset == now + day)
    }

    @Test func nilPercentIsUnavailableWindow() {
        #expect(display(good(w("weekly", nil, day)), now: now)
            == .windows([.unavailable(label: "weekly")], overflow: 0, reset: nil))
    }

    @Test func creditShowsAndDims() {
        let c = Credit(limit: 500, remaining: 320, endsAt: now + day)
        let r = Reading(windows: [], credit: c)
        var rec = SourceRecord(id: .duet, latest: .ok(r), checkedAt: now, lastGood: r, lastGoodAt: now)
        #expect(display(rec, now: now) == .credit(c, dimmedAsOf: nil))
        #expect(display(rec, now: now + 2 * day) == .unavailable)
        rec.latest = .failed(.network)
        #expect(display(rec, now: now + 5) == .credit(c, dimmedAsOf: now))
    }

    @Test func levels() {
        #expect(level(74.9) == .normal)
        #expect(level(75) == .warning)
        #expect(level(89.9) == .warning)
        #expect(level(90) == .critical)
    }

    @Test func staleAfterTwoHours() {
        let s = Snapshot(completedAt: now, records: [])
        #expect(!isStale(s, now: now + 2 * hour))
        #expect(isStale(s, now: now + 2 * hour + 1))
    }

    @Test func timelineCoversResetsAndStale() {
        let s = Snapshot(completedAt: now, records: [good(w("a", 1, -60), w("b", 1, hour), w("c", 1, hour))])
        #expect(timelineDates(s, now: now) == [now, now + hour, now + 2 * hour + 1])
    }
}
