import Foundation

/// The saved OpenAI admin key. Unreadable means one is saved but macOS won't release it, as after a rebuild of the app.
public enum StoredKey: Sendable {
    case missing, unreadable, found(String)
}

/// The key without surrounding spaces, or nil if it isn't an OpenAI admin key.
public func cleanAdminKey(_ text: String) -> String? {
    let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return key.wholeMatch(of: /sk-admin-[A-Za-z0-9_-]+/) == nil ? nil : key
}

/// A monthly budget as typed. The outer nil means it can't be used; an empty field means no budget.
public func parseBudget(_ text: String) -> Double?? {
    let plain = text.trimmingCharacters(in: .whitespacesAndNewlines).filter { $0 != "$" && $0 != "," }
    if plain.isEmpty { return .some(nil) }
    guard let amount = Double(plain), amount > 0, amount < 1e9 else { return nil }
    return .some(amount)
}

/// OpenAI's cost days are UTC days.
private func month(of now: Date) -> DateInterval {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.dateInterval(of: .month, for: now)!
}

func openAICostsRequest(key: String, now: Date) -> URLRequest {
    let start = Int(month(of: now).start.timeIntervalSince1970)
    var r = URLRequest(url: URL(string: "https://api.openai.com/v1/organization/costs?start_time=\(start)&limit=31")!)
    r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    r.setValue("application/json", forHTTPHeaderField: "Accept")
    r.setValue("ai-usage-widget/1", forHTTPHeaderField: "User-Agent")
    return r
}

private struct CostPage: Decodable {
    struct Day: Decodable { var results: [Cost] }
    struct Cost: Decodable { var amount: Amount }
    struct Amount: Decodable { var value: Double; var currency: String }
    var data: [Day]
    var has_more: Bool
}

/// Adds up the month. Anything missing, cut short or in mixed currencies is refused, because the total would be wrong.
public func parseOpenAICosts(status: Int, body: Data, budget: Double?, now: Date) -> CheckOutcome {
    if status == 401 || status == 403 { return .signedOut }
    guard status == 200 else { return .failed(.network) }
    guard let page = try? JSONDecoder().decode(CostPage.self, from: body), !page.has_more, !page.data.isEmpty
    else { return .failed(.badReply) }
    let amounts = page.data.flatMap(\.results).map(\.amount)
    let currencies = Set(amounts.map { $0.currency.uppercased() })
    let total = amounts.reduce(0) { $0 + $1.value }
    guard currencies.count <= 1, total.isFinite else { return .failed(.badReply) }
    return .ok(Reading(windows: [], spend: Spend(used: total, budget: budget, currency: currencies.first ?? "USD",
                                                 monthEnds: month(of: now).end)))
}
