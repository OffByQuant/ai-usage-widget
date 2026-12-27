import Foundation

public enum WindowDisplay: Equatable, Sendable {
    case value(UsageWindow)
    case dimmed(UsageWindow, asOf: Date)
    case needsRefresh(label: String)
    case unavailable(label: String)
}

public enum RowDisplay: Equatable, Sendable {
    case signIn
    case setUp
    case noCredit
    case unavailable
    case credit(Credit, dimmedAsOf: Date?)
    case spend(Spend, dimmedAsOf: Date?)
    case windows([WindowDisplay], overflow: Int, reset: Date?)
}

public enum Level: Sendable {
    case normal, warning, critical
}

private let staleAfter: TimeInterval = 2 * 3600
private let maxWindows = 3

public func level(_ percent: Double) -> Level {
    percent >= 90 ? .critical : percent >= 75 ? .warning : .normal
}

public func isStale(_ s: Snapshot, now: Date) -> Bool {
    now.timeIntervalSince(s.completedAt) > staleAfter
}

/// What a row shows at `now`. Signed out wins, then a passed reset, then a failed check.
public func display(_ r: SourceRecord, now: Date) -> RowDisplay {
    var dimmedAsOf: Date?
    switch r.latest {
    case .signedOut: return .signIn
    case .notSetUp: return .setUp
    case .noCredit: return .noCredit
    case .failed: dimmedAsOf = r.lastGoodAt ?? r.checkedAt
    case .ok: break
    }
    guard let reading = r.lastGood else { return .unavailable }

    if let credit = reading.credit {
        if let end = credit.endsAt, end <= now { return .unavailable }
        return .credit(credit, dimmedAsOf: dimmedAsOf)
    }

    if let spend = reading.spend {
        return spend.monthEnds <= now ? .unavailable : .spend(spend, dimmedAsOf: dimmedAsOf)
    }

    let shown = highestUse(reading.windows)
    let displays = shown.map { w -> WindowDisplay in
        if let reset = w.resetsAt, reset <= now { return .needsRefresh(label: w.label) }
        if w.usedPercent == nil { return .unavailable(label: w.label) }
        if let dimmedAsOf { return .dimmed(w, asOf: dimmedAsOf) }
        return .value(w)
    }
    let busiest = shown
        .filter { $0.usedPercent != nil && ($0.resetsAt ?? .distantFuture) > now }
        .max { $0.usedPercent! < $1.usedPercent! }
    return .windows(displays, overflow: reading.windows.count - shown.count, reset: busiest?.resetsAt)
}

/// Moments at which the widget must redraw on its own: now, each reset, and when the data turns stale.
public func timelineDates(_ s: Snapshot, now: Date) -> [Date] {
    var dates: Set<Date> = [now]
    for r in s.records {
        for w in r.lastGood?.windows ?? [] { if let d = w.resetsAt { dates.insert(d) } }
        if let d = r.lastGood?.credit?.endsAt { dates.insert(d) }
        if let d = r.lastGood?.spend?.monthEnds { dates.insert(d) }
    }
    dates.insert(s.completedAt + staleAfter + 1)
    return dates.filter { $0 >= now }.sorted()
}

private func highestUse(_ windows: [UsageWindow]) -> [UsageWindow] {
    let keep = windows.indices
        .sorted { (windows[$0].usedPercent ?? -1, -$0) > (windows[$1].usedPercent ?? -1, -$1) }
        .prefix(maxWindows)
    return keep.sorted().map { windows[$0] }
}
