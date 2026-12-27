import Foundation

public enum Trigger: Sendable {
    case launch, hourly, wake, checkNow, retry
}

/// True if a check failed in a way that may pass by itself, such as waking before Wi-Fi is back.
public func mayRecover(_ s: Snapshot) -> Bool {
    s.records.contains {
        if case .failed(let kind) = $0.latest { kind != .toolMissing } else { false }
    }
}

/// Combines new results with what was known before, so a failed check never erases a good reading.
public func merge(_ old: Snapshot?, _ new: [SourceID: CheckOutcome], at now: Date) -> Snapshot {
    let records = SourceID.allCases.compactMap { id -> SourceRecord? in
        guard let outcome = new[id] else { return nil }
        let before = old?.records.first { $0.id == id }
        var record = SourceRecord(id: id, latest: outcome, checkedAt: now,
                                  lastGood: before?.lastGood, lastGoodAt: before?.lastGoodAt)
        switch outcome {
        case .ok(let reading): (record.lastGood, record.lastGoodAt) = (reading, now)
        case .noCredit, .notSetUp: (record.lastGood, record.lastGoodAt) = (nil, nil)
        case .signedOut, .failed: break
        }
        return record
    }
    return Snapshot(completedAt: now, records: records)
}

public actor RoundRunner {
    private let check: @Sendable () async -> [SourceID: CheckOutcome]
    private let store: SnapshotStore
    private let now: @Sendable () -> Date
    private var running = false
    private var queued: Trigger?
    private var lastStart: Date?

    public init(check: @escaping @Sendable () async -> [SourceID: CheckOutcome], store: SnapshotStore,
                now: @escaping @Sendable () -> Date) {
        self.check = check
        self.store = store
        self.now = now
    }

    /// Runs a round and saves it. Returns nil if the round was skipped, queued or couldn't be saved.
    /// A launch or wake during a round is remembered, and runs afterwards if it is still needed.
    public func request(_ trigger: Trigger) async -> Snapshot? {
        if running {
            if trigger == .launch || (trigger == .wake && queued == nil) { queued = trigger }
            return nil
        }
        guard isDue(trigger) else { return nil }
        running = true
        defer { running = false }
        var latest = await round()
        while let next = queued {
            queued = nil
            if isDue(next) { latest = await round() }
        }
        return latest
    }

    private func round() async -> Snapshot? {
        lastStart = now()
        let results = await check()
        let snapshot = merge(store.load(), results, at: now())
        do { try store.save(snapshot) } catch { return nil }
        return snapshot
    }

    private func isDue(_ trigger: Trigger) -> Bool {
        switch trigger {
        case .launch, .hourly: true
        case .checkNow: lastStart.map { now().timeIntervalSince($0) >= 60 } ?? true
        case .wake: store.load().map { now().timeIntervalSince($0.completedAt) > 3600 || mayRecover($0) } ?? true
        case .retry: store.load().map(mayRecover) ?? true
        }
    }
}
