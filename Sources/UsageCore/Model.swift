import Foundation

public enum SourceID: String, CaseIterable, Codable, Sendable {
    case claude, duet, openai, antigravity, opencodeGo, claudeAPI, openaiAPI
}

public struct UsageWindow: Codable, Equatable, Sendable {
    public var label: String
    /// Percent used, 0...100. Nil means the vendor's value could not be read.
    public var usedPercent: Double?
    public var resetsAt: Date?

    public init(label: String, usedPercent: Double?, resetsAt: Date?) {
        self.label = label
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
    }
}

/// US dollars.
public struct Credit: Codable, Equatable, Sendable {
    public var limit: Double
    public var remaining: Double
    public var endsAt: Date?

    public init(limit: Double, remaining: Double, endsAt: Date?) {
        self.limit = limit
        self.remaining = remaining
        self.endsAt = endsAt
    }
}

public struct ExtraUsage: Codable, Equatable, Sendable {
    public var used: Double
    public var limit: Double
    public var currency: String
}

/// Money spent so far this month. The budget is the owner's own, not a limit the vendor enforces.
public struct Spend: Codable, Equatable, Sendable {
    public var used: Double
    public var budget: Double?
    public var currency: String
    public var monthEnds: Date

    public init(used: Double, budget: Double?, currency: String, monthEnds: Date) {
        self.used = used
        self.budget = budget
        self.currency = currency
        self.monthEnds = monthEnds
    }

    public var percent: Double? { budget.map { min(999, max(0, used / $0 * 100)) } }
}

public struct Reading: Codable, Equatable, Sendable {
    public var plan: String?
    public var windows: [UsageWindow]
    public var credit: Credit?
    public var extra: ExtraUsage?
    public var spend: Spend?

    public init(plan: String? = nil, windows: [UsageWindow], credit: Credit? = nil, extra: ExtraUsage? = nil, spend: Spend? = nil) {
        self.plan = plan
        self.windows = windows
        self.credit = credit
        self.extra = extra
        self.spend = spend
    }
}

public enum FailureKind: String, Codable, Sendable {
    case toolMissing, timeout, tooLarge, crashed, network, badReply
}

public enum CheckOutcome: Codable, Equatable, Sendable {
    case ok(Reading)
    case noCredit
    case signedOut
    case notSetUp
    case failed(FailureKind)
}

public struct SourceRecord: Codable, Equatable, Sendable {
    public var id: SourceID
    public var latest: CheckOutcome
    public var checkedAt: Date
    public var lastGood: Reading?
    public var lastGoodAt: Date?

    public init(id: SourceID, latest: CheckOutcome, checkedAt: Date, lastGood: Reading?, lastGoodAt: Date?) {
        self.id = id
        self.latest = latest
        self.checkedAt = checkedAt
        self.lastGood = lastGood
        self.lastGoodAt = lastGoodAt
    }
}

public struct Snapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var completedAt: Date
    public var records: [SourceRecord]

    public init(version: Int = Snapshot.currentVersion, completedAt: Date, records: [SourceRecord]) {
        self.version = version
        self.completedAt = completedAt
        self.records = records
    }
}
