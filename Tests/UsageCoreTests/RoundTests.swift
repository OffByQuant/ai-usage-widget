import Foundation
import Testing
@testable import UsageCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let weekly = Reading(windows: [UsageWindow(label: "weekly", usedPercent: 5, resetsAt: t0 + 86_400)])

private func tempFolder() -> URL { FileManager.default.temporaryDirectory.appending(path: "uw-\(UUID().uuidString)") }

private func everything(_ o: CheckOutcome) -> [SourceID: CheckOutcome] {
    Dictionary(uniqueKeysWithValues: SourceID.allCases.map { ($0, o) })
}

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var _now = t0, _checks = 0
    var now: Date { lock.withLock { _now } }
    var checks: Int { lock.withLock { _checks } }
    func advance(_ s: TimeInterval) { lock.withLock { _now += s } }
    func count() { lock.withLock { _checks += 1 } }
}

@Suite struct RoundTests {
    @Test func mergeKeepsLastGoodOnFailure() throws {
        let first = merge(nil, everything(.ok(weekly)), at: t0)
        let second = merge(first, everything(.failed(.timeout)), at: t0 + 60)
        let r = try #require(second.records.first)
        #expect(r.latest == .failed(.timeout))
        #expect(r.lastGood == weekly && r.lastGoodAt == t0 && r.checkedAt == t0 + 60)
        #expect(second.completedAt == t0 + 60)
        #expect(second.records.map(\.id) == SourceID.allCases)
    }

    @Test func offlineNeverBecomesSignIn() {
        let first = merge(nil, everything(.ok(weekly)), at: t0)
        let second = merge(first, everything(.failed(.network)), at: t0 + 60)
        for r in second.records {
            #expect(display(r, now: t0 + 60)
                == .windows([.dimmed(weekly.windows[0], asOf: t0)], overflow: 0, reset: t0 + 86_400))
        }
    }

    @Test func noCreditClearsOldCredit() {
        let credit = Reading(windows: [], credit: Credit(limit: 500, remaining: 5, endsAt: nil))
        let first = merge(nil, [.duet: .ok(credit)], at: t0)
        let second = merge(first, [.duet: .noCredit], at: t0 + 60)
        #expect(second.records.first?.lastGood == nil && second.records.first?.lastGoodAt == nil)
    }

    @Test func savesPrivately() throws {
        let folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SnapshotStore(folder: folder)
        let s = merge(nil, everything(.ok(weekly)), at: t0)
        try store.save(s)
        try store.save(s)
        #expect(store.load() == s)
        func mode(_ p: String) throws -> Int { try FileManager.default.attributesOfItem(atPath: p)[.posixPermissions] as! Int }
        #expect(try mode(folder.path) == 0o700)
        #expect(try mode(folder.path + "/snapshot.json") == 0o600)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["snapshot.json"])
    }

    @Test func corruptOrOtherVersionLoadsNil() throws {
        let folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SnapshotStore(folder: folder)
        #expect(store.load() == nil)
        try store.save(Snapshot(version: 99, completedAt: t0, records: []))
        #expect(store.load() == nil)
        try Data(#"{"version":1,"comp"#.utf8).write(to: folder.appending(path: "snapshot.json"))
        #expect(store.load() == nil)
        let good = Snapshot(completedAt: t0, records: [])
        try store.save(good)
        #expect(store.load() == good)
    }

    @Test func snapshotHasNoSecrets() async throws {
        let folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let marked = Data(#"{"command":{"name":"MARKER-raw me@example.com"},"response":{"message":"MARKER-raw"},"error":{"message":"MARKER-raw sk-MARKER"}}"#.utf8)
        let checks = Checks(run: { $0.exchanges.isEmpty ? .exited(1, stdout: marked, stderr: marked) : .replied([marked]) },
                            fetch: { _ in (500, marked) }, openCodeDatabase: URL(filePath: "/nope"))
        let runner = RoundRunner(check: { await checks.all() }, store: SnapshotStore(folder: folder), now: { t0 })
        #expect(await runner.request(.launch) != nil)
        let saved = try String(contentsOf: folder.appending(path: "snapshot.json"), encoding: .utf8)
        #expect(!saved.contains("MARKER") && !saved.contains("@"))
    }

    private func runner(_ clock: Clock, _ folder: URL, delay: Duration = .zero) -> RoundRunner {
        RoundRunner(check: { clock.count(); try? await Task.sleep(for: delay); return everything(.ok(weekly)) },
                    store: SnapshotStore(folder: folder), now: { clock.now })
    }

    @Test func checkNowLimitedToOncePerMinute() async {
        let clock = Clock(), folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let r = runner(clock, folder)
        #expect(await r.request(.checkNow) != nil)
        clock.advance(30)
        #expect(await r.request(.checkNow) == nil)
        clock.advance(31)
        #expect(await r.request(.checkNow) != nil)
        #expect(clock.checks == 2)
    }

    @Test func overlappingRequestsRunOnce() async {
        let clock = Clock(), folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let r = runner(clock, folder, delay: .milliseconds(200))
        let finished = await withTaskGroup(of: Bool.self) { g in
            for _ in 0..<5 { g.addTask { await r.request(.hourly) != nil } }
            return await g.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(finished == 1 && clock.checks == 1)
    }

    @Test func wakeSkipsWhenRecent() async {
        let clock = Clock(), folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(await runner(clock, folder).request(.launch) != nil)
        let r = runner(clock, folder)  // A new runner must learn the last round from disk.
        clock.advance(59 * 60)
        #expect(await r.request(.wake) == nil)
        clock.advance(2 * 60)
        #expect(await r.request(.wake) != nil)
    }

    /// After waking without Wi-Fi, a failed round must not count as this hour's check.
    @Test func failedRoundLeavesWakeAndRetryDue() async {
        let clock = Clock(), folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let r = RoundRunner(check: { clock.count(); return everything(clock.checks == 1 ? .failed(.network) : .ok(weekly)) },
                            store: SnapshotStore(folder: folder), now: { clock.now })
        let first = await r.request(.launch)
        #expect(first.map(mayRecover) == true)
        let second = await r.request(.wake)
        #expect(second.map(mayRecover) == false)
        #expect(await r.request(.wake) == nil)
        #expect(await r.request(.retry) == nil)
        #expect(clock.checks == 2)
    }

    @Test func missingToolIsNotWorthRetrying() {
        #expect(!mayRecover(merge(nil, everything(.failed(.toolMissing)), at: t0)))
    }

    @Test func requestDuringARoundRunsAfterIt() async throws {
        let clock = Clock(), folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let r = runner(clock, folder, delay: .milliseconds(200))
        async let first = r.request(.hourly)
        try await Task.sleep(for: .milliseconds(50))
        #expect(await r.request(.launch) == nil)
        #expect(await first != nil)
        #expect(clock.checks == 2)
    }

    @Test func wakeDuringAGoodRoundAddsNothing() async throws {
        let clock = Clock(), folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let r = runner(clock, folder, delay: .milliseconds(200))
        async let first = r.request(.launch)
        try await Task.sleep(for: .milliseconds(50))
        #expect(await r.request(.wake) == nil)
        #expect(await first != nil)
        #expect(clock.checks == 1)
    }
}
