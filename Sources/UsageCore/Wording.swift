import Foundation

public func title(_ id: SourceID, plan: String?) -> String {
    switch id {
    case .claude: plan.map { "Claude \($0.capitalized)" } ?? "Claude"
    case .duet: "Claude Duet"
    case .openai: "OpenAI"
    case .antigravity: "Antigravity"
    case .opencodeGo: "OpenCode Go"
    case .claudeAPI: "Claude API"
    case .openaiAPI: "OpenAI API"
    }
}

public func percentText(_ p: Double) -> String {
    p > 0 && p < 0.5 ? "<1%" : "\(Int(p.rounded()))%"
}

public func moneyText(_ amount: Double, currency: String) -> String {
    let digits = amount == amount.rounded() ? 0 : 2
    return amount.formatted(.currency(code: currency).precision(.fractionLength(digits)).locale(Locale(identifier: "en_US")))
}

public func failureText(_ kind: FailureKind) -> String {
    switch kind {
    case .toolMissing: "Its app or command wasn't found on this Mac."
    case .timeout: "It took too long to answer."
    case .tooLarge: "It sent far more data than expected."
    case .crashed: "Its command stopped with an error."
    case .network: "Couldn't reach it."
    case .badReply: "It answered in a way this app doesn't understand. It may have been updated."
    }
}

/// Short reset time: a clock time today, a weekday within six days, otherwise a date.
public func resetText(_ date: Date, now: Date, zone: TimeZone = .current) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = zone
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    f.dateFormat = days <= 0 ? "h:mm a" : days < 7 ? "EEE" : "MMM d"
    return f.string(from: date)
}
